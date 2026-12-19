import {createHash,randomBytes,randomUUID} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';

type RecordBody=Record<string,unknown>;
type Work='switch_check'|'start'|'stop'|'permit'|'ingest'|'rotate'|'verify'|'withdraw';
type Enroll='issue'|'redeem'|'revoke'|'list';
type Result={status:'ready'|'invalid'|'denied'|'conflict'|'unavailable'|'revoked'|'expired'|'consent_required';[key:string]:unknown};
export type B01Store={
 enrollment(subject:string,session:string,action:Enroll,assignment:string,source:string|null,proof:string|null,device:string|null):Promise<Result>;
 work(source:string,assignment:string,digest:string,action:Work,payload:RecordBody):Promise<Result>;
};
type Query=(text:string,values:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const call=async(q:Query,sql:string,values:unknown[]):Promise<Result>=>{
 try{
  // With no explicit outer transaction the pg command settles the implicit commit before returning.
  const r=(await q(sql,values)).rows[0]?.result as Result|undefined;
  return r&&['ready','invalid','denied','conflict','revoked','expired','consent_required'].includes(r.status)?r:{status:'unavailable'};
 }catch{return {status:'unavailable'};}
};
export function createB01Store(q:Query):B01Store{
 return {
  enrollment:(subject,session,action,assignment,source,proof,device)=>
   call(q,'SELECT scc.b01_android_enrollment($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::text,$7::text) AS result',
    [subject,session,action,assignment,source,proof,device]),
  work:(source,assignment,digest,action,payload)=>
   call(q,'SELECT scc.b01_android_work($1::uuid,$2::uuid,$3::text,$4::text,$5::jsonb) AS result',
    [source,assignment,digest,action,JSON.stringify(payload)]),
 };
}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const id=(x:unknown)=>typeof x==='string'&&uuid.test(x)?x.toLowerCase():null;
const tokenPart=/^[A-Za-z0-9_-]{43}$/;
const fresh=()=>randomBytes(32).toString('base64url');
const digest=(kind:string,source:string,assignment:string,secret:string)=>
 createHash('sha256').update(JSON.stringify(['scc-b01-v1',kind,source,assignment,secret])).digest('hex');
const exact=(body:RecordBody,...keys:string[])=>Object.keys(body).length===keys.length&&Object.keys(body).every(k=>keys.includes(k));
function parseToken(x:unknown,kind:string) {
 if(typeof x!=='string'||x.length>128)return null;
 const [prefix,source,assignment,secret,...extra]=x.split('.');
 if(prefix!==kind||!id(source)||!id(assignment)||!tokenPart.test(secret??'')||extra.length)return null;
 return {source:id(source)!,assignment:id(assignment)!,secret};
}
/** PostgreSQL jsonb emits numeric offsets; Android 10 Instant.parse needs the Z form. */
const wireTimeKeys=new Set(['validUntil','serverNow','startsAt','receivedAt']);
function wireFields(fields:RecordBody|undefined):RecordBody{
 if(!fields)return {};
 return Object.fromEntries(Object.entries(fields).map(([key,value])=>{
  if(!wireTimeKeys.has(key)||value===undefined||value===null)return [key,value];
  if(typeof value!=='string'||!Number.isFinite(Date.parse(value)))throw new Error('Invalid B01 database timestamp');
  return [key,new Date(value).toISOString()];
 }));
}
const defaultPrefix='/api/b01/android/';
const codes={ready:200,invalid:400,denied:403,conflict:409,unavailable:503,revoked:403,expired:403,consent_required:403} as const;
export async function handleB01(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B01Store|undefined,
 readBody:(req:IncomingMessage)=>Promise<RecordBody|null>,accountOnly=false,prefix=defaultPrefix):Promise<boolean> {
 const path=req.url?.split('?')[0]; if(!path?.startsWith(prefix))return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 const action=path.slice(prefix.length);
 const ownerPrefix=prefix==='/api/b09/owner-work/';
 if(accountOnly&&(action==='issue'||action==='redeem'||(prefix!==defaultPrefix&&(action==='list'||action==='revoke'))))return send(404,{status:'unavailable'});
 if(action==='switch_check'&&!ownerPrefix)return send(404,{status:'unavailable'});
 if(!['switch_check','issue','redeem','revoke','list','start','stop','permit','ingest','rotate','verify','withdraw'].includes(action))return send(404,{status:'invalid'});
 // Error replies below never echo an input body, location, ticket or bearer.
 const reply=(r:Result,safe?:RecordBody)=>send(codes[r.status],r.status==='ready'?{status:'ready',...wireFields(safe)}:{status:r.status});
 try{
  if(action==='issue'||action==='redeem'||action==='revoke'||action==='list'){
   const actor=await identity?.verify(req.headers.authorization);
   if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
   if(actor.kind!=='verified')return send(401,{status:'denied'});
   const body=await readBody(req);
   if(!body)return send(400,{status:'invalid'});
   if(action==='redeem'){
    const ticket=exact(body,'ticket','deviceDigest','acceptWorkLocationConsent')&&body.acceptWorkLocationConsent===true&&typeof body.deviceDigest==='string'&&/^[0-9a-f]{64}$/.test(body.deviceDigest)&&parseToken(body.ticket,'b01p');
    if(!ticket)return send(400,{status:'invalid'});
    const {source,assignment,secret}=ticket;
    const r=await store.enrollment(actor.subject,actor.sessionId,'redeem',assignment,source,digest('pair',source,assignment,secret),body.deviceDigest as string);
    return reply(r,{validUntil:r.validUntil});
   }
   const assignment=id(body.assignmentId);
   if(!assignment)return send(400,{status:'invalid'});
   if(action==='list'){
    if(!exact(body,'assignmentId'))return send(400,{status:'invalid'});
    const r=await store.enrollment(actor.subject,actor.sessionId,'list',assignment,null,null,null);
    return reply(r,{devices:r.devices});
   }
   if(action==='issue'){
    if(!exact(body,'assignmentId'))return send(400,{status:'invalid'});
    const secret=fresh(),source=randomUUID();
    const r=await store.enrollment(actor.subject,actor.sessionId,'issue',assignment,source,digest('pair',source,assignment,secret),null);
    return reply(r,{sourceId:source,enrollmentTicket:['b01p',source,assignment,secret].join('.'),validUntil:r.validUntil});
   }
   const source=id(body.sourceId);
   if(!source||!exact(body,'assignmentId','sourceId'))return send(400,{status:'invalid'});
   return reply(await store.enrollment(actor.subject,actor.sessionId,'revoke',assignment,source,null,null));
  }
  const bearer=req.headers.authorization?.match(/^Bearer ([^\s]{1,128})$/i)?.[1];
  const device=parseToken(bearer,'b01d');
  if(!device)return send(401,{status:'denied'});
  const {source,assignment,secret}=device,proof=digest('device',source,assignment,secret);
  const body=await readBody(req);
  if(!body)return send(400,{status:'invalid'});
  if(action==='verify'){
   if(!exact(body))return send(400,{status:'invalid'});
   const r=await store.work(source,assignment,proof,'verify',{});
   // The owner bridge labels only the vehicle bound to the authenticated trial.
   // Ordinary B01 and other bridge variants do not expose this field.
   const vehicleLabel=prefix==='/api/b09/owner-work/'&&typeof r.vehicleLabel==='string'&&r.vehicleLabel.length<=120&&!/[\u0000-\u001f\u007f]/.test(r.vehicleLabel)?r.vehicleLabel:undefined;
   return reply(r,{controlRevision:r.controlRevision,validUntil:r.validUntil,serverNow:r.serverNow,vehicleLabel});
  }
  if(action==='rotate'){
   if(!exact(body,'nextDigest')||typeof body.nextDigest!=='string'||!/^[a-f0-9]{64}$/.test(body.nextDigest))return send(400,{status:'invalid'});
   const r=await store.work(source,assignment,proof,'rotate',body);
   return reply(r,{validUntil:r.validUntil});
  }
  if(action==='switch_check'){
   if(!exact(body,'requestId','enabled')||!id(body.requestId)||typeof body.enabled!=='boolean')return send(400,{status:'invalid'});
   return reply(await store.work(source,assignment,proof,'switch_check',body));
  }
  const validRev=(n:unknown)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0&&n<1e15;
  if(action==='start'&&(!(ownerPrefix?exact(body,'sessionId','permission','consent','controlRevision','requestId')&&!!id(body.requestId):exact(body,'sessionId','permission','consent','controlRevision'))||!id(body.sessionId)||!validRev(body.controlRevision)))return send(400,{status:'invalid'});
  if((action==='stop'||action==='withdraw')&&(!exact(body,'sessionId','controlRevision')||!id(body.sessionId)||!validRev(body.controlRevision)))return send(400,{status:'invalid'});
  if(action==='permit'&&(!exact(body,'sessionId')||!id(body.sessionId)))return send(400,{status:'invalid'});
  if(action==='ingest'&&(!exact(body,'sessionId','eventId','occurredAt','latitude','longitude','accuracyMeters')
    ||!id(body.sessionId)||!id(body.eventId)))return send(400,{status:'invalid'});
  const r=await store.work(source,assignment,proof,action as Work,body);
  return reply(r,{sessionId:r.sessionId,controlRevision:r.controlRevision,startsAt:r.startsAt,validUntil:r.validUntil,intervalSeconds:r.intervalSeconds,
     maxDelaySeconds:r.maxDelaySeconds,serverNow:r.serverNow,eventId:r.eventId,receiptId:r.receiptId,receivedAt:r.receivedAt,replayed:r.replayed});
 }catch{return send(503,{status:'unavailable'});}
}
