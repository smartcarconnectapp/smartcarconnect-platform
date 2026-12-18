import {createHash,randomBytes,randomUUID} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';

type Json=Record<string,unknown>;
type Action='assignments'|'authorize'|'redeem'|'schedule';
type Result={status:'ready'|'invalid'|'denied'|'conflict'|'unavailable';[key:string]:unknown};
type Query=(sql:string,values:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
export type B09AccountStore=(action:Action,subject:string|null,session:string|null,assignment:string|null,source:string|null,grant:string|null,proof:string|null,device:string|null)=>Promise<Result>;
export const createB09AccountStore=(q:Query):B09AccountStore=>async (...values)=>{
 try{
  const x=(await (values[0]==='schedule'?q('SELECT scc.b09_schedule_phone_window($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::timestamptz,$6::timestamptz) AS result',values.slice(1,7)):q('SELECT scc.b09_phone_enrollment($1::text,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::text) AS result',values))).rows[0]?.result as Result|undefined;
  return x&&['ready','invalid','denied','conflict'].includes(x.status)?x:{status:'unavailable'};
 }catch{return {status:'unavailable'};}
};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const part=/^[A-Za-z0-9_-]{43}$/;
const hash=(s:string)=>createHash('sha256').update(s).digest('hex');
const exact=(x:Json,keys:string[])=>Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const is=(x:unknown,r:RegExp):x is string=>typeof x==='string'&&r.test(x);
const prefix='/api/b09/account-phone/';
const code={ready:200,invalid:400,denied:403,conflict:409,unavailable:503} as const;
export async function handleB09AccountPhone(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B09AccountStore|undefined,readBody:(r:IncomingMessage)=>Promise<Json|null>){
 const url=req.url??'';
 if(!url.startsWith(prefix))return false;
 const reply=(status:number,json:Json)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(json));return true;};
 if(!store)return reply(404,{status:'unavailable'});
 if(req.method!=='POST')return reply(405,{status:'invalid'});
 try{
  const action=url.slice(prefix.length);
  if(!['assignments','authorize','redeem','schedule'].includes(action))return reply(404,{status:'unavailable'});
  const body=await readBody(req);if(!body)return reply(400,{status:'invalid'});
  if(action==='redeem'){
   const {grant,verifier,deviceDigest}=body;
   if(!exact(body,['grant','verifier','deviceDigest'])||typeof grant!=='string'||grant.length>126
     ||!is(verifier,part)||!is(deviceDigest,/^[a-f0-9]{64}$/))return reply(400,{status:'invalid'});
   const [tag,source,assignment,secret,...extra]=grant.split('.');
   if(tag!=='b09g'||!is(source,uuid)||!is(assignment,uuid)||!is(secret,part)||extra.length)return reply(400,{status:'invalid'});
   const x=await store('redeem',null,null,assignment,source,hash(secret),hash(verifier),deviceDigest);
   return reply(code[x.status],x.status==='ready'?{status:x.status,validUntil:new Date(String(x.validUntil)).toISOString()}:{status:x.status});
  }
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return reply(503,{status:'unavailable'});
  if(actor.kind!=='verified')return reply(401,{status:'denied'});
  if(action==='schedule'){
   const {assignmentId,windowId,startsAt,endsAt}=body;
   const instant=/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
   if(!exact(body,['assignmentId','windowId','startsAt','endsAt'])||!is(assignmentId,uuid)||!is(windowId,uuid)||
     !is(startsAt,instant)||!is(endsAt,instant)||!Number.isFinite(Date.parse(startsAt))||!Number.isFinite(Date.parse(endsAt)))
    return reply(400,{status:'invalid'});
   const x=await store('schedule',actor.subject,actor.sessionId,assignmentId,windowId,startsAt,endsAt,null);
   return reply(code[x.status],x.status==='ready'?{status:x.status,windowId:x.windowId}:
    x.reason==='policy_missing'?{status:x.status,reason:'policy_missing'}:{status:x.status});
  }
  if(action==='assignments'){
   if(!exact(body,[]))return reply(400,{status:'invalid'});
   const x=await store('assignments',actor.subject,actor.sessionId,null,null,null,null,null);
   return reply(code[x.status],x.status==='ready'?{status:x.status,assignments:x.assignments}:{status:x.status});
  }
  const {assignmentId,deviceChallenge,acceptWorkLocationConsent}=body;
  if(!exact(body,['assignmentId','deviceChallenge','acceptWorkLocationConsent'])||!is(assignmentId,uuid)
   ||!is(deviceChallenge,/^[a-f0-9]{64}$/)||acceptWorkLocationConsent!==true)return reply(400,{status:'invalid'});
  const source=randomUUID(), secret=randomBytes(32).toString('base64url');
  const x=await store('authorize',actor.subject,actor.sessionId,assignmentId,source,hash(secret),deviceChallenge,null);
  return reply(code[x.status],x.status==='ready'?{status:x.status,grant:['b09g',source,assignmentId,secret].join('.'),validUntil:new Date(String(x.validUntil)).toISOString()}:{status:x.status});
 }catch{return reply(503,{status:'unavailable'});}
}
