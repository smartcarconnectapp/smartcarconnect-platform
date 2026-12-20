import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {commercePushEndpoint,createEmptyWebPush,type PushOutcome,type CommercePushTransport} from './commerce-owner-push.js';

const uuid=/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const isId=(id:unknown):id is string=>typeof id==='string'&&uuid.test(id);
type Row=Record<string,unknown>;
type Query=(sql:string,params:unknown[])=>Promise<{rows:Row[]}>;
type Action='status'|'register'|'revoke'|'inbox';
export function createRoutePushTransport(env:NodeJS.ProcessEnv,transport:typeof fetch=fetch) {
 return env.SCC_OWNER_ROUTE_WATCH_ENABLED==='true'&&env.SCC_OWNER_ROUTE_PUSH_ENABLED==='true'
  ?createEmptyWebPush(env.SCC_OWNER_ROUTE_PUSH_PRIVATE_KEY,env.SCC_OWNER_ROUTE_PUSH_SUBJECT,'scc-route',transport):undefined;
}
export function createOwnerRoutePush(query:Query){
 return {
  owner:async(sub:string,sid:string,action:Action,endpoint:string|null)=>
   (await query('select scc.route_watch_push_owner($1::uuid,$2::uuid,$3::text,$4::text) as result',[sub,sid,action,endpoint])).rows[0]?.result,
  claim:async()=>(await query('select ticket from scc.route_watch_push_claim()',[])).rows,
  recheck:async(ticket:string)=>(await query('select scc.route_watch_push_recheck($1::uuid) as endpoint',[ticket])).rows[0]?.endpoint,
  finish:async(ticket:string,outcome:PushOutcome)=>{await query('select scc.route_watch_push_finish($1::uuid,$2::text)',[ticket,outcome]);}
 };
}
export type OwnerRoutePushService={store:ReturnType<typeof createOwnerRoutePush>;transport:CommercePushTransport};
export async function deliverOwnerRoutePush(service:OwnerRoutePushService){
 const {store,transport}=service;
 const tasks=await store.claim();
 await Promise.allSettled(tasks.slice(0,10).map(async t=>{
  if(!isId(t.ticket))return;
  const endpoint=commercePushEndpoint(await store.recheck(t.ticket));
  const outcome=endpoint?await transport.send(endpoint).catch(()=> 'retry' as const):'rejected';
  await store.finish(t.ticket,outcome);
 }));
}
export function startOwnerRoutePush(service:OwnerRoutePushService|undefined){
 let busy=false,closed=false;
 if(!service)return ()=>{};
 const poll=async()=>{
  if(closed||busy)return;
  busy=true;
  try{await deliverOwnerRoutePush(service);}
  catch{console.warn('Owner route notification queue unavailable');}
  finally{busy=false;}
 };
 const timer=setInterval(()=>void poll(),20000);
 timer.unref();
 void poll();
 return ()=>{closed=true;clearInterval(timer);};
}
function asRow(x:unknown):Row|null{return x&&typeof x==='object'&&!Array.isArray(x)?x as Row:null;}
export async function handleOwnerRoutePush(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:OwnerRoutePushService|undefined,read:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>){
 const path='/api/vehicles/owner-route-alerts';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,data:unknown)=>{res.writeHead(code);res.end(JSON.stringify(data));return true;};
 if(!service||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const owner=await identity?.verify(req.headers.authorization);
  if(!owner||owner.kind==='unavailable')return send(503,{status:'unavailable'});
  if(owner.kind!=='verified')return send(401,{status:'denied'});
  const body=await read(req),action=body?.action;
  if(!body||Object.keys(body).some(k=>k!=='action'&&k!=='endpoint')||
   (action!=='status'&&action!=='register'&&action!=='revoke'&&action!=='inbox'))return send(400,{status:'invalid'});
  const endpoint=commercePushEndpoint(body.endpoint);
  if((body.endpoint!==undefined&&!endpoint)||((action==='register'||action==='revoke')&&!endpoint)||(action==='inbox'&&endpoint))return send(400,{status:'invalid'});
  const result=asRow(await service.store.owner(owner.subject,owner.sessionId,action,endpoint));
  if(result?.status==='denied')return send(403,{status:'denied'});
  if(result?.status==='invalid')return send(400,{status:'invalid'});
  if(result?.status==='conflict')return send(409,{status:'conflict'});
  if(result?.status!=='ready')return send(503,{status:'unavailable'});
  if(action==='inbox')return send(200,{status:'ready',events:(Array.isArray(result.events)?result.events:[]).slice(0,20).flatMap(raw=>{
   const r=asRow(raw);if(!r||!isId(r.id)||!isId(r.vehicleId)||!isId(r.periodId)||!isId(r.scopeId)||
    (r.kind!=='PERSONAL'&&r.kind!=='COMPANY')||typeof r.label!=='string'||typeof r.openedAt!=='string'||!Number.isFinite(Date.parse(r.openedAt)))return [];
   return [{id:r.id,kind:r.kind,vehicleId:r.vehicleId,periodId:r.periodId,scopeId:r.scopeId,label:r.label.slice(0,100),openedAt:r.openedAt}];
  })});
  if(typeof result.registered!=='boolean')return send(503,{status:'unavailable'});
  return send(200,{status:'ready',registered:result.registered,publicKey:service.transport.publicKey});
 }catch{return send(503,{status:'unavailable'});}
}
