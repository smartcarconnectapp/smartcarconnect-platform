import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {reconcileVehicleCost} from './b05-vehicle-cost.js';
import {buildVehicleHistory,type HistoryFix} from './b03-history.js';
type Query=(sql:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
type Body=Record<string,unknown>;
type Scope=Parameters<typeof reconcileVehicleCost>[0];
type Cash=NonNullable<Parameters<typeof reconcileVehicleCost>[1]>['cashByCurrency'];
type Payload={scope:Scope;cash:Cash;expenseKinds:Array<Cash[number]&{kind:string}>;verifiedMeters:number|null;points:HistoryFix[]};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const iso=(x:unknown):x is string=>typeof x==='string'&&x.length===24&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString()===x;
const policy={expectedIntervalMs:300000,maxGapMs:420000,maxAccuracyMeters:30,minMovementMeters:35,maxSpeedMetersPerSecond:55};
export function createB05Store(query:Query) {
 return async(subject:string,session:string,assignment:string,from:string,to:string)=>{
  try {
   const {rows}=await query('SELECT scc.b05_vehicle_cost($1::uuid,$2::uuid,$3::uuid,$4::timestamptz,$5::timestamptz) AS result',[subject,session,assignment,from,to]);
   const r=rows[0]?.result as (Payload&{status:string})|undefined;
   if(r?.status==='denied'||r?.status==='invalid'||r?.status==='outside_period'||r?.status==='mixed_use_not_supported')return {status:r.status};
   if(r?.status!=='ready'||r.scope?.fromMs!==Date.parse(from)||r.scope?.toMs!==Date.parse(to)||!Array.isArray(r.cash)||
     !Array.isArray(r.expenseKinds)||!Array.isArray(r.points)||r.points.length>2000)return {status:'unavailable'};
   const duration=r.scope.toMs-r.scope.fromMs, h=buildVehicleHistory(r.points,policy);
   const result=reconcileVehicleCost(r.scope,{...r.scope,cashByCurrency:r.cash,complete:true},
    Number.isSafeInteger(r.verifiedMeters)&&Number(r.verifiedMeters)>=0
     ?{...r.scope,source:'verified_odometer',meters:Number(r.verifiedMeters),coveredMs:duration,blockedMs:0,quality:'usable'}:null,
    h.estimatedMeters===null?null:{...r.scope,source:'phone_estimate',meters:h.estimatedMeters,coveredMs:h.observedMs,
     blockedMs:duration-h.observedMs,quality:'usable'});
   return {status:'ready',currencyBreakdown:result.cash.length?r.expenseKinds.filter(x=>result.cash.some(c=>c.currency===x.currency)&&
    ['GENERAL','FUEL','CHARGING','SERVICE','COMPLIANCE'].includes(x.kind)&&Number.isSafeInteger(x.minorUnits)&&
    Number.isSafeInteger(x.entryCount)&&x.entryCount>0):[],cash:result.cash,observed:result.observed,estimate:result.estimate,
    costPerKm:result.costPerKm,coverage:result.status};
  }catch{return {status:'unavailable'};}
 };
}
export type B05Store=ReturnType<typeof createB05Store>;
export async function handleB05(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B05Store|undefined,
 read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b05/vehicle-cost';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try {
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||Object.keys(b).length!==3||typeof b.assignmentId!=='string'||!uuid.test(b.assignmentId)||!iso(b.from)||!iso(b.to))return send(400,{status:'invalid'});
  const duration=Date.parse(b.to)-Date.parse(b.from);
  if(!(duration>0&&duration<=86400000))return send(400,{status:'invalid'});
  const result=await store(actor.subject,actor.sessionId,b.assignmentId,b.from,b.to);
  return send(result.status==='denied'?403:result.status==='invalid'?400:result.status==='unavailable'?503:200,result);
 }catch{return send(503,{status:'unavailable'});}
}
