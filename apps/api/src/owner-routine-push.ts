import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {commercePushEndpoint,createEmptyWebPush,type CommercePushTransport} from './commerce-owner-push.js';
type Row=Record<string,unknown>;
type Query=(sql:string,args:unknown[])=>Promise<{rows:Row[]}>;
type Action='status'|'register'|'revoke';
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
export type OwnerRoutinePush={publicKey:string;owner:(sub:string,sid:string,action:Action,endpoint:string|null)=>Promise<unknown>;deliver:(share:string)=>Promise<void>};
export function createRoutinePushService(env:NodeJS.ProcessEnv,query:Query,transport:typeof fetch=fetch):OwnerRoutinePush|undefined{
 if(env.SCC_OWNER_MISSION_STOPS_ENABLED!=='true'||env.SCC_OWNER_ROUTINE_PUSH_ENABLED!=='true')return;
 // Reuse the already configured VAPID identity, but the subscription and worker scope are separate.
 const push=createEmptyWebPush(env.SCC_RENEWAL_PUSH_PRIVATE_KEY,env.SCC_RENEWAL_PUSH_SUBJECT,'scc-routine',transport);
 if(!push)return;
 return createRoutinePushStore(query,push);
}
export function createRoutinePushStore(query:Query,push:CommercePushTransport):OwnerRoutinePush{
 const busy=new Set<string>();
 return {publicKey:push.publicKey,
  owner:async(sub,sid,action,endpoint)=>(await query('SELECT scc.gps_routine_push_owner_v1($1::uuid,$2::uuid,$3::text,$4::text,$5::text) AS result',[sub,sid,action,endpoint,push.publicKey])).rows[0]?.result,
  deliver:async(share)=>{
   if(!id(share)||busy.has(share)||busy.size>=4)return;
   busy.add(share);
   try{
    const tickets=(await query('SELECT ticket FROM scc.gps_routine_push_claim_v1($1::uuid,$2::text)',[share,push.publicKey])).rows;
    await Promise.allSettled(tickets.slice(0,6).map(async t=>{
     if(!id(t.ticket))return;
     const endpoint=commercePushEndpoint((await query('SELECT scc.gps_routine_push_recheck_v1($1::uuid,$2::text) AS endpoint',[t.ticket,push.publicKey])).rows[0]?.endpoint);
     const outcome=endpoint?await push.send(endpoint).catch(()=> 'retry' as const):'rejected';
     await query('SELECT scc.gps_routine_push_finish_v1($1::uuid,$2::text)',[t.ticket,outcome]);
    }));
   }catch{/* Keep coordinates and in-app alert independent of push transport. */}
   finally{busy.delete(share);}
  }};
}
export async function handleOwnerRoutinePush(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:OwnerRoutinePush|undefined,read:(req:IncomingMessage)=>Promise<Row|null>){
 const path='/api/vehicles/owner-routine-push';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!service||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const owner=await identity?.verify(req.headers.authorization);
  if(!owner||owner.kind==='unavailable')return send(503,{status:'unavailable'});
  if(owner.kind!=='verified')return send(401,{status:'denied'});
  const p=await read(req),a=p?.action;
  if(!p||Object.keys(p).some(k=>k!=='action'&&k!=='endpoint')||(a!=='status'&&a!=='register'&&a!=='revoke'))return send(400,{status:'invalid'});
  const endpoint=commercePushEndpoint(p.endpoint);
  if((p.endpoint!==undefined&&!endpoint)||(a!=='status'&&!endpoint))return send(400,{status:'invalid'});
  const result=await service.owner(owner.subject,owner.sessionId,a,endpoint) as Row|undefined;
  if(result?.status!=='ready')return send(result?.status==='denied'?403:result?.status==='conflict'?409:result?.status==='invalid'?400:503,{status:result?.status??'unavailable'});
  if(typeof result.registered!=='boolean')return send(503,{status:'unavailable'});
  return send(200,{status:'ready',registered:result.registered,publicKey:service.publicKey});
 }catch{return send(503,{status:'unavailable'});}
}
