import type {IncomingMessage,ServerResponse} from 'node:http';
import type {Identity} from './identity.js';
import {MAX_ROUTE_SHAPE_POINTS,parsePlanAnchors,parseTripAnchors,type RouteSuggester} from './route-suggestion.js';
const uuid=/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const record=(x:unknown):Record<string,unknown>|null=>x&&typeof x==='object'&&!Array.isArray(x)?x as Record<string,unknown>:null;
const date=(v:unknown):v is string=>typeof v==='string'&&v.length<40&&Number.isFinite(Date.parse(v));
const validNum=(v:unknown,min:number,max:number):v is number=>typeof v==='number'&&Number.isFinite(v)&&v>=min&&v<=max;
const visibleRoute=(p:unknown)=>Array.isArray(p)&&p.length<=MAX_ROUTE_SHAPE_POINTS?p.filter(v=>Array.isArray(v)&&v.length===2&&validNum(v[0],-80,80)&&validNum(v[1],-180,180)).map(v=>[v[0],v[1]]):[];
const eventList=(v:unknown,time:'openedAt'|'startedAt',end:'closedAt'|'endedAt')=>(Array.isArray(v)?v:[]).slice(0,20).flatMap(raw=>{
 const x=record(raw);
 return x&&typeof x.id==='string'&&uuid.test(x.id)&&date(x[time])&&(x[end]===null||date(x[end]))?[{id:x.id,[time]:x[time],[end]:x[end]}]:[];
});
const trace=(v:unknown)=>(Array.isArray(v)?v:[]).slice(0,100).flatMap(raw=>{
 const q=record(raw);
 return q&&date(q.at)&&validNum(q.lat,-90,90)&&validNum(q.lng,-180,180)&&validNum(q.accuracy,0,10000)?[{at:q.at,lat:q.lat,lng:q.lng,accuracy:q.accuracy}]:[];
});
type Scope={vehicleId:string;periodId:string;scopeId:string;kind:'PERSONAL'|'COMPANY'};
type Query=(sql:string,params:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
export type OwnerRouteWatch=(sub:string,sid:string,scope:Scope,details:Record<string,unknown>)=>Promise<unknown>;
export function createOwnerRouteWatch(query:Query):OwnerRouteWatch{
 return async(sub,sid,s,p)=>(await query('SELECT scc.owner_route_watch($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::jsonb) AS result',
  [sub,sid,s.vehicleId,s.periodId,s.scopeId,s.kind,JSON.stringify(p)])).rows[0]?.result;
}
export async function handleOwnerRouteWatch(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,store:OwnerRouteWatch|undefined,read:(req:IncomingMessage)=>Promise<Record<string,unknown>|null>,suggest?:RouteSuggester){
 const path='/api/vehicles/owner-route-watch';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,data:unknown)=>{res.writeHead(code);res.end(JSON.stringify(data));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 try{
  const owner=await identity?.verify(req.headers.authorization);
  if(!owner||owner.kind==='unavailable')return send(503,{status:'unavailable'});
  if(owner.kind!=='verified')return send(401,{status:'denied'});
  const b=await read(req),s=record(b?.scope),d=record(b?.details);
  if(!s||!d||!b||Object.keys(b).length!==2||Object.keys(s).length!==4||
    !['vehicleId','periodId','scopeId'].every(k=>typeof s[k]==='string'&&uuid.test(s[k] as string))||
    (s.kind!=='PERSONAL'&&s.kind!=='COMPANY'))return send(400,{status:'invalid'});
  const query=(details:Record<string,unknown>)=>store(owner.subject,owner.sessionId,s as Scope,details);
  if(d.action==='suggest'){
   if(!suggest)return send(404,{status:'unavailable'});
   const tripId=d.tripId;
   const trip=typeof tripId==='string'&&uuid.test(tripId);
   if(Object.keys(d).length!==2||(!trip&&tripId!==undefined))return send(400,{status:'invalid'});
   let anchors=trip?null:parsePlanAnchors(d.anchors);
   if(!trip&&!anchors)return send(400,{status:'invalid'});
   const source=record(await query(trip?{action:'history',tripId}:{action:'read'}));
   if(source?.status==='denied')return send(403,{status:'denied'});
   const sourceScope=record(source?.scope);
   if(source?.status!=='ready'||!sourceScope||Object.keys(s).some(k=>sourceScope[k]!==s[k])||!validNum(source.revision,0,999999999))return send(503,{status:'unavailable'});
   if(trip){
    const selected=(Array.isArray(source.trips)?source.trips:[]).map(record).find(v=>v?.id===tripId);
    if(!date(selected?.startedAt)||!date(selected?.endedAt))return send(422,{status:'trip_incomplete'});
    anchors=parseTripAnchors(source.history,{startedAt:selected.startedAt,endedAt:selected.endedAt});
    if(!anchors)return send(422,{status:'trip_incomplete'});
   }
   const outline=await suggest(anchors!);
   if(!outline)return send(422,{status:'no_road'});
   // Keep draft access bound to the same current owner and selected completed share throughout.
   const fresh=record(await query(trip?{action:'history',tripId}:{action:'read'}));
   const freshScope=record(fresh?.scope);
   if(fresh?.status==='denied')return send(403,{status:'denied'});
   if(fresh?.status!=='ready'||!freshScope||Object.keys(s).some(k=>freshScope[k]!==s[k]))return send(503,{status:'unavailable'});
   if(fresh.revision!==source.revision)return send(409,{status:'conflict'});
   const road=visibleRoute(outline);
   if(road.length<2||road.length!==outline.length)return send(422,{status:'no_road'});
   return send(200,{status:'ready',scope:s,route:road,revision:source.revision});
  }
  if(d.action==='incident'&&(Object.keys(d).length!==2||typeof d.incidentId!=='string'||!uuid.test(d.incidentId)))return send(400,{status:'invalid'});
  if(d.action==='configure'&&Array.isArray(d.route)&&d.route.length>MAX_ROUTE_SHAPE_POINTS)return send(400,{status:'invalid'});
  const r=record(await query(d));
  if(r?.status==='denied')return send(403,{status:'denied'});
  if(r?.status==='conflict')return send(409,{status:'conflict'});
  if(r?.status==='invalid')return send(400,{status:'invalid'});
  const rs=record(r?.scope);
  if(r?.status!=='ready'||!rs||Object.keys(s).some(k=>rs[k]!==s[k]))return send(503,{status:'unavailable'});
  if(d.action==='incident'){
   const points=Array.isArray(r.history)&&r.history.length===1?trace(r.history):[];
   return send(200,{status:'ready',scope:s,point:points.length===1?points[0]:null,route:points.length===1?visibleRoute(r.traceRoute):[]});
  }
  // Only an explicit history read can return sampled coordinates; reject future projection drift.
  if(!validNum(r.revision,0,999999999)||!validNum(r.toleranceMeters,25,3000)||(r.mode!=='routine'&&r.mode!=='free')||
    typeof r.currentState!=='string'||!['not_sharing','waiting','stale','free','verify','within','insufficient','incident','consent_required'].includes(r.currentState))
   return send(503,{status:'unavailable'});
  return send(200,{status:'ready',scope:s,revision:r.revision,mode:r.mode,route:visibleRoute(r.route),toleranceMeters:r.toleranceMeters,
   currentState:r.currentState,lastFixAt:date(r.lastFixAt)?r.lastFixAt:null,activeRoute:visibleRoute(r.activeRoute),
   events:eventList(r.events,'openedAt','closedAt'),trips:eventList(r.trips,'startedAt','endedAt'),
   traceRoute:d.action==='history'?visibleRoute(r.traceRoute):[],history:d.action==='history'?trace(r.history):[]});
 }catch{return send(503,{status:'unavailable'});}
}
