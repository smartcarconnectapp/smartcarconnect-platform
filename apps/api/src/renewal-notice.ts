import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {commercePushEndpoint,createEmptyWebPush,type CommercePushTransport} from './commerce-owner-push.js';
type Row=Record<string,unknown>;
type Store=(subject:string,session:string,body:Row)=>Promise<Row|undefined>;
export type RenewalNoticeService={store:Store;transport:CommercePushTransport};
export function createRenewalNoticeService(env:NodeJS.ProcessEnv,query:(sql:string,values:unknown[])=>Promise<{rows:Row[]}>,transport:typeof fetch=fetch):RenewalNoticeService|undefined{
 const push=env.SCC_RENEWAL_PUSH_ENABLED==='true'?createEmptyWebPush(env.SCC_RENEWAL_PUSH_PRIVATE_KEY,env.SCC_RENEWAL_PUSH_SUBJECT,'scc-renewal',transport):undefined;
 if(!push)return;
 return {transport:push,store:async(subject,session,body)=>(await query('SELECT scc.renewal_notice_action($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(body)])).rows[0]?.result as Row|undefined};
}
const idRx=/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const validId=(v:unknown):v is string=>typeof v==='string'&&idRx.test(v);
export async function handleRenewalNotice(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,service:RenewalNoticeService|undefined,read:(req:IncomingMessage)=>Promise<Row|null>){
 const path='/api/partners/renewal-notices';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('Cache-Control','private, no-store');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(status:number,data:unknown)=>{res.writeHead(status);res.end(JSON.stringify(data));return true;};
 if(!service||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const user=await identity?.verify(req.headers.authorization);
  if(!user||user.kind==='unavailable')return send(503,{status:'unavailable'});
  if(user.kind!=='verified')return send(401,{status:'denied'});
  const body=await read(req),action=body?.action;
  if(!body||typeof action!=='string')return send(400,{status:'invalid'});
  const fields:Record<string,string[]>={status:['action','endpoint'],register:['action','endpoint'],revoke:['action','endpoint'],inbox:['action'],ack:['action','id'],send:['action','providerId','key','documentType','expiresOn']};
  if(!Object.hasOwn(fields,action)||Object.keys(body).some(k=>!fields[action].includes(k)))return send(400,{status:'invalid'});
  if(['status','register','revoke'].includes(action)){
   if((body.endpoint!==undefined&&!commercePushEndpoint(body.endpoint))||(action!=='status'&&!commercePushEndpoint(body.endpoint)))return send(400,{status:'invalid'});
  }
  if(action==='ack'&&!validId(body.id))return send(400,{status:'invalid'});
  if(action==='send'&&(!validId(body.providerId)||typeof body.key!=='string'||!['L:','O:'].includes(body.key.slice(0,2))||!validId(body.key.slice(2))||!['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','TAX_AND_COMPULSORY'].includes(String(body.documentType))||typeof body.expiresOn!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(body.expiresOn)))return send(400,{status:'invalid'});
  const call=(p:Row)=>service.store(user.subject,user.sessionId,p);
  const key=service.transport.publicKey;
  const r=await call({...body,...(['status','register','revoke','send'].includes(action)?{vapidKey:key}:{})});
  if(r?.status!=='ready')return send(r?.status==='denied'?403:r?.status==='invalid'?400:r?.status==='conflict'?409:503,{status:r?.status??'unavailable'});
  if(action==='send'){
   const base={providerId:body.providerId,id:r.batchId};
   if(!validId(r.batchId))return send(200,{status:'ready',notices:r.notices??null,notRegistered:r.notRegistered===true});
   // No browser-supplied endpoints, no automatic retry; re-resolve live recipient/consent immediately before transport.
   const d=await call({action:'dispatch',...base,vapidKey:key});
   if(d?.status!=='ready')return send(503,{status:'unavailable'});
   const endpoints=Array.isArray(d.endpoints)?d.endpoints.slice(0,3).map(commercePushEndpoint).filter((v):v is string=>!!v):[];
   const outcomes=await Promise.all(endpoints.map(e=>service.transport.send(e).catch(()=> 'retry')));
   const result=await call({action:'finish',...base,outcome:outcomes.includes('accepted')?'accepted':'unconfirmed'});
   if(result?.status!=='ready')return send(503,{status:'unavailable'});
   return send(200,{status:'ready',notices:result.notices??null});
  }
  if(action==='inbox')return send(200,{status:'ready',events:Array.isArray(r.events)?r.events:[]});
  if(action==='ack')return send(200,{status:'ready',id:r.id,acknowledgedAt:r.acknowledgedAt});
  return send(200,{status:'ready',registered:r.registered===true,publicKey:key});
 }catch{return send(503,{status:'unavailable'});}
}
