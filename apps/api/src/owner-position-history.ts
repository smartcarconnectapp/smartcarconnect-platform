import type {IncomingMessage,ServerResponse} from 'node:http';
import type {RouteSuggester} from './route-suggestion.js';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
type Scope={kind:'PERSONAL'|'COMPANY';vehicleId:string;periodId:string;scopeId:string};
type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
export type OwnerPositionHistory=(subject:string,session:string,scope:Scope)=>Promise<unknown>;
export const createOwnerPositionHistory=(query:Query):OwnerPositionHistory=>async(subject,session,s)=>
 (await query('SELECT scc.owner_position_history($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text) AS result',
 [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind])).rows[0]?.result;
const fields=['kind','vehicleId','periodId','scopeId'] as const;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const object=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Body:null;
const stamp=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
const number=(x:unknown,lo:number,hi:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=lo&&x<=hi;
function point(x:unknown){
 const p=object(x);
 if(!p||!stamp(p.occurredAt)||!stamp(p.receivedAt)||Date.parse(p.occurredAt)>Date.parse(p.receivedAt)||
   !number(p.latitude,-90,90)||!number(p.longitude,-180,180)||!number(p.accuracyMeters,0,10000)||typeof p.segmentStart!=='boolean')return null;
 return {occurredAt:p.occurredAt,receivedAt:p.receivedAt,latitude:p.latitude,longitude:p.longitude,accuracyMeters:p.accuracyMeters,segmentStart:p.segmentStart};
}
type Point=NonNullable<ReturnType<typeof point>>;
type Anchor=[number,number];
const meters=(a:Anchor,b:Anchor)=>111195*Math.hypot(a[0]-b[0],(a[1]-b[1])*Math.cos((a[0]+b[0])*Math.PI/360));
async function estimateRoads(points:Point[],suggest:RouteSuggester){
 const groups:Anchor[][]=[];
 let group:Anchor[]=[],previous:Point|undefined;
 const close=()=>{if(group.length>=2)groups.push(group);group=[];};
 for(const p of points){
  const a:Anchor=[p.latitude,p.longitude];
  const gap=previous?Date.parse(p.occurredAt)-Date.parse(previous.occurredAt):0;
  if(p.segmentStart||gap>420000||gap<0||(previous&&Math.abs(previous.longitude-p.longitude)>180))close();
  previous=p;
  if(Math.abs(p.latitude)>80||p.accuracyMeters>100){close();continue;}
  if(!group.length||meters(group.at(-1)!,a)>=20)group.push(a);
 }
 close();
 const recent=groups.slice(-3);
 const lines=(await Promise.all(recent.map(async group=>{
  try{return await suggest(group);}catch{return null;}
 }))).filter((line):line is Anchor[]=>!!line);
 return {lines,partial:lines.length!==groups.length};
}
export async function handleOwnerPositionHistory(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:OwnerPositionHistory|undefined,read:(req:IncomingMessage)=>Promise<Body|null>,suggest?:RouteSuggester){
 const path='/api/vehicles/owner-position-history';
 const estimatePath=path+'-road-estimate';
 const target=req.url?.split('?')[0],estimate=target===estimatePath;
 if(target!==path&&!estimate)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,b:unknown)=>{res.writeHead(code);res.end(JSON.stringify(b));return true;};
 const unavailable={status:'unavailable'};
 if(!store||(estimate&&!suggest)||req.url!==target)return send(404,unavailable);
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const a=await identity?.verify(req.headers.authorization);
  if(!a||a.kind==='unavailable')return send(503,unavailable);
  if(a.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  if(!b||Object.keys(b).length!==fields.length||(b.kind!=='PERSONAL'&&b.kind!=='COMPANY')||
   !fields.slice(1).every(k=>typeof b[k]==='string'&&uuid.test(b[k] as string)))return send(400,{status:'invalid'});
  const s={kind:b.kind,vehicleId:b.vehicleId,periodId:b.periodId,scopeId:b.scopeId} as Scope;
  const r=object(await store(a.subject,a.sessionId,s)),returned=object(r?.scope);
  if(r?.status==='denied')return send(403,{status:'denied'});
  if(r?.status!=='ready'||!returned||fields.some(k=>returned[k]!==s[k])||!Array.isArray(r.points)||r.points.length>100)return send(503,unavailable);
  const points=r.points.map(point);
  if(points.some((p,i)=>!p||(i===0&&!p.segmentStart)||(i>0&&p.occurredAt<points[i-1]!.occurredAt)))return send(503,unavailable);
  if(estimate&&suggest)return send(200,{status:'ready',scope:s,...await estimateRoads(points as Point[],suggest)});
  return send(200,{status:'ready',scope:s,points});
 }catch{return send(503,unavailable);}
}
