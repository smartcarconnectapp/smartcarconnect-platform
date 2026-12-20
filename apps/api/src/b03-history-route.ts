import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {buildVehicleHistory,type HistoryFix} from './b03-history.js';

type Body=Record<string,unknown>;
type Query=(sql:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const day=86400000;
const dateIso=(v:unknown):number=>typeof v==='string'&&/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString()===v?Date.parse(v):NaN;
const policy={expectedIntervalMs:300000,maxGapMs:420000,maxAccuracyMeters:30,minMovementMeters:35,maxSpeedMetersPerSecond:55};
export function createB03Store(query:Query){
 return async(subject:string,session:string,assignment:string,from:string,to:string)=>{
  try{
   const res=await query('SELECT scc.b03_android_history($1::uuid,$2::uuid,$3::uuid,$4::timestamptz,$5::timestamptz) AS result',
      [subject,session,assignment,from,to]);
   const r=res.rows[0]?.result as {status:string;points?:HistoryFix[];serverNow?:string;expiresAt?:string}|undefined;
   if(r?.status==='denied'||r?.status==='invalid'||r?.status==='too_many')return {status:r.status} as const;
   const now=Date.parse(r?.serverNow??''), expiry=Date.parse(r?.expiresAt??'');
   if(r?.status!=='ready'||!Array.isArray(r.points)||r.points.length>2000||!Number.isFinite(now)||!(expiry>now))
    return {status:'unavailable'} as const;
   const {slices,...totals}=buildVehicleHistory(r.points,policy);
   // Expose no opaque source/session or database IDs and no raw coordinates outside the read scope.
   const points=r.points.filter(p=>Number.isFinite(p.accuracyMeters)&&p.accuracyMeters>0&&p.accuracyMeters<=policy.maxAccuracyMeters&&Number.isFinite(p.latitude)&&Math.abs(p.latitude)<=90&&Number.isFinite(p.longitude)&&Math.abs(p.longitude)<=180)
    .map(({occurredAtMs,latitude,longitude,accuracyMeters})=>({occurredAtMs,latitude,longitude,accuracyMeters}));
   return {status:'ready',source:'personal_phone',validForMs:Math.min(60000,expiry-now),
    slices:slices.map(({sourceId:_,...segment})=>segment),points,...totals} as const;
  }catch{return {status:'unavailable'} as const;}
 };
}
export type B03Store=ReturnType<typeof createB03Store>;
export async function handleB03(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:B03Store|undefined,read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b03/android/history';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,result:unknown)=>{res.writeHead(code);res.end(JSON.stringify(result));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||Object.keys(b).length!==3||typeof b.assignmentId!=='string'||!uuid.test(b.assignmentId)||
    typeof b.from!=='string'||typeof b.to!=='string')return send(400,{status:'invalid'});
  const from=dateIso(b.from),to=dateIso(b.to);
  if(!Number.isFinite(from)||!(to>from&&to-from<=day))return send(400,{status:'invalid'});
  const result=await store(actor.subject,actor.sessionId,b.assignmentId,b.from,b.to);
  return send(result.status==='ready'?200:result.status==='too_many'?422:result.status==='denied'?403:result.status==='invalid'?400:503,result);
 }catch{return send(503,{status:'unavailable'});}
}
