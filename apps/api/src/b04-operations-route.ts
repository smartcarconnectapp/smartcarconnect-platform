import type {IncomingMessage, ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {evaluateRoutineRoute} from './b04-routine-route.js';
type Query=(sql:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>;
type Body=Record<string,unknown>;
type Scope={subject:string;sessionId:string;assignmentId:string};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const keys=(b:Body,...k:string[])=>Object.keys(b).length===k.length&&k.every(x=>Object.hasOwn(b,x));
const iso=(v:unknown)=>typeof v==='string'&&v.length===24&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString()===v;
function coordinate(v:unknown){
 if(!v||typeof v!=='object'||!keys(v as Body,'latitude','longitude'))return null;
 const {latitude,longitude}=v as Body;
 return typeof latitude==='number'&&Number.isFinite(latitude)&&Math.abs(latitude)<=80&&
  typeof longitude==='number'&&Number.isFinite(longitude)&&Math.abs(longitude)<=180?{latitude,longitude}:null;
}
function sanitizeRoutes(v:unknown){
 if(!Array.isArray(v)||v.length>8)return null;
 const result=[];
 const ids=new Set<string>();
 for(const r of v){
  if(!r||typeof r!=='object'||!keys(r,'id','coordinates','toleranceMeters')||typeof r.id!=='string'||
    !/^[a-zA-Z0-9_-]{1,40}$/.test(r.id)||ids.has(r.id)||typeof r.toleranceMeters!=='number'||
    !Number.isFinite(r.toleranceMeters)||r.toleranceMeters<25||r.toleranceMeters>3000||
    !Array.isArray(r.coordinates)||r.coordinates.length<2||r.coordinates.length>40)return null;
  const points=r.coordinates.map(coordinate);
  if(points.some((p:ReturnType<typeof coordinate>,i:number)=>{
   if(!p)return true;
   const q=points[i-1];
   return Boolean(q&&(Math.abs(p.latitude-q.latitude)>.1||
    Math.abs(((p.longitude-q.longitude+540)%360)-180)>.1));
  }))return null;
  ids.add(r.id);result.push({id:r.id,coordinates:points,toleranceMeters:r.toleranceMeters});
 }
 return result;
}
type Input={profile:Parameters<typeof evaluateRoutineRoute>[0];points:Parameters<typeof evaluateRoutineRoute>[1];
 exceptions:Parameters<typeof evaluateRoutineRoute>[2];serverNow:string};
export function createB04Store(query:Query) {
 const call=async(scope:Scope,action:string,body:Body)=>{
  try{
   const {rows}=await query('SELECT scc.b04_route_review($1::uuid,$2::uuid,$3::uuid,$4::text,$5::jsonb) AS result',
    [scope.subject,scope.sessionId,scope.assignmentId,action,JSON.stringify(body)]);
   const r=rows[0]?.result;
   if(!r||typeof r!=='object'||!('status' in r))return {status:'unavailable'};
   return r as Body&{status:string};
  }catch{return {status:'unavailable'};}
 };
 return async(scope:Scope,action:string,body:Body)=>{
  if(action!=='evaluate')return call(scope,action,body);
  const v=await call(scope,'inputs',{});
  if(v.status!=='ready')return {status:v.status};
  if(!('profile' in v)||!v.profile)return {status:'ready',finding:'finding' in v?v.finding:'unknown'};
  try{
   const input=v as unknown as Input;
   const f=evaluateRoutineRoute(input.profile,input.points,input.exceptions,
    {maxGapMs:420000,minCoverageMs:180000,maxAccuracyMeters:30},Date.parse(input.serverNow));
   if(f.evidenceIds.length!==2||f.status==='free_mode')return {status:'ready',finding:f.status};
   return await call(scope,'record',{profileId:input.profile.id,finding:f.status,firstId:f.evidenceIds[0],secondId:f.evidenceIds[1]});
  }catch{return {status:'unavailable'};}
 };
}
export type B04Store=ReturnType<typeof createB04Store>;
export async function handleB04(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:B04Store|undefined,
 read:(req:IncomingMessage)=>Promise<Body|null>){
 const path='/api/b04/routes';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try {
  const actor=await identity?.verify(req.headers.authorization);
  if(!actor||actor.kind==='unavailable')return send(503,{status:'unavailable'});
  if(actor.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||typeof b.assignmentId!=='string'||!uuid.test(b.assignmentId))return send(400,{status:'invalid'});
  let payload:Body={};
  const action=b.action;
  if(action==='configure'){
   const routes=sanitizeRoutes(b.routes);
   if(!keys(b,'action','assignmentId','expectedRevision','mode','routes')||typeof b.expectedRevision!=='number'||
    !Number.isSafeInteger(b.expectedRevision)||b.expectedRevision<0||b.expectedRevision>2147483646||!routes||
    !(b.mode==='routine'&&routes.length>0||b.mode==='free'&&routes.length===0))return send(400,{status:'invalid'});
   payload={expectedRevision:b.expectedRevision,mode:b.mode,routes};
  }else if(action==='exception'){
   if(!keys(b,'action','assignmentId','profileId','from','to')||typeof b.profileId!=='string'||!uuid.test(b.profileId)||
    !iso(b.from)||!iso(b.to))return send(400,{status:'invalid'});
   payload={profileId:b.profileId,from:b.from,to:b.to};
  }else if(!(action==='evaluate'||action==='read')||!keys(b,'action','assignmentId'))return send(400,{status:'invalid'});
  const result=await store({subject:actor.subject,sessionId:actor.sessionId,assignmentId:b.assignmentId},action,payload);
  return send(result.status==='ready'?200:result.status==='denied'?403:result.status==='invalid'?400:result.status==='conflict'?409:503,result);
 }catch{return send(503,{status:'unavailable'});}
}
