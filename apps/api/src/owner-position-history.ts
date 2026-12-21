import type {IncomingMessage,ServerResponse} from 'node:http';
import type {RouteSuggester} from './route-suggestion.js';
import {draftRoutineFromCompletedRound} from './routine-draft-from-round.js';
import {estimateHistoryRoad} from './owner-history-road.js';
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
const roundNumber=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>0&&x<=3000;
function parseDraftWaypoints(value:unknown):Map<number,[number,number][]>|null{
 const result=new Map<number,[number,number][]>();
 if(!Array.isArray(value)||value.length>12)return null;
 let total=0;
 for(const raw of value){
  const x=object(raw);
  if(!x||Object.keys(x).length!==2||typeof x.gap!=='number'||!Number.isInteger(x.gap)||x.gap<0||x.gap>=12||result.has(x.gap)||
  !Array.isArray(x.points)||x.points.length<1||x.points.length>3)return null;
  if(!x.points.every(p=>Array.isArray(p)&&p.length===2&&number(p[0],-80,80)&&number(p[1],-180,180)))return null;
  total+=x.points.length;
  if(total>12)return null;
  result.set(x.gap,x.points as [number,number][]);
 }
 return result;
}
function historyRound(x:unknown){
 const r=object(x);
 if(!r||!roundNumber(r.number)||!stamp(r.startedAt)||typeof r.partial!=='boolean')return null;
 if(r.state==='active'&&r.endedAt===null)return {number:r.number,startedAt:r.startedAt,endedAt:null,state:r.state,partial:r.partial};
 if((r.state==='stopped'||r.state==='ended_without_stop')&&stamp(r.endedAt)&&r.endedAt>=r.startedAt)
  return {number:r.number,startedAt:r.startedAt,endedAt:r.endedAt,state:r.state,partial:r.partial};
 return null;
}
function point(x:unknown){
 const p=object(x);
 if(!p||!stamp(p.occurredAt)||!stamp(p.receivedAt)||Date.parse(p.occurredAt)>Date.parse(p.receivedAt)||
   !number(p.latitude,-90,90)||!number(p.longitude,-180,180)||!number(p.accuracyMeters,0,10000)||typeof p.segmentStart!=='boolean')return null;
 return {occurredAt:p.occurredAt,receivedAt:p.receivedAt,latitude:p.latitude,longitude:p.longitude,accuracyMeters:p.accuracyMeters,segmentStart:p.segmentStart,...(roundNumber(p.round)?{round:p.round}:{})};
}
export async function handleOwnerPositionHistory(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:OwnerPositionHistory|undefined,read:(req:IncomingMessage)=>Promise<Body|null>,suggest?:RouteSuggester){
 const path='/api/vehicles/owner-position-history';
 const target=req.url?.split('?')[0],estimate=target===path+'-road-estimate',draft=target===path+'-routine-draft';
 if(target!==path&&!estimate&&!draft)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,b:unknown)=>{res.writeHead(code);res.end(JSON.stringify(b));return true;};
 const unavailable={status:'unavailable'};
 if(!store||((estimate||draft)&&!suggest)||req.url!==target)return send(404,unavailable);
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const a=await identity?.verify(req.headers.authorization);
  if(!a||a.kind==='unavailable')return send(503,unavailable);
  if(a.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req);
  const round=b&&(estimate||draft)?object(b.round):null;
  const roundSelector=round&&Object.keys(round).length===2&&roundNumber(round.number)&&stamp(round.startedAt)?{number:round.number,startedAt:round.startedAt}:null;
  const hasWaypoints=!!b&&draft&&Object.hasOwn(b,'via');
  const waypoints=hasWaypoints?parseDraftWaypoints(b?.via):new Map<number,[number,number][]>();
  const allowed=[...fields,...(estimate?['through']:[]),...(roundSelector?['round']:[]),...(hasWaypoints?['via']:[])];
  if(!b||Object.keys(b).length!==allowed.length||Object.keys(b).some(k=>!allowed.includes(k))||(estimate&&!stamp(b.through))||(draft&&(!roundSelector||!waypoints))||(b.kind!=='PERSONAL'&&b.kind!=='COMPANY')||
   !fields.slice(1).every(k=>typeof b[k]==='string'&&uuid.test(b[k] as string)))return send(400,{status:'invalid'});
  const s={kind:b.kind,vehicleId:b.vehicleId,periodId:b.periodId,scopeId:b.scopeId} as Scope;
  const r=object(await store(a.subject,a.sessionId,s)),returned=object(r?.scope);
  if(r?.status==='denied')return send(403,{status:'denied'});
  if(r?.status!=='ready'||!returned||fields.some(k=>returned[k]!==s[k])||!Array.isArray(r.points)||r.points.length>1500)return send(503,unavailable);
  const points=r.points.map(point);
  if(points.some((p,i)=>!p||(i===0&&!p.segmentStart)||(i>0&&p.occurredAt<points[i-1]!.occurredAt)))return send(503,unavailable);
  const rounds=r.rounds===undefined?undefined:Array.isArray(r.rounds)&&r.rounds.length<=3000?r.rounds.map(historyRound):null;
  const index=new Map((rounds??[]).flatMap(q=>q?[[q.number,q] as const]:[]));
  if(rounds===null||(rounds&&(index.size!==rounds.length||points.some(p=>!p?.round||!index.has(p.round)))))return send(503,unavailable);
  if(draft&&suggest&&roundSelector){
   const selected=index.get(roundSelector.number);
   if(!selected||selected.startedAt!==roundSelector.startedAt||selected.state!=='stopped'||!selected.endedAt)
    return send(422,{status:'trip_incomplete'});
   const preview=await draftRoutineFromCompletedRound(points.filter((p):p is NonNullable<typeof p>=>p?.round===selected.number),{
    startedAt:selected.startedAt,endedAt:selected.endedAt,partial:selected.partial,
   },suggest,waypoints??undefined);
   if(!preview)return send(422,{status:'trip_incomplete'});
   // Rendering a proposal never writes a route or changes the next trip's monitoring mode.
   const fresh=object(await store(a.subject,a.sessionId,s)),freshScope=object(fresh?.scope);
   if(fresh?.status==='denied')return send(403,{status:'denied'});
   if(fresh?.status!=='ready'||!freshScope||fields.some(k=>freshScope[k]!==s[k])||!Array.isArray(fresh.rounds)||
    !fresh.rounds.some(raw=>{const x=historyRound(raw);return x?.number===selected.number&&x.startedAt===selected.startedAt&&x.endedAt===selected.endedAt&&x.state==='stopped';}))
    return send(409,{status:'conflict'});
   return send(200,{status:'ready',scope:s,round:roundSelector,draft:preview});
  }
  if(estimate&&suggest){
   const through=b.through as string;
   const selected=roundSelector?index.get(roundSelector.number):undefined;
   const response={status:'ready',scope:s,through,...(roundSelector?{round:roundSelector}:{})};
   if(roundSelector&&(!selected||selected.startedAt!==roundSelector.startedAt))return send(200,{...response,lines:[],partial:true});
   const eligible=points.filter((p):p is NonNullable<typeof p>=>!!p&&(!selected||p.round===selected.number));
   if(!eligible.some(p=>p.occurredAt===through))return send(200,{...response,lines:[],partial:true});
   const result=await estimateHistoryRoad(eligible.filter(p=>p.occurredAt<=through),suggest);
   return send(200,{...response,...result,partial:result.partial||selected?.partial===true});
  }
  return send(200,{status:'ready',scope:s,points,...(rounds?{rounds}:{})});
 }catch{return send(503,unavailable);}
}
