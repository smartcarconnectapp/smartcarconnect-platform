import {createHash} from 'node:crypto';
import {pulseOK} from './signal-sandbox.js';
import type {ParkedSandbox} from './parked-sandbox.js';
import type {IncomingMessage,ServerResponse} from 'node:http';
import type {GpsLiveDemand} from './gps-live-demand.js';
import type {EdgeDiagnostics} from './gps-edge-diagnostics.js';

type Body=Record<string,unknown>;
type Selection={shareId:string;vehicleId:string;periodId:string;scopeId:string};
type Action='backfill-v1'|'start'|'stop'|'permit'|'ingest'|'audience'|'batch-v1'|'batch-speed-v1'|'start-edge-v1';
type LocationKind='personal'|'company'|'personal-guest';
export type PersonalPhoneLocationStore=((device:string,digest:string,action:Action,selection:Selection,payload:Body)=>Promise<unknown>) & {offlineEnabled?:boolean;batchEnabled?:boolean;speedEnabled?:boolean;routineEnabled?:boolean;edgeAllowed?:(device:string,scope:Selection)=>boolean};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const handset=/^Bearer (sccad1\.([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.[A-Za-z0-9_-]{43})$/;
const keys=['shareId','vehicleId','periodId','scopeId'] as const;
const iso=(v:unknown):v is string=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(v)&&Number.isFinite(Date.parse(v));
const fields={'backfill-v1':['events'],'start-edge-v1':['consent','permission','archiveConsent'],'batch-v1':['events'],'batch-speed-v1':['events'],audience:[],start:['consent','permission'],stop:[],permit:[],ingest:['eventId','occurredAt','latitude','longitude','accuracyMeters']} as const;
const codes={ready:200,denied:403,invalid:400,conflict:409,rate_limited:429} as const;
export function createPersonalPhoneLocationStore(query:(text:string,params:unknown[])=>Promise<{rows:Array<{result?:unknown}>}>,kind:LocationKind='personal',allowWatch=false,positionPilot=false,allowBatch=false,companyGrant=false,edgeAllowed:(device:string,scope:Selection)=>boolean=()=>true,allowSpeed=false,notifySpeed?:(share:string)=>void,notifyStop?:(share:string)=>void,allowRoutine=false,notifyRoutine?:(share:string)=>void,allowOffline=false):PersonalPhoneLocationStore {
 const store:PersonalPhoneLocationStore=async(device,digest,action,s,payload)=>{
  if(action==='backfill-v1'){
   if(!allowOffline||!allowBatch||positionPilot||!edgeAllowed(device,s)||!validBatch(payload.events,false))return {status:'denied'};
   return (await query('SELECT scc.gps_offline_batch_v1($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
    [kind==='company'&&companyGrant?'company-grant':kind,device,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload)])).rows[0]?.result;
  }
  if(action==='permit'&&allowSpeed&&allowBatch&&!positionPilot&&edgeAllowed(device,s)){
   return (await query('SELECT scc.gps_speed_permit_v1($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid) AS result',[kind==='company'&&companyGrant?'company-grant':kind,device,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId])).rows[0]?.result;
  }
  if(action==='start-edge-v1'&&payload.routineNoticePolicy!==undefined){
   if(!allowRoutine||!allowBatch||positionPilot||!edgeAllowed(device,s)||payload.routineNoticePolicy!=='ROUTINE_ROUTE_V1')return {status:'denied'};
   return (await query('SELECT scc.gps_routine_start_v1($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
    [kind==='company'&&companyGrant?'company-grant':kind,device,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload)])).rows[0]?.result;
  }
  if(action==='batch-v1'||action==='batch-speed-v1'||action==='start-edge-v1'){
   if(!allowBatch||positionPilot||!edgeAllowed(device,s)||(action==='batch-speed-v1'&&!allowSpeed))return {status:'denied'};
   const missionBatch=action!=='start-edge-v1'&&!!notifyStop;
   const routineBatch=action!=='start-edge-v1'&&allowRoutine&&!!notifyRoutine;
   const result=(await query(routineBatch?"SELECT scc.gps_routine_batch_v1($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb,$9::boolean,$10::boolean) AS result":missionBatch?'SELECT scc.gps_mission_batch_v1($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb,$9::boolean) AS result':(action==='start-edge-v1'?'SELECT scc.gps_edge_start_v1(':allowSpeed?'SELECT scc.gps_speed_batch_v1(':'SELECT scc.gps_edge_batch_v1(')+'$1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
    [kind==='company'&&companyGrant?'company-grant':kind,device,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload),...(routineBatch?[allowSpeed,missionBatch]:missionBatch?[allowSpeed]:[])])).rows[0]?.result;
   if(allowSpeed&&result&&typeof result==='object'&&(result as Body).speedPushPending===true)try{notifySpeed?.(s.shareId);}catch{/* GPS result is independent. */}
   if(routineBatch&&result&&typeof result==="object"&&(result as Body).routinePushPending===true)try{notifyRoutine?.(s.shareId);}catch{/* GPS result independent. */}
   if(missionBatch&&result&&typeof result==='object'&&(result as Body).stopPushPending===true)try{notifyStop?.(s.shareId);}catch{/* GPS result is independent. */}
   return result;
  }
  if(positionPilot&&(kind!=='personal'||allowWatch||payload.watchPolicy!==undefined))return {status:'denied'};
  if((positionPilot&&action==='start')||payload.watchPolicy!==undefined){
   if(action!=='start'||(positionPilot
     ? payload.consent!==true||payload.permission!==true
     : !allowWatch||payload.watchPolicy!=='OWNER_WATCH_V1'))return {status:'denied'};
   if(positionPilot)payload={...payload,watchPolicy:'OWNER_POSITION_ONLY_V1'};
   return (await query('SELECT scc.route_watch_start($1::text,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
    [kind,device,digest,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload)])).rows[0]?.result;
  }
  const result=(await query(kind==='personal-guest'?'SELECT scc.b09_personal_guest_phone_location($1::uuid,$2::text,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result':kind==='company'?'SELECT scc.b09_company_phone_location_for_vehicle($1::uuid,$2::text,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result':'SELECT scc.b09_personal_phone_location($1::uuid,$2::text,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::jsonb) AS result',
  [device,digest,action,s.shareId,s.vehicleId,s.periodId,s.scopeId,JSON.stringify(payload)])).rows[0]?.result;
  if(!positionPilot&&action==='ingest'&&result&&typeof result==='object'&&(result as Body).status==='ready'&&(result as Body).replayed===false)try{notifyStop?.(s.shareId);}catch{/* GPS result is independent. */}
  return result;
 };
 store.batchEnabled=allowBatch&&!positionPilot;store.offlineEnabled=allowOffline&&store.batchEnabled;store.speedEnabled=allowSpeed&&store.batchEnabled;
 store.routineEnabled=allowRoutine&&store.batchEnabled;store.edgeAllowed=edgeAllowed;
 return store;
}
function validBatch(events:unknown,speed=false): events is Body[] {
 if(!Array.isArray(events)||events.length<1||events.length>16)return false;
 const ids=new Set<string>();
 let previous=-Infinity;
 for(const e of events){
  if(!e||typeof e!=='object'||Array.isArray(e)||(Object.keys(e).length!==5&&!(speed&&Object.keys(e).length===7&&typeof e.speedMps==='number'&&Number.isFinite(e.speedMps)&&e.speedMps>=0&&e.speedMps<=100&&typeof e.speedAccuracyMps==='number'&&Number.isFinite(e.speedAccuracyMps)&&e.speedAccuracyMps>0&&e.speedAccuracyMps<=2))||
    !['eventId','occurredAt','latitude','longitude','accuracyMeters'].every(k=>Object.hasOwn(e,k))||
    typeof e.eventId!=='string'||!uuid.test(e.eventId)||ids.has(e.eventId)||!iso(e.occurredAt)||
    typeof e.latitude!=='number'||!Number.isFinite(e.latitude)||Math.abs(e.latitude)>90||
    typeof e.longitude!=='number'||!Number.isFinite(e.longitude)||Math.abs(e.longitude)>180||
    typeof e.accuracyMeters!=='number'||!Number.isFinite(e.accuracyMeters)||e.accuracyMeters<0||e.accuracyMeters>10000)return false;
  const at=Date.parse(e.occurredAt);
  if(at-previous<12_000)return false;
  previous=at;ids.add(e.eventId);
 }
 return true;
}
export async function handlePersonalPhoneLocation(req:IncomingMessage,res:ServerResponse,store:PersonalPhoneLocationStore|undefined,readBody:(req:IncomingMessage)=>Promise<Body|null>,kind:LocationKind='personal',liveDemand?:GpsLiveDemand,diagnostics?:EdgeDiagnostics,parking?:ParkedSandbox,contact?:import('./contact33.js').Contact33){
 const path=kind==='personal-guest'?'/api/vehicles/personal-guest-phone-location':kind==='company'?'/api/vehicles/company-phone-location':'/api/vehicles/personal-phone-location';
 if(req.url?.split('?')[0]!==path)return false;
 res.setHeader('Content-Type','application/json; charset=utf-8');
 res.setHeader('Cache-Control','private, no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const send=(code:number,body:unknown)=>{res.writeHead(code);res.end(JSON.stringify(body));return true;};
 if(!store||req.url!==path)return send(404,{status:'unavailable'});
 if(req.method!=='POST')return send(405,{status:'invalid'});
 const match=handset.exec(req.headers.authorization??'');
 if(!match)return send(401,{status:'denied'});
 try {
  const p=await readBody(req), action=p?.action;
  if(!p||(action!=='start'&&action!=='stop'&&action!=='permit'&&action!=='ingest'&&action!=='backfill-v1'&&action!=='batch-v1'&&action!=='batch-speed-v1'&&action!=='start-edge-v1'&&(action!=='audience'||kind!=='personal-guest'))||
    keys.some(k=>typeof p[k]!=='string'||!uuid.test(p[k] as string)))return send(400,{status:'invalid'});
  const isStart=action==='start'||action==='start-edge-v1';
  const actionFields:string[]=isStart&&kind==='personal-guest'?[...fields[action],'audienceOwnerId']:[...fields[action]];
  if(Object.hasOwn(p,'routineNoticePolicy')){
   if(action!=='start-edge-v1'||p.routineNoticePolicy!=='ROUTINE_ROUTE_V1')return send(400,{status:'invalid'});
   if(store.routineEnabled!==true)return send(404,{status:'unavailable'});
   actionFields.push('routineNoticePolicy');
  }
  if(Object.hasOwn(p,'watchPolicy')){
   if(action!=='start'||p.watchPolicy!=='OWNER_WATCH_V1')return send(400,{status:'invalid'});
   actionFields.push('watchPolicy');
  }
  const withContact=Object.hasOwn(p,'contact32');
  if(withContact&&(action!=='permit'||(!parking?.signal&&!contact)||!pulseOK(p.contact32)))return send(400,{status:'invalid'});
  const all:string[]=['action',...keys,...actionFields,...(withContact?['contact32']:[])];
  if(Object.keys(p).length!==all.length||!all.every(k=>Object.hasOwn(p,k)))return send(400,{status:'invalid'});
  if(isStart&&(p.consent!==true||p.permission!==true||(kind==='personal-guest'&&(typeof p.audienceOwnerId!=='string'||!uuid.test(p.audienceOwnerId)))))return send(403,{status:'denied'});
  const s=Object.fromEntries(keys.map(k=>[k,p[k]])) as Selection;
  const edgeAvailable=store.batchEnabled===true&&(store.edgeAllowed?.(match[2],s)??true);
  if(withContact&&contact&&!contact.allows(match[2],s))return send(400,{status:'invalid'});
  if(withContact&&!edgeAvailable)return send(403,{status:'denied'});
  if((action==='batch-v1'||action==='batch-speed-v1'||action==='start-edge-v1')&&(!edgeAvailable||(action==='batch-speed-v1'&&store.speedEnabled!==true)))return send(404,{status:'unavailable'});
  if(action==='start-edge-v1'&&p.archiveConsent!==true)return send(403,{status:'denied'});
  if(action==='backfill-v1'&&(!edgeAvailable||!store.offlineEnabled))return send(404,{status:'unavailable'});
  if(action==='backfill-v1'||action==='batch-v1'||action==='batch-speed-v1'){
   if(!validBatch(p.events,action==='batch-speed-v1'))return send(400,{status:'invalid'});
  }
  const payload=Object.fromEntries(actionFields.map(k=>[k,p[k]]));
  const digest=createHash('sha256').update(match[1],'utf8').digest('hex');
  let data:Body|null=null;
  try{data=await store(match[2],digest,action,s,payload) as Body|null;}
  catch{if(edgeAvailable&&(action==='permit'||action==='batch-v1'))diagnostics?.log(match[2],action,'unavailable',undefined,0,false);throw Error('Store unavailable');}
  const diag=Boolean(edgeAvailable&&diagnostics?.allowed(match[2]));
  if(diag&&action==='batch-v1')diagnostics?.log(match[2],action,typeof data?.status==='string'?data.status:'unavailable',undefined,Array.isArray(p.events)?p.events.length:0,false);
  if(diag&&action==='permit'&&data?.status!=='ready')diagnostics?.log(match[2],action,typeof data?.status==='string'?data.status:'unavailable',undefined,0,false);
  if(!data||typeof data.status!=='string'||!Object.hasOwn(codes,data.status))return send(503,{status:'unavailable'});
  if(data.status!=='ready')return send(codes[data.status as keyof typeof codes],{status:data.status});
  if(action==='audience'&&kind==='personal-guest'&&typeof data.audienceOwnerId==='string'&&uuid.test(data.audienceOwnerId)&&typeof data.ownerLabel==='string'&&data.ownerLabel===data.ownerLabel.trim()&&data.ownerLabel.length>0&&data.ownerLabel.length<=120&&!/[\x00-\x1f\x7f\u202a-\u202e]/.test(data.ownerLabel))return send(200,{status:'ready',audienceOwnerId:data.audienceOwnerId,ownerLabel:data.ownerLabel});
  if(action==='stop'){parking?.stop(s,match[2]);contact?.stop(s,match[2]);return send(200,{status:'ready',sharingState:'stopped'});}
  if((action==='backfill-v1'||action==='batch-v1'||action==='batch-speed-v1')&&validBatch(p.events,action==='batch-speed-v1')&&Array.isArray(data.eventIds)&&data.eventIds.length===p.events.length&&
    data.eventIds.every((id,i)=>id===(p.events as Body[])[i].eventId)&&Number.isInteger(data.accepted)&&Number.isInteger(data.replayed)&&
    Number(data.accepted)>=0&&Number(data.replayed)>=0&&Number(data.accepted)+Number(data.replayed)===p.events.length){
   if(contact&&action!=='backfill-v1'&&Number(data.accepted)>0)contact.fixes(s,match[2],p.events);
   if(parking&&action!=='backfill-v1'&&Number(data.accepted)>0){
    parking.batch(s,match[2],p.events[p.events.length-1]);
    parking.signal?.fixes(s,match[2],p.events);
   }
   return send(200,{status:'ready',eventIds:data.eventIds,accepted:data.accepted,replayed:data.replayed});
  }
  if(action==='ingest'&&typeof data.replayed==='boolean')return send(200,{status:'ready',replayed:data.replayed});
  if((isStart||action==='permit')&&iso(data.endsAt)&&iso(data.serverNow)&&Date.parse(data.endsAt)>Date.parse(data.serverNow)){
   const contactResult=contact&&action==='permit'&&edgeAvailable?
    await contact.permit(s,match[2],digest,data.endsAt,req.headers['x-scc-park'],p.contact32):{};
   const interval=action==='permit'&&edgeAvailable&&req.headers['x-scc-edge-live-capable']==='1'?
      liveDemand?.interval(kind==='company'?'COMPANY':'PERSONAL',s,data.endsAt):undefined;
   if(diag&&action==='permit')diagnostics?.log(match[2],action,'ready',req.headers['x-scc-edge-diagnostic'],0,Boolean(interval));
   return send(200,{status:'ready',sharingState:'sharing',endsAt:data.endsAt,serverNow:data.serverNow,...(action==='permit'&&edgeAvailable?{...contactResult,...parking?.permit(s,match[2],data.endsAt,req.headers['x-scc-park']),...parking?.signal?.update(s,match[2],data.endsAt,p.contact32),edgeBatchVersion:1,...(store.offlineEnabled?{edgeOfflineVersion:1}:{})}:{}),...(interval?{edgeLiveIntervalSeconds:interval}:{}),...(action==='permit'&&edgeAvailable&&store.speedEnabled&&data.edgeSpeedVersion===1?{edgeSpeedVersion:1}:{}),...(diag&&action==='permit'?{edgeDiagnosticVersion:1}:{})});
  }
  return send(503,{status:'unavailable'});
 }catch{return send(503,{status:'unavailable'});}
}
