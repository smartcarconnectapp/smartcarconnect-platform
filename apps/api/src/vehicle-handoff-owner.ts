import type {IncomingMessage,ServerResponse} from 'node:http';
import {stripHandoffPhoto} from './vehicle-handoff-photo.js';
import type {Identity} from './identity.js';

export const handoffCapabilities=['CAPTURE_SUBMIT','CAPTURE_REVIEW','ODOMETER_APPEND','ENERGY_APPEND','EXPENSE_READ',
 'EXPENSE_APPEND','CAPTURE_HISTORY_READ','ACCOUNTING_CONFIRM','SERVICE_APPEND','DOCUMENT_APPEND'] as const;
const allowed:ReadonlySet<unknown>=new Set(handoffCapabilities);
type Body=Record<string,unknown>;
type Query=(sql:string,args:unknown[])=>Promise<{rows:{result?:unknown}[]}>;
const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v);
const own=(b:Body,k:string)=>Object.hasOwn(b,k);
const validCaps=(v:unknown):v is string[]=>Array.isArray(v)&&v.length<=allowed.size&&v.every(x=>allowed.has(x))&&new Set(v).size===v.length
 &&(!v.includes('ACCOUNTING_CONFIRM')||v.includes('CAPTURE_REVIEW'));
const handoffEvents=new Set(['ODOMETER','FUEL','CHARGING','EXPENSE','OIL_CHANGE','TIMING_BELT','TIRES','BRAKES','SERVICE','TAX','INSURANCE']);
const isObject=(v:unknown):v is Body=>!!v&&typeof v==='object'&&!Array.isArray(v);
function queueResponse(r:Body){
 if(!Array.isArray(r.vehicles)||r.vehicles.length>51)return null;
 const vehicles=[];
 for(const x of r.vehicles.slice(0,50)){
  if(!isObject(x)||!uuid(x.vehicleId)||!uuid(x.periodId)||typeof x.label!=='string'||typeof x.canReview!=='boolean'||
   typeof x.canSubmit!=='boolean'||!Array.isArray(x.jobs)||x.jobs.length>11)return null;
  const directTypes=x.directTypes??[];
  if(!Array.isArray(directTypes)||directTypes.length>handoffEvents.size||!directTypes.every(v=>typeof v==='string'&&handoffEvents.has(v))||
    new Set(directTypes).size!==directTypes.length||(!x.canReview&&!x.canSubmit&&!directTypes.length))return null;
  const jobs=[];
  for(const j of x.jobs){
   if(!isObject(j)||!uuid(j.jobId)||typeof j.eventType!=='string'||!handoffEvents.has(j.eventType)||
    (j.state!=='PENDING'&&j.state!=='CONFIRMED_PENDING_DELETE')||typeof j.createdAt!=='string'||!Number.isFinite(Date.parse(j.createdAt))||
    (j.odometerPhotos!==0&&j.odometerPhotos!==1)||typeof j.billPhotos!=='number'||!Number.isInteger(j.billPhotos)||j.billPhotos<0||j.billPhotos>8)return null;
   jobs.push({jobId:j.jobId,eventType:j.eventType,state:j.state,createdAt:j.createdAt,
    odometerPhotos:j.state==='PENDING'?j.odometerPhotos:0,billPhotos:j.state==='PENDING'?j.billPhotos:0});
  }
  vehicles.push({vehicleId:x.vehicleId,periodId:x.periodId,label:x.label.slice(0,120),canReview:x.canReview,canSubmit:x.canSubmit,...(directTypes.length?{directTypes}:{}),jobs});
 }
 return {status:'ready',vehicles,next:r.vehicles.length===51?vehicles[49].vehicleId:null};
}
export function parseHandoffOwner(b:Body|null):Body|null{
 if(b&&own(b,'companyEvidence')){
  if(b.companyEvidence!==true||!['work-queue','policy-read','policy-set','member-read','member-set','photo-upload','photo-list','photo-view','photo-confirm'].includes(String(b.action)))return null;
  const {companyEvidence,...body}=b;const parsed=parseHandoffOwner(body);
  return parsed?{...parsed,companyEvidence}:null;
 }
 if(b&&own(b,'action')&&typeof b.action==='string'&&['photo-upload','photo-list','photo-view','photo-confirm'].includes(b.action)){
  const len=Object.keys(b).length;
  if(!['vehicleId','periodId','jobId'].every(k=>own(b,k)&&uuid(b[k])))return null;
  if(b.action==='photo-confirm')return len===5&&own(b,'entry')&&isObject(b.entry)?b:null;
  if(b.action==='photo-list')return len===4?b:null;
  if(!own(b,'photoId')||!uuid(b.photoId))return null;
  if(b.action==='photo-view')return len===5?b:null;
  if(len!==8||!['eventType','kind','image'].every(k=>own(b,k))||typeof b.eventType!=='string'||!handoffEvents.has(b.eventType)||
    (b.kind!=='ODOMETER'&&b.kind!=='BILL'))return null;
  const bytes=stripHandoffPhoto(b.image);
  return bytes?{...b,image:bytes}:null;
 }
 if(b&&own(b,'action')&&b.action==='work-queue'){
  const len=Object.keys(b).length;
  return len===1||(len===2&&own(b,'after')&&uuid(b.after))?b:null;
 }
 if(b&&own(b,'action')&&typeof b.action==='string'&&b.action.startsWith('account-')){
  const len=Object.keys(b).length;
  const a=b.action;
  if(a==='account-preview'||a==='account-request')return len===2&&own(b,'token')&&uuid(b.token)?b:null;
  if(!own(b,'vehicleId')||!uuid(b.vehicleId)||!own(b,'periodId')||!uuid(b.periodId))return null;
  if(['account-issue','account-close','account-list'].includes(a))return len===3?b:null;
  if(!own(b,'requestId')||!uuid(b.requestId))return null;
  if(a==='account-approve'||a==='account-revoke')return len===4?b:null;
  if(a==='account-access-set')return len===5&&own(b,'capabilities')&&validCaps(b.capabilities)&&
   b.capabilities.includes('ACCOUNTING_CONFIRM')&&!b.capabilities.includes('CAPTURE_SUBMIT')?b:null;
  return null;
 }
 if(!b||!uuid(b.vehicleId)||!uuid(b.periodId)||!['action','vehicleId','periodId'].every(k=>own(b,k)))return null;
 const len=Object.keys(b).length;
 switch(b.action){
 case 'policy-read': return len===3?b:null;
 case 'policy-set': return len===4&&own(b,'mode')&&(b.mode==='SELF'||b.mode==='ACCOUNTING')?b:null;
 case 'member-read': return len===4&&own(b,'requestId')&&uuid(b.requestId)?b:null;
 case 'member-set': return len===5&&own(b,'requestId')&&uuid(b.requestId)&&own(b,'capabilities')&&validCaps(b.capabilities)?b:null;
 default:return null;
 }
}
export type HandoffPilot={vehicleId:string;periodId:string;subjects:ReadonlySet<string>;until:number};
export function parseHandoffPilot(env:NodeJS.ProcessEnv):HandoffPilot|null|undefined{
 const vehicleId=env.SCC_VEHICLE_EVIDENCE_PILOT_VEHICLE;
 const periodId=env.SCC_VEHICLE_EVIDENCE_PILOT_PERIOD;
 const roster=env.SCC_VEHICLE_EVIDENCE_PILOT_SUBJECTS;
 const end=env.SCC_VEHICLE_EVIDENCE_PILOT_UNTIL;
 const mode=env.SCC_VEHICLE_EVIDENCE_PILOT_ONLY;
 if([mode,vehicleId,periodId,roster,end].every(v=>v===undefined))return undefined;
 if(mode!=='true')return null;
 if(!vehicleId||!periodId||!uuid(vehicleId)||!uuid(periodId)||!roster||!end||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(end))return null;
 const list=roster.split(',').map(x=>x.trim().toLowerCase()),until=Date.parse(end);
 const subjects=new Set(list);
 if(!Number.isFinite(until)||new Date(until).toISOString()!==end.replace('Z','.000Z')||
   until>Date.now()+4*60*60*1000||list.length<2||list.length>6||subjects.size!==list.length||list.some(x=>!uuid(x)))return null;
 return {vehicleId:vehicleId.toLowerCase(),periodId:periodId.toLowerCase(),subjects,until};
}
export function createHandoffOwnerStore(q:Query,photosEnabled=false,pilot?:HandoffPilot|null,companyEvidenceEnabled=false){
 return async(subject:string,session:string,b:Body)=>{
  const tokenAction=b.action==='account-preview'||b.action==='account-request';
  const company=b.companyEvidence===true;
  if(pilot===null||(company&&(!companyEvidenceEnabled||pilot!==undefined)))return {status:'disabled'};
  if(pilot){
   if(Date.now()>=pilot.until||!pilot.subjects.has(subject.toLowerCase()))return {status:'denied'};
   if(!tokenAction&&b.action!=='work-queue'&&
     (typeof b.vehicleId!=='string'||b.vehicleId.toLowerCase()!==pilot.vehicleId||
      typeof b.periodId!=='string'||b.periodId.toLowerCase()!==pilot.periodId))return {status:'denied'};
   if(b.action==='work-queue'&&b.after!==undefined)return {status:'denied'};
  }
  if(typeof b.action==='string'&&b.action.startsWith('photo-')){
   if(!photosEnabled)return {status:'disabled'};
   if(b.action==='photo-confirm'){
    const {rows}=await q(company?'SELECT scc.company_handoff_confirm($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::jsonb) AS result':'SELECT scc.vehicle_handoff_confirm($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::jsonb) AS result',
     [subject,session,b.vehicleId,b.periodId,b.jobId,JSON.stringify(b.entry)]);
    return rows[0]?.result as Body|undefined;
   }

   const {rows}=await q(company?'SELECT scc.company_handoff_photo_action($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::uuid,$9::text,$10::bytea) AS result':'SELECT scc.vehicle_handoff_photo_action($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::uuid,$9::text,$10::bytea) AS result',
    [subject,session,b.vehicleId,b.periodId,b.jobId,b.action.slice(6),b.eventType??null,b.photoId??null,b.kind??null,b.image??null]);
   return rows[0]?.result as Body|undefined;
  }
  if(b.action==='work-queue'){
   const {rows}=await q(company?'SELECT scc.company_handoff_queue($1::uuid,$2::uuid,$3::uuid) AS result':'SELECT scc.vehicle_handoff_queue($1::uuid,$2::uuid,$3::uuid) AS result',[subject,session,b.after??null]);
   const result=rows[0]?.result as Body|undefined;
   if(pilot&&result?.status==='ready'){
    if(!Array.isArray(result.vehicles))return undefined;
    return {...result,vehicles:result.vehicles.filter(v=>isObject(v)&&v.vehicleId===pilot.vehicleId&&v.periodId===pilot.periodId).slice(0,1)};
   }
   return result;
  }
  if(typeof b.action==='string'&&b.action.startsWith('account-')){
   const {rows}=await q('SELECT scc.vehicle_accountant_invite($1::uuid,$2::uuid,$3::text,$4::uuid,$5::uuid,$6::uuid,$7::text[]) AS result',
    [subject,session,b.action.slice(8),tokenAction&&pilot?pilot.vehicleId:b.vehicleId??null,
     tokenAction&&pilot?pilot.periodId:b.periodId??null,b.requestId??b.token??null,b.capabilities??null]);
   return rows[0]?.result as Body|undefined;
  }
  const {rows}=await q(company?'SELECT scc.company_handoff_owner_action($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::uuid,$7::text[],$8::text) AS result':'SELECT scc.vehicle_handoff_owner_action($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::uuid,$7::text[],$8::text) AS result',
   [subject,session,b.vehicleId,b.periodId,b.action,b.requestId??null,b.capabilities??null,b.mode??null]);
  return rows[0]?.result as Body|undefined;
 };
}
export type HandoffOwnerStore=ReturnType<typeof createHandoffOwnerStore>;
export async function handleHandoffOwner(req:IncomingMessage,res:ServerResponse,identity:Identity|undefined,
 store:HandoffOwnerStore|undefined,read:(req:IncomingMessage)=>Promise<Body|null>){
 const path=req.url?.split('?')[0];
 const photoRoute=path==='/api/vehicles/evidence-photos';
 if(!photoRoute&&path!=='/api/vehicles/evidence-permissions')return false;
 const reply=(status:number,b:Body)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(b));return true;};
 if(!store||req.url!==path)return reply(404,{status:'unavailable'});
 if(req.method!=='POST')return reply(405,{status:'invalid'});
 try{
  const identityResult=await identity?.verify(req.headers.authorization);
  if(!identityResult||identityResult.kind==='unavailable')return reply(503,{status:'unavailable'});
  if(identityResult.kind!=='verified')return reply(401,{status:'denied'});
  const b=parseHandoffOwner(await read(req));
  if(!b||photoRoute!==(typeof b.action==='string'&&b.action.startsWith('photo-')))return reply(400,{status:'invalid'});
  const r=await store(identityResult.subject,identityResult.sessionId,b);
  if(r?.status==='disabled')return reply(404,{status:'unavailable'});
  if(r?.status==='limit')return reply(409,{status:'limit'});
  if(r?.status==='denied')return reply(403,{status:'denied'});
  if(r?.status==='unsupported')return reply(422,{status:'unsupported'});
  if(r?.status==='document_conflict')return reply(409,{status:'document_conflict'});
  if(r?.status==='odometer_conflict')return reply(409,{status:'odometer_conflict'});
  if(r?.status==='invalid')return reply(400,{status:'invalid'});
  if(r?.status==='conflict')return reply(409,{status:'conflict'});
  if(r?.status==='ready'){
   if(b.action==='photo-confirm'&&uuid(r.recordId)&&typeof r.replayed==='boolean')return reply(200,{status:'ready',recordId:r.recordId,replayed:r.replayed});
   if(b.action==='photo-upload')return reply(200,{status:'ready'});
   if(b.action==='photo-list'&&Array.isArray(r.photos)&&r.photos.length<=9&&r.photos.every(x=>isObject(x)&&uuid(x.photoId)&&(x.kind==='BILL'||x.kind==='ODOMETER')))
    return reply(200,{status:'ready',photos:r.photos.map(x=>({photoId:x.photoId,kind:x.kind})),canConfirm:r.canConfirm===true,canOdometer:r.canOdometer===true});
   if(b.action==='photo-view'){const bytes=stripHandoffPhoto(r.image);if(bytes)return reply(200,{status:'ready',image:bytes.toString('base64')});}
   if(b.action==='work-queue'){
    const queue=queueResponse(r);
    return queue?reply(200,queue):reply(503,{status:'unavailable'});
   }
   if(b.action==='account-issue'&&uuid(r.token))return reply(200,{status:'ready',token:r.token});
   if((b.action==='account-preview'||b.action==='account-request')&&['new','pending','approved'].includes(String(r.state)))
    return reply(200,{status:'ready',state:r.state});
   if(b.action==='account-list'&&Array.isArray(r.requests)&&typeof r.open==='boolean'){
    const requests=r.requests.slice(0,50).flatMap((x:Body|null)=>x&&uuid(x.requestId)&&typeof x.name==='string'&&
      typeof x.suffix==='string'&&/^[a-f0-9]{8}$/i.test(x.suffix)&&['pending','approved'].includes(String(x.state))&&validCaps(x.capabilities)?
     [{requestId:x.requestId,name:x.name.slice(0,120),suffix:x.suffix,state:x.state,capabilities:x.capabilities}]:[]);
    return reply(200,{status:'ready',open:r.open,requests});
   }
   if(['account-close','account-approve','account-revoke','account-access-set'].includes(String(b.action)))return reply(200,{status:'ready'});
   if(b.action==='member-read'&&validCaps(r.capabilities))return reply(200,{status:'ready',capabilities:r.capabilities});
   if(b.action==='policy-read'&&(r.mode===null||r.mode==='SELF'||r.mode==='ACCOUNTING')&&typeof r.accountantAssigned==='boolean')
    return reply(200,{status:'ready',mode:r.mode,accountantAssigned:r.accountantAssigned});
   if(b.action==='member-set'||b.action==='policy-set')return reply(200,{status:'ready'});
  }
  return reply(503,{status:'unavailable'});
 }catch{return reply(503,{status:'unavailable'});}
}
