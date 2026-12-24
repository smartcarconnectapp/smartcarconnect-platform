import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
type Row=Record<string,unknown>;
type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
type MissionStop={id:string;label:string;latitude:number;longitude:number;radiusMeters:number;dwellMinutes:number;notifyOverrun:boolean};
type Input={action:'inbox'|'get'|'set'|'acknowledge'|'speed-get'|'speed-set'|'mission-get'|'mission-set';stops?:MissionStop[];noticeId?:string;noticeKind?:'stationary'|'signal_lost'|'overspeed'|'off_route';kind?:'PERSONAL'|'COMPANY';vehicleId?:string;periodId?:string;scopeId?:string;thresholdMinutes?:number;limitKmh?:number;enabled?:boolean};
export type OwnerStationaryAlerts=(subject:string,session:string,input:Input)=>Promise<unknown>;
export const createOwnerStationaryAlerts=(query:Query,speedEnabled=false,missionEnabled=false,routineEnabled=false):OwnerStationaryAlerts=>async(subject,session,input)=>{
 const speed=async(action:string)=>(await query('SELECT scc.gps_speed_owner_v1($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::text,$8::integer,$9::boolean,$10::uuid) AS result',
 [subject,session,input.kind??null,input.vehicleId??null,input.periodId??null,input.scopeId??null,action,input.limitKmh??null,input.enabled??null,input.noticeId??null])).rows[0]?.result;
 const routine=async()=>(await query('SELECT scc.gps_routine_inbox_v1($1::uuid,$2::uuid,$3::uuid) AS result',[subject,session,input.noticeId??null])).rows[0]?.result;
 if(input.noticeKind==='off_route')return routineEnabled?routine():{status:'denied'};
 if(input.action==='speed-get'||input.action==='speed-set'||input.noticeKind==='overspeed')
  return speedEnabled?speed(input.noticeKind==='overspeed'?'ack':input.action.slice(6)):{status:'denied'};
 if(input.action==='mission-get'||input.action==='mission-set'){
  if(!missionEnabled)return {status:'denied'};
  return (await query('SELECT scc.gps_mission_owner_v1($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::text,$8::jsonb) AS result',
   [subject,session,input.kind,input.vehicleId,input.periodId,input.scopeId,input.action.slice(8),input.stops?JSON.stringify(input.stops):null])).rows[0]?.result;
 }
 if(input.action==='inbox'||input.action==='acknowledge'){
  const original=(await query((missionEnabled?'SELECT scc.gps_mission_inbox_v1($1::uuid,$2::uuid,$3::uuid,$4::text) AS result':'SELECT scc.owner_location_notice_inbox($1::uuid,$2::uuid,$3::uuid,$4::text) AS result'),
   [subject,session,input.noticeId??null,input.noticeKind??null])).rows[0]?.result;
  if(input.action!=='inbox'||(!speedEnabled&&!routineEnabled))return original;
  const old=object(original);if(old?.status!=='ready'||!Array.isArray(old.events))return original;
  const events=[...old.events];
  if(speedEnabled)try{const recent=object(await speed('inbox'));if(recent?.status==='ready'&&Array.isArray(recent.events))events.push(...recent.events);}catch{/* independent */}
  if(routineEnabled)try{const recent=object(await routine());if(recent?.status==='ready'&&Array.isArray(recent.events))events.push(...recent.events);}catch{/* independent */}
  return {status:'ready',events:events.sort((a,b)=>String(b?.observedAt??'').localeCompare(String(a?.observedAt??''))).slice(0,20)};
 }
 return (await query('SELECT scc.owner_stationary_alerts($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::text,$8::integer,$9::boolean) AS result',
 [subject,session,input.kind??null,input.vehicleId??null,input.periodId??null,input.scopeId??null,input.action,input.thresholdMinutes??null,input.enabled??null])).rows[0]?.result;
};
const object=(x:unknown)=>x!==null&&typeof x==='object'&&!Array.isArray(x)?x as Row:null;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
const threshold=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=5&&x<=120;
const speedLimit=(x:unknown):x is number=>typeof x==='number'&&Number.isInteger(x)&&x>=20&&x<=200;
const validTime=(x:unknown):x is string=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(x)&&Number.isFinite(Date.parse(x));
const bounded=(x:unknown,lo:number,hi:number):x is number=>typeof x==='number'&&Number.isFinite(x)&&x>=lo&&x<=hi;
const whole=(x:unknown,lo:number,hi:number):x is number=>bounded(x,lo,hi)&&Number.isInteger(x);
function missionStops(value:unknown):MissionStop[]|null{
 if(!Array.isArray(value)||value.length>20)return null;
 const result:MissionStop[]=[];
 for(const candidate of value){
  const z=object(candidate);
  if(!z||Object.keys(z).length!==7||!uuid(z.id)||typeof z.label!=='string'||z.label.trim().length<1||z.label.trim().length>80||
    !bounded(z.latitude,-85,85)||!bounded(z.longitude,-180,180)||!whole(z.radiusMeters,25,2000)||!whole(z.dwellMinutes,5,480)||typeof z.notifyOverrun!=='boolean'||result.some(q=>q.id===z.id))return null;
  result.push({id:z.id,label:z.label.trim(),latitude:z.latitude,longitude:z.longitude,radiusMeters:z.radiusMeters,dwellMinutes:z.dwellMinutes,notifyOverrun:z.notifyOverrun});
 }
 return result;
}
function parse(b:Row|null):Input|null{
 if(!b)return null;
 if(b.action==='inbox'&&Object.keys(b).length===1)return {action:'inbox'};
 if(b.action==='acknowledge'&&Object.keys(b).length===3&&uuid(b.noticeId)&&(b.noticeKind==='stationary'||b.noticeKind==='signal_lost'||b.noticeKind==='overspeed'||b.noticeKind==='off_route'))
  return {action:'acknowledge',noticeId:b.noticeId,noticeKind:b.noticeKind};
 if((b.action!=='get'&&b.action!=='set'&&b.action!=='speed-get'&&b.action!=='speed-set'&&b.action!=='mission-get'&&b.action!=='mission-set')||(b.kind!=='PERSONAL'&&b.kind!=='COMPANY')||!uuid(b.vehicleId)||!uuid(b.periodId)||!uuid(b.scopeId))return null;
 const scope={kind:b.kind,vehicleId:b.vehicleId,periodId:b.periodId,scopeId:b.scopeId} as const;
 if(b.action==='mission-get'&&Object.keys(b).length===5)return {action:'mission-get',...scope};
 if(b.action==='mission-set'&&Object.keys(b).length===6){const stops=missionStops(b.stops);if(stops)return {action:'mission-set',...scope,stops};}
 if(b.action==='speed-get'&&Object.keys(b).length===5)return {action:'speed-get',...scope};
 if(b.action==='speed-set'&&Object.keys(b).length===7&&speedLimit(b.limitKmh)&&typeof b.enabled==='boolean')return {action:'speed-set',...scope,limitKmh:b.limitKmh,enabled:b.enabled};
 if(b.action==='get'&&Object.keys(b).length===5)return {action:'get',...scope};
 if(b.action==='set'&&Object.keys(b).length===7&&threshold(b.thresholdMinutes)&&typeof b.enabled==='boolean')return {action:'set',...scope,thresholdMinutes:b.thresholdMinutes,enabled:b.enabled};
 return null;
}
export async function handleOwnerStationaryAlerts(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:OwnerStationaryAlerts|undefined,read:(req:IncomingMessage)=>Promise<Row|null>){
 const path='/api/vehicles/owner-stationary-alerts';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,b:unknown)=>{res.writeHead(code);res.end(JSON.stringify(b));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const a=await identity?.verify(req.headers.authorization);
  if(!a||a.kind==='unavailable')return send(503,{status:'unavailable'});
  if(a.kind!=='verified')return send(401,{status:'denied'});
  const input=parse(await read(req));if(!input)return send(400,{status:'invalid'});
  const r=object(await store(a.subject,a.sessionId,input));
  if(r?.status==='denied')return send(403,{status:'denied'});
  if(r?.status==='invalid')return send(400,{status:'invalid'});
  if(r?.status!=='ready')return send(503,{status:'unavailable'});
  if(input.action==='inbox'){
   if(!Array.isArray(r.events))return send(503,{status:'unavailable'});
   const events=r.events.slice(0,20).flatMap<Row>(q=>{
    const e=object(q);
    if(e?.kind==='off_route'&&uuid(e.id)&&validTime(e.observedAt)&&typeof e.label==='string'&&whole(e.distanceMeters,0,40000000)&&whole(e.toleranceMeters,50,3000))return [{id:e.id,kind:e.kind,label:e.label.slice(0,100),observedAt:e.observedAt,distanceMeters:e.distanceMeters,toleranceMeters:e.toleranceMeters,...(e.acknowledgedAt===null||validTime(e.acknowledgedAt)?{acknowledgedAt:e.acknowledgedAt}:{})}];
    if(e?.kind==='overspeed'&&uuid(e.id)&&validTime(e.observedAt)&&typeof e.label==='string'&&speedLimit(e.limitKmh)&&typeof e.peakKmh==='number'&&Number.isInteger(e.peakKmh)&&e.peakKmh>e.limitKmh&&e.peakKmh<=360&&typeof e.observedSeconds==='number'&&Number.isInteger(e.observedSeconds)&&e.observedSeconds>=30&&e.observedSeconds<=28800)return [{id:e.id,kind:e.kind,label:e.label.slice(0,100),observedAt:e.observedAt,limitKmh:e.limitKmh,peakKmh:e.peakKmh,observedSeconds:e.observedSeconds,...(e.acknowledgedAt===null||validTime(e.acknowledgedAt)?{acknowledgedAt:e.acknowledgedAt}:{})}];
    if(!e||(e.kind!=='stationary'&&e.kind!=='signal_lost')||!uuid(e.id)||!validTime(e.observedAt)||typeof e.label!=='string'||typeof e.observedMinutes!=='number'||
     !Number.isInteger(e.observedMinutes)||e.observedMinutes<5||e.observedMinutes>480)return [];
    return [{id:e.id,kind:e.kind,observedAt:e.observedAt,label:e.label.slice(0,100),observedMinutes:e.observedMinutes,...(e.kind==='stationary'&&e.missionOutside===true?{missionOutside:true}:{}),...(e.kind==='stationary'&&typeof e.missionLabel==='string'&&e.missionLabel.length<=80&&whole(e.missionThresholdMinutes,5,480)?{missionLabel:e.missionLabel,missionThresholdMinutes:e.missionThresholdMinutes}:{}),
     ...(e.acknowledgedAt===null||validTime(e.acknowledgedAt)?{acknowledgedAt:e.acknowledgedAt}:{})}];
   });
   return send(200,{status:'ready',events});
  }
  if(input.action==='acknowledge'){
   if(r.noticeId!==input.noticeId||r.noticeKind!==input.noticeKind||!validTime(r.acknowledgedAt))return send(503,{status:'unavailable'});
   return send(200,{status:'ready',noticeId:r.noticeId,noticeKind:r.noticeKind,acknowledgedAt:r.acknowledgedAt});
  }
  if(input.action==='mission-get'||input.action==='mission-set'){
   const stops=missionStops(r.stops);if(!stops)return send(503,{status:'unavailable'});
   const s=object(r.missionStatus);
   const missionStatus=s&&typeof s.label==='string'&&s.label.length<=80&&whole(s.observedMinutes,0,480)&&whole(s.dwellMinutes,5,480)&&validTime(s.observedAt)?{label:s.label,observedMinutes:s.observedMinutes,dwellMinutes:s.dwellMinutes,observedAt:s.observedAt}:null;
   return send(200,{status:'ready',stops,missionStatus});
  }
 if(input.action==='speed-get'||input.action==='speed-set'){
   if(!speedLimit(r.limitKmh)||typeof r.enabled!=='boolean')return send(503,{status:'unavailable'});
   return send(200,{status:'ready',limitKmh:r.limitKmh,enabled:r.enabled});
  }
  if(!threshold(r.thresholdMinutes)||typeof r.enabled!=='boolean')return send(503,{status:'unavailable'});
  return send(200,{status:'ready',thresholdMinutes:r.thresholdMinutes,enabled:r.enabled});
 }catch{return send(503,{status:'unavailable'});}
}
