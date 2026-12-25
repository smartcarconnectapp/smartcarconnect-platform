import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {commercePushEndpoint,createEmptyWebPush,type CommercePushTransport} from './commerce-owner-push.js';
type Row=Record<string,unknown>;
type Query=(sql:string,args:unknown[])=>Promise<{rows:Row[]}>;
type Action='status'|'register'|'revoke'|'inbox'|'ack';
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
export type MaintenanceMileagePush={publicKey:string;owner:(subject:string,session:string,action:Action,endpoint:string|null,notice:string|null)=>Promise<unknown>;tick:()=>Promise<void>};
export function createMaintenanceMileagePush(env:NodeJS.ProcessEnv,query:Query,transport:typeof fetch=fetch,canRun:()=>boolean=()=>true):MaintenanceMileagePush|undefined{
 // Existing infrastructure/VAPID identity, but independent subscription, consent and worker scope.
 if(env.SCC_RENEWAL_PUSH_ENABLED!=='true')return;
 const push=createEmptyWebPush(env.SCC_RENEWAL_PUSH_PRIVATE_KEY,env.SCC_RENEWAL_PUSH_SUBJECT,'scc-maintenance',transport);
 return push?createMaintenanceMileageStore(query,push,canRun):undefined;
}
export function createMaintenanceMileageStore(query:Query,push:CommercePushTransport,canRun:()=>boolean=()=>true):MaintenanceMileagePush{
 let busy=false;
 return {publicKey:push.publicKey,
  owner:async(subject,session,action,endpoint,notice)=>(await query('SELECT scc.maintenance_mileage_push_owner_v1($1::uuid,$2::uuid,$3::text,$4::text,$5::text,$6::uuid) AS result',[subject,session,action,endpoint,push.publicKey,notice])).rows[0]?.result,
  tick:async()=>{
   if(busy||!canRun())return;busy=true;
   try{
    // One bounded scan and one bounded outbox batch. Do not couple to ingestion or user requests.
    try{await query('SELECT scc.maintenance_mileage_scan_batch_v1($1::integer)',[8]);}catch{console.warn('Maintenance mileage scan unavailable');}
    const tickets=(await query('SELECT ticket FROM scc.maintenance_mileage_push_claim_v1($1::text)',[push.publicKey])).rows;
    // Sequential recheck and push; at most six tickets, no large pool fan-out.
    for(const t of tickets.slice(0,6)){
     if(!uuid(t.ticket))continue;
     const endpoint=commercePushEndpoint((await query('SELECT scc.maintenance_mileage_push_recheck_v1($1::uuid,$2::text) AS endpoint',[t.ticket,push.publicKey])).rows[0]?.endpoint);
     const outcome=endpoint?await push.send(endpoint).catch(()=> 'retry' as const):'rejected';
     await query('SELECT scc.maintenance_mileage_push_finish_v1($1::uuid,$2::text)',[t.ticket,outcome]);
    }
   }finally{busy=false;}
  }
 };
}
export function startMaintenanceMileagePush(service:MaintenanceMileagePush|undefined,interval=60_000){
 if(!service)return ()=>{};
 let busy=false,closed=false;
 const run=async()=>{if(closed||busy)return;busy=true;try{await service.tick();}catch{console.warn('Maintenance mileage reminder queue unavailable');}finally{busy=false;}};
 const timer=setInterval(()=>void run(),interval);timer.unref();
 const first=setTimeout(()=>void run(),10_000);first.unref();
 return ()=>{closed=true;clearInterval(timer);clearTimeout(first);};
}
export async function handleMaintenanceMileagePush(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:MaintenanceMileagePush|undefined,read:(req:IncomingMessage)=>Promise<Row|null>){
 const path='/api/vehicles/maintenance-mileage-push';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(status:number,value:unknown)=>{res.writeHead(status);res.end(JSON.stringify(value));return true;};
 if(!service||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});if(actor.kind!=='verified')return send(401,{status:'denied'});
  const body=await read(req),action=body?.action;
  if(!body||typeof action!=='string'||!['status','register','revoke','inbox','ack'].includes(action)||Object.keys(body).some(k=>!['action',...(action==='ack'?['id']:['status','register','revoke'].includes(action)?['endpoint']:[])].includes(k)))return send(400,{status:'invalid'});
  const endpoint=commercePushEndpoint(body.endpoint);
  if((body.endpoint!==undefined&&!endpoint)||(['register','revoke'].includes(action)&&!endpoint)||(action==='ack'&&!uuid(body.id)))return send(400,{status:'invalid'});
  const r=await service.owner(actor.subject,actor.sessionId,action as Action,endpoint,action==='ack'?body.id as string:null) as Row|undefined;
  if(r?.status!=='ready')return send(r?.status==='denied'?403:r?.status==='invalid'?400:r?.status==='conflict'?409:503,{status:r?.status??'unavailable'});
  if(action==='inbox'){
   const instant=(v:unknown):v is string=>typeof v==='string'&&Number.isFinite(Date.parse(v));
   const number=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
   const events=Array.isArray(r.events)?r.events.slice(0,30).flatMap(raw=>{
    const n=raw as Row;if(!n||!uuid(n.id)||typeof n.vehicleName!=='string'||typeof n.workName!=='string'||!number(n.dueKm)||!number(n.currentKm)||typeof n.approximate!=='boolean'||!instant(n.observedAt))return [];
    return [{id:n.id,vehicleName:n.vehicleName.slice(0,240),workName:n.workName.slice(0,240),dueKm:n.dueKm,currentKm:n.currentKm,approximate:n.approximate,observedAt:n.observedAt,acknowledgedAt:instant(n.acknowledgedAt)?n.acknowledgedAt:null,resolvedAt:instant(n.resolvedAt)?n.resolvedAt:null}];
   }):[];
   return send(200,{status:'ready',events});
  }
  if(action==='ack')return r.id===body.id&&typeof r.acknowledgedAt==='string'&&Number.isFinite(Date.parse(r.acknowledgedAt))?send(200,{status:'ready',id:r.id,acknowledgedAt:r.acknowledgedAt}):send(503,{status:'unavailable'});
  if(typeof r.registered!=='boolean')return send(503,{status:'unavailable'});
  return send(200,{status:'ready',registered:r.registered,publicKey:service.publicKey});
 }catch{return send(503,{status:'unavailable'});}
}
