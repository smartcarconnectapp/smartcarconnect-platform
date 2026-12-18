import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {createB07Store} from './b07-answer-route.js';
type Query=(sql:string,args:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
type Body=Record<string,unknown>;
const validId=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
type Row={vehicleId:string;label:string|null;assignmentState:'none'|'one'|'ambiguous';snapshot:unknown};
const priority:Record<string,number>={attention:0,unknown:1,recent_operational_evidence:2,intentionally_inactive:3};
export function createB07FleetStore(query:Query){
 return async(subject:string,session:string,org:string,after:string|null)=>{
  try{
   const {rows}=await query('SELECT scc.b07_owner_fleet_answer($1::uuid,$2::uuid,$3::uuid,$4::uuid) AS result',[subject,session,org,after]);
   const r=rows[0]?.result as {status:string;items?:Row[];next?:unknown}|undefined;
   if(r?.status==='denied')return {status:'denied'} as const;
   if(r?.status!=='ready'||!Array.isArray(r.items)||r.items.length>12||!(r.next===null||validId(r.next)))return {status:'unavailable'} as const;
   const seen=new Set<string>();
   const out=[];
   for(const v of r.items){
    if(!validId(v.vehicleId)||seen.has(v.vehicleId)||!['none','one','ambiguous'].includes(v.assignmentState))return {status:'unavailable'} as const;
    seen.add(v.vehicleId);
    // Run the existing projection on the scoped SQL snapshot; it performs no additional DB read.
    const store=createB07Store(async()=>({rows:[{result:v.snapshot}]}));
    const x=v.assignmentState==='one'?await store(subject,session,''):null;
    if(x?.status==='denied')return {status:'denied'} as const;
    const available=x?.status==='ready'&&x.validForMs>0;
    out.push({vehicleId:v.vehicleId,label:typeof v.label==='string'?v.label.slice(0,120):null,assignmentState:v.assignmentState,
      operational:available?x.operational:'unknown',reviewCount:available?x.attention.length:0,pendingRoute:available?x.pendingRoute:false,
      validForMs:available?x.validForMs:30000});
   }
   out.sort((a,b)=>priority[a.operational]-priority[b.operational]||b.reviewCount-a.reviewCount||Number(b.pendingRoute)-Number(a.pendingRoute)||a.vehicleId.localeCompare(b.vehicleId));
   return {status:'ready',items:out,next:r.next} as const;
  }catch{return {status:'unavailable'} as const;}
 };
}
export type B07FleetStore=ReturnType<typeof createB07FleetStore>;
export async function handleB07Fleet(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B07FleetStore|undefined,
 read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b07/owner-fleet-answer';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||Object.keys(b).length!==2||!validId(b.organizationId)||!(b.after===null||validId(b.after)))return send(400,{status:'invalid'});
  const value=await store(actor.subject,actor.sessionId,b.organizationId,b.after);
  return send(value.status==='ready'?200:value.status==='denied'?403:503,value);
 }catch{return send(503,{status:'unavailable'});}
}
