import type {IncomingMessage,ServerResponse} from 'node:http';
import type {RouteSuggester} from './route-suggestion.js';
import {draftRoutineFromCompletedRound} from './routine-draft-from-round.js';
import {estimateHistoryRoad} from './owner-history-road.js';
import type {Identity} from './identity.js';
type Body=Record<string,unknown>;
type Scope={kind:'PERSONAL'|'COMPANY';vehicleId:string;periodId:string;scopeId:string};
type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
export type OwnerPositionHistory=((subject:string,session:string,scope:Scope)=>Promise<unknown>)&{
 routineDrafts?:(subject:string,session:string,scope:Scope,details:Body)=>Promise<unknown>;
 companyRouteCopy?:(subject:string,session:string,scope:Scope,details:Body)=>Promise<unknown>;
 routineRoute?:(subject:string,session:string,scope:Scope,details:Body,policy:boolean)=>Promise<unknown>;
 edgePage?:(subject:string,session:string,scope:Scope,details:Body)=>Promise<unknown>;
};
export function createOwnerPositionHistory(query:Query,edgeEnabled=false,companyGrantEnabled=false,edgeVehicleAllowed:(vehicle:string)=>boolean=()=>true,routineEnabled=false,companyRoutineCopyEnabled=false):OwnerPositionHistory{
 const read:OwnerPositionHistory=async(subject,session,s)=>
  (await query('SELECT scc.owner_position_history($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text) AS result',
  [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind])).rows[0]?.result;
 read.routineDrafts=async(subject,session,s,d)=>
  (await query('SELECT scc.owner_routine_route_drafts($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::jsonb) AS result',
  [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind,JSON.stringify(d)])).rows[0]?.result;
 if(edgeEnabled)read.edgePage=async(subject,session,s,d)=>!edgeVehicleAllowed(s.vehicleId)?{status:'closed'}:
  (await query('SELECT scc.gps_edge_owner_history_v1($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::boolean,$8::text,$9::timestamptz,$10::timestamptz) AS result',
  [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind,companyGrantEnabled,d.roundKey,d.after,d.snapshotAt])).rows[0]?.result;
 if(edgeEnabled&&routineEnabled)read.routineRoute=async(subject,session,s,d,policy)=>!edgeVehicleAllowed(s.vehicleId)?{status:"closed"}:
  (await query("SELECT scc."+ (policy?"gps_routine_policy_owner_v1":"gps_routine_route_owner_v1")+"($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::boolean,$8::jsonb) AS result",
  [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind,companyGrantEnabled,JSON.stringify(d)])).rows[0]?.result;
 if(edgeEnabled&&routineEnabled&&companyRoutineCopyEnabled)read.companyRouteCopy=async(subject,session,s,d)=>s.kind!=='COMPANY'?{status:'denied'}:!edgeVehicleAllowed(s.vehicleId)?{status:'closed'}:
  (await query('SELECT scc.gps_routine_company_copy_v1($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::jsonb) AS result',
  [subject,session,s.vehicleId,s.periodId,s.scopeId,s.kind,JSON.stringify(d)])).rows[0]?.result;
 return read;
}
const fields=['kind','vehicleId','periodId','scopeId'] as const;
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const object=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Body:null;
const stamp=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
const number=(x:unknown,lo:number,hi:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=lo&&x<=hi;
const alignment=(x:unknown):x is [number,number][]=>Array.isArray(x)&&x.length>=2&&x.length<=384&&x.every(p=>Array.isArray(p)&&p.length===2&&number(p[0],-80,80)&&number(p[1],-180,180));
const draftName=(x:unknown):x is string=>typeof x==='string'&&x.trim().length>=1&&x.trim().length<=80&&!/[\x00-\x1f\x7f]/.test(x);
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
 const target=req.url?.split('?')[0],estimate=target===path+'-road-estimate',draft=target===path+'-routine-draft',savedDrafts=target===path+'-routine-drafts',edgePage=target===path+'-edge-page',routineRoute=target===path+'-routine-route',routinePolicy=target===path+'-routine-policy',companyCopy=target===path+'-routine-company-copy';
 if(target!==path&&!estimate&&!draft&&!savedDrafts&&!edgePage&&!routineRoute&&!routinePolicy&&!companyCopy)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,b:unknown)=>{res.writeHead(code);res.end(JSON.stringify(b));return true;};
 const unavailable={status:'unavailable'};
 if(!store||(companyCopy&&!store.companyRouteCopy)||((routineRoute||routinePolicy)&&!store.routineRoute)||(edgePage&&!store.edgePage)||((estimate||draft)&&!suggest)||req.url!==target)return send(404,unavailable);
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const a=await identity?.verify(req.headers.authorization);
  if(!a||a.kind==='unavailable')return send(503,unavailable);
  if(a.kind!=='verified')return send(401,{status:'denied'});
  const {subject,sessionId}=a;
  const b=await read(req);
  if(routineRoute||routinePolicy||companyCopy){
   const scope=object(b?.scope),d=object(b?.details);
   if(!b||Object.keys(b).length!==2||!scope||Object.keys(scope).length!==4||!d||
     (scope.kind!=='PERSONAL'&&scope.kind!=='COMPANY')||!fields.slice(1).every(k=>typeof scope[k]==='string'&&uuid.test(scope[k] as string)))return send(400,{status:'invalid'});
   const hash=(x:unknown)=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
   const id=(x:unknown)=>typeof x==='string'&&uuid.test(x);
   if(companyCopy&&scope.kind!=='COMPANY')return send(403,{status:'denied'});
   const valid=companyCopy?
    (d.action==='company-list'&&Object.keys(d).length===3&&typeof d.search==='string'&&d.search.length<=100&&(d.after===null||id(d.after)))||
    (d.action==='company-preview'&&Object.keys(d).length===2&&id(d.sourceRouteId))||
    (d.action==='company-copy'&&Object.keys(d).length===4&&id(d.sourceRouteId)&&hash(d.shapeChecksum)&&draftName(d.name)):
    routineRoute?
    (d.action==='list'&&Object.keys(d).length===1)||(d.action==='preview'&&Object.keys(d).length===2&&hash(d.roundKey))||
    (d.action==='save'&&Object.keys(d).length===4&&hash(d.roundKey)&&hash(d.shapeChecksum)&&draftName(d.name)):
    (d.action==='get'&&Object.keys(d).length===1)||(d.action==='set'&&Object.keys(d).length===3&&(d.routeId===null||id(d.routeId))&&number(d.toleranceMeters,50,3000)&&Number.isInteger(d.toleranceMeters))||
    (d.action==='ack'&&Object.keys(d).length===2&&id(d.noticeId));
   if(!valid)return send(400,{status:'invalid'});
   const r=object(await (companyCopy?store.companyRouteCopy!(subject,sessionId,scope as Scope,d):store.routineRoute!(subject,sessionId,scope as Scope,d,routinePolicy)));
   if(r?.status==='closed')return send(404,unavailable);
   if(r?.status==='denied')return send(403,{status:'denied'});
   if(r?.status==='invalid')return send(400,{status:'invalid'});
   if(['trip_incomplete','route_too_complex'].includes(String(r?.status)))return send(422,{status:r?.status});
   if(['name_exists','route_limit','conflict'].includes(String(r?.status)))return send(409,{status:r?.status});
   const actual=object(r?.scope);
   if(r?.status!=='ready'||!actual||fields.some(k=>actual[k]!==scope[k]))return send(503,unavailable);
   if(companyCopy){
    if(d.action==='company-list'){
     if(!Array.isArray(r.routes)||r.routes.length>50||typeof r.hasMore!=='boolean'||(r.hasMore?!id(r.nextAfter):r.nextAfter!==null))return send(503,unavailable);
     const routes=r.routes.map(object);
     if(routes.some(x=>!x||!id(x.id)||!draftName(x.name)||typeof x.vehicleLabel!=='string'||x.vehicleLabel.length>100))return send(503,unavailable);
     return send(200,{status:'ready',scope,routes:routes.map(x=>({id:x!.id,name:x!.name,vehicleLabel:x!.vehicleLabel})),hasMore:r.hasMore,nextAfter:r.nextAfter});
    }
    if(d.action==='company-preview'){
     if(r.sourceRouteId!==d.sourceRouteId||!draftName(r.name)||!alignment(r.alignment)||!hash(r.shapeChecksum))return send(503,unavailable);
     return send(200,{status:'ready',scope,sourceRouteId:r.sourceRouteId,name:r.name,alignment:r.alignment,shapeChecksum:r.shapeChecksum});
    }
    const saved=object(r.savedRoute);
    if(!saved||!id(saved.id)||!draftName(saved.name)||!alignment(saved.alignment))return send(503,unavailable);
    return send(200,{status:'ready',scope,savedRoute:{id:saved.id,name:saved.name,alignment:saved.alignment}});
   }
   return send(200,r);
  }
  if(edgePage){
   const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
   const edgeScope=b&&{kind:b.kind,vehicleId:b.vehicleId,periodId:b.periodId,scopeId:b.scopeId};
   if(!b||!edgeScope||Object.keys(b).length!==7||!Object.keys(b).every(k=>[...fields,'roundKey','after','snapshotAt'].includes(k))||
      (b.kind!=='PERSONAL'&&b.kind!=='COMPANY')||!fields.slice(1).every(k=>typeof b[k]==='string'&&uuid.test(b[k] as string))||
      (b.roundKey!==null&&!hash(b.roundKey))||(b.after!==null&&!stamp(b.after))||(b.snapshotAt!==null&&!stamp(b.snapshotAt)))
     return send(400,{status:'invalid'});
   const s=edgeScope as Scope;
   const d=object(await store.edgePage!(subject,sessionId,s,{roundKey:b.roundKey,after:b.after,snapshotAt:b.snapshotAt}));
   if(d?.status==='closed')return send(404,unavailable);
   if(d?.status==='denied')return send(403,{status:'denied'});
   if(d?.status==='invalid')return send(400,{status:'invalid'});
   const actual=object(d?.scope);
   if(d?.status!=='ready'||!actual||fields.some(k=>actual[k]!==s[k])||d.roundKey!==b.roundKey||!stamp(d.snapshotAt)||
      typeof d.hasMore!=='boolean'||(d.nextAfter!==null&&!stamp(d.nextAfter))||!Array.isArray(d.rounds)||d.rounds.length>100||
      !Array.isArray(d.points)||d.points.length>500)return send(503,unavailable);
   const pts=d.points.map(point);
   if(pts.some((p,i)=>!p||(i>0&&p.occurredAt<=pts[i-1]!.occurredAt)))return send(503,unavailable);
   const rs=d.rounds.map(raw=>{
    const r=object(raw);
    if(!r||!hash(r.roundKey)||!stamp(r.startedAt)||typeof r.edge!=='boolean'||typeof r.partial!=='boolean'||
      (r.state!=='active'&&r.state!=='stopped'&&r.state!=='ended_without_stop')||
      (r.state==='active'?r.endedAt!==null:!stamp(r.endedAt)||r.endedAt<r.startedAt))return null;
    return {roundKey:r.roundKey,startedAt:r.startedAt,endedAt:r.endedAt,state:r.state,edge:r.edge,partial:r.partial};
   });
   if(rs.some(r=>!r)||new Set(rs.map(r=>r!.roundKey)).size!==rs.length||
     (b.roundKey===null?pts.length!==0:rs.length!==0)||(d.hasMore&&d.nextAfter===null))
    return send(503,unavailable);
   return send(200,{status:'ready',scope:s,roundKey:d.roundKey,snapshotAt:d.snapshotAt,rounds:rs,points:pts,hasMore:d.hasMore,nextAfter:d.nextAfter});
  }
  const round=b&&(estimate||draft)?object(b.round):null;
  const roundSelector=round&&Object.keys(round).length===2&&roundNumber(round.number)&&stamp(round.startedAt)?{number:round.number,startedAt:round.startedAt}:null;
  const hasWaypoints=!!b&&draft&&Object.hasOwn(b,'via');
  const waypoints=hasWaypoints?parseDraftWaypoints(b?.via):new Map<number,[number,number][]>();
  const save=b&&draft?object(b.save):null;
  const acceptedSave=save&&Object.keys(save).length===2&&draftName(save.name)&&alignment(save.alignment)?{name:save.name.trim(),alignment:save.alignment}:null;
  const allowed=[...fields,...(estimate?['through']:[]),...(roundSelector?['round']:[]),...(hasWaypoints?['via']:[]),...(acceptedSave?['save']:[])];
  if(!b||Object.keys(b).length!==allowed.length||Object.keys(b).some(k=>!allowed.includes(k))||(estimate&&!stamp(b.through))||(draft&&(!roundSelector||!waypoints))||(b.kind!=='PERSONAL'&&b.kind!=='COMPANY')||
   !fields.slice(1).every(k=>typeof b[k]==='string'&&uuid.test(b[k] as string)))return send(400,{status:'invalid'});
  const s={kind:b.kind,vehicleId:b.vehicleId,periodId:b.periodId,scopeId:b.scopeId} as Scope;
  async function useDraftStore(details:Body){
   const result=object(await store?.routineDrafts?.(subject,sessionId,s,details));
   if(result?.status==='denied')return send(403,{status:'denied'});
   if(result?.status==='name_exists'||result?.status==='conflict')return send(409,{status:result.status});
   if(result?.status==='invalid')return send(400,{status:'invalid'});
   const scope=object(result?.scope);
   if(result?.status!=='ready'||!scope||fields.some(k=>scope[k]!==s[k]))return send(503,unavailable);
   return send(200,{status:'ready',scope:s,...(details.action==='list'?{drafts:result.drafts}:{savedDraft:result.savedDraft})});
  }
  if(savedDrafts)return store.routineDrafts?await useDraftStore({action:'list'}):send(404,unavailable);
  if(acceptedSave&&!store.routineDrafts)return send(404,unavailable);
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
   if(acceptedSave){
    if(!preview.alignment||preview.incomplete||JSON.stringify(preview.alignment)!==JSON.stringify(acceptedSave.alignment))
     return send(409,{status:'review_changed'});
    return await useDraftStore({action:'save',name:acceptedSave.name,alignment:preview.alignment,
     sourceStartedAt:selected.startedAt,sourceEndedAt:selected.endedAt,sourceRound:selected.number,
     estimatedGapCount:preview.segments.filter(x=>x.kind==='signal_gap').length});
   }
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
