import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const handset=/^Bearer (sccad1\.([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.[A-Za-z0-9_-]{43})$/;
const iso=(v:unknown):v is string=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(v)&&Number.isFinite(Date.parse(v));
const obj=(v:unknown)=>v&&typeof v==='object'&&!Array.isArray(v)?v as Body:null;
export type EdgeArchiveStore=ReturnType<typeof createEdgeArchiveStore>;
export function createEdgeArchiveStore(query:Query,vehicleAllowed:(vehicle:string)=>boolean=()=>true,deviceAllowed:(device:string)=>boolean=()=>true,pilotDevice:string|null=null){
 return {
  issue:async(subject:string,session:string,p:Body)=>!vehicleAllowed(String(p.vehicleId))||(p.deviceId!==null&&!deviceAllowed(String(p.deviceId)))?{status:'denied'}:(await query('SELECT scc.gps_edge_archive_issue_v1($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::uuid) AS result',
   [subject,session,p.vehicleId,p.periodId,p.scopeId,p.kind,p.deviceId??pilotDevice])).rows[0]?.result,
  claim:async(request:string,device:string,digest:string)=>!deviceAllowed(device)?{status:'denied'}:(await query('SELECT scc.gps_edge_archive_claim_v1($1::uuid,$2::uuid,$3::text) AS result',[request,device,digest])).rows[0]?.result
 };
}
export async function handleEdgeArchive(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:EdgeArchiveStore|undefined,read:(r:IncomingMessage)=>Promise<Body|null>){
 const path=req.url?.split('?')[0],issue=path==='/api/vehicles/owner-edge-archive-issue',claim=path==='/api/vehicles/owner-edge-archive-claim';
 if(!issue&&!claim)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');
 const send=(status:number,data:Body)=>{res.writeHead(status);res.end(JSON.stringify(data));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const p=await read(req);
  if(issue){
   const a=await identity?.verify(req.headers.authorization);
   if(!a||a.kind==='unavailable')return send(503,{status:'unavailable'});
   if(a.kind!=='verified')return send(401,{status:'denied'});
   if(!p||Object.keys(p).length!==5||!['kind','vehicleId','periodId','scopeId','deviceId'].every(k=>Object.hasOwn(p,k))||
    (p.kind!=='PERSONAL'&&p.kind!=='COMPANY')||!uuid(p.vehicleId)||!uuid(p.periodId)||!uuid(p.scopeId)||(p.deviceId!==null&&!uuid(p.deviceId)))return send(400,{status:'invalid'});
   const r=obj(await store.issue(a.subject,a.sessionId,p));
   if(r?.status==='device_unavailable')return send(409,{status:'device_unavailable'});
   if(r?.status==='denied')return send(403,{status:'denied'});
   if(r?.status!=='ready'||!uuid(r.requestId))return send(503,{status:'unavailable'});
   return send(200,{status:'ready',requestId:r.requestId});
  }
  const auth=handset.exec(req.headers.authorization??'');
  if(!auth)return send(401,{status:'denied'});
  if(!p||Object.keys(p).length!==1||!uuid(p.requestId))return send(400,{status:'invalid'});
  const r=obj(await store.claim(p.requestId,auth[2],createHash('sha256').update(auth[1],'utf8').digest('hex')));
  if(r?.status==='denied')return send(403,{status:'denied'});
  const s=obj(r?.scope);
  if(r?.status!=='ready'||!s||(s.kind!=='PERSONAL'&&s.kind!=='COMPANY')||!uuid(s.vehicleId)||!uuid(s.periodId)||!uuid(s.scopeId)||
   !iso(r.from)||!iso(r.through)||Date.parse(r.from)>Date.parse(r.through)||typeof r.viewSeconds!=='number'||!Number.isInteger(r.viewSeconds)||r.viewSeconds<1||r.viewSeconds>120)
   return send(503,{status:'unavailable'});
  return send(200,{status:'ready',scope:{kind:s.kind,vehicleId:s.vehicleId,periodId:s.periodId,scopeId:s.scopeId},from:r.from,through:r.through,viewSeconds:r.viewSeconds});
 }catch{return send(503,{status:'unavailable'});}
}
