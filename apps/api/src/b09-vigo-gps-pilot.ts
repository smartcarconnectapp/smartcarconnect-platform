import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';

type Query=(text:string,values:unknown[])=>Promise<{rows:Array<{result:unknown}>}>;
type Identity={verify(auth:string|undefined):Promise<{kind:string;subject?:string;sessionId?:string}>};
type ReadBody=(req:IncomingMessage)=>Promise<unknown>;
const base='/api/b09/vigo-gps/';
const uid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const handset=/^Bearer (sccad1\.([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.[A-Za-z0-9_-]{43})$/;
const isId=(x:unknown):x is string=>typeof x==='string'&&uid.test(x);
const object=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
const exact=(x:Record<string,unknown>,keys:string[])=>Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const range=(x:unknown,min:number,max:number)=>typeof x==='number'&&Number.isFinite(x)&&x>=min&&x<=max;

/** Closed by default; bind only to a separately granted, Staging-only database pool. */
export function createVigoGpsPilot(q:Query,config:{environment?:string;enabled?:string;pilotId?:string},identity:Identity,readBody:ReadBody){
 const id=config.pilotId;
 const enabled=config.environment==='b09-staging'&&config.enabled==='true'&&isId(id);
 return async function route(req:IncomingMessage,res:ServerResponse):Promise<boolean>{
  const url=req.url??'';
  if(!url.startsWith(base))return false;
  const send=(status:number,body:unknown)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'private, no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(body));return true;};
  if(!enabled||req.method!=='POST'||(url!==base+'latest'&&url!==base+'phone'))return send(404,{status:'unavailable'});
  const auth=req.headers.authorization;
  try{
   if(url===base+'latest'){
    const who=await identity.verify(auth);
    if(who.kind!=='verified'||!isId(who.subject)||!isId(who.sessionId))return send(401,{status:'denied'});
    const body=await readBody(req);
    if(!object(body)||!exact(body,[]))return send(400,{status:'invalid'});
    const {rows}=await q('select scc_b09_vigo_gps.owner_latest($1::uuid,$2::uuid,$3::uuid) as result',[who.subject,who.sessionId,id]);
    const x=rows[0]?.result;
    if(!object(x)||x.status==='denied')return send(403,{status:'denied'});
    if(!['closed','waiting','stale','receiving'].includes(String(x.status)))return send(503,{status:'unavailable'});
    return send(200,x);
   }
   const match=typeof auth==='string'?handset.exec(auth):null;
   if(!match)return send(401,{status:'denied'});
   const body=await readBody(req);
   if(!object(body))return send(400,{status:'invalid'});
   const action=body.action;
   if(action==='start'){
    if(!exact(body,['action','consent'])||body.consent!==true)return send(400,{status:'invalid'});
   }else if(action==='stop'||action==='permit'){
    if(!exact(body,['action']))return send(400,{status:'invalid'});
   }else if(action==='ingest'){
    if(!exact(body,['action','eventId','occurredAt','latitude','longitude','accuracyMeters'])||!isId(body.eventId)||
       typeof body.occurredAt!=='string'||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(body.occurredAt)||
       !Number.isFinite(Date.parse(body.occurredAt))||!range(body.latitude,-90,90)||!range(body.longitude,-180,180)||!range(body.accuracyMeters,0,10000)){
      return send(400,{status:'invalid'});
    }
   }else return send(400,{status:'invalid'});
   const digest=createHash('sha256').update(match[1],'utf8').digest('hex');
   const {rows}=await q('select scc_b09_vigo_gps.device_action($1::uuid,$2::uuid,$3::text,$4::text,$5::boolean,$6::uuid,$7::timestamptz,$8::numeric,$9::numeric,$10::numeric) as result',
    [id,match[2],digest,action,action==='start'?true:null,body.eventId??null,body.occurredAt??null,body.latitude??null,body.longitude??null,body.accuracyMeters??null]);
   const x=rows[0]?.result;
   if(!object(x))return send(503,{status:'unavailable'});
   if(['sharing','stopped','accepted','duplicate'].includes(String(x.status)))return send(200,x);
   if(x.status==='denied'||x.status==='closed'||x.status==='consent_required')return send(403,{status:x.status});
   if(x.status==='too_soon'||x.status==='conflict'||x.status==='outside_window')return send(409,{status:x.status});
   return send(400,{status:'invalid'});
  }catch{return send(503,{status:'unavailable'});}
 };
}
