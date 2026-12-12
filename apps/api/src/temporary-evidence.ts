import {createHash} from 'node:crypto';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const objectKey=/^a14\/[0-9a-f-]{36}\/[0-9a-f-]{36}\.jpg$/;
export const EVIDENCE_MAX_BYTES=524288;
type State='RESERVED'|'READY'|'CONFIRMED_PENDING_DELETE'|'REMOVAL_PENDING_DELETE'|'CONFIRMED_CLEARED'|'REMOVED';
export type EvidenceRow={id:string;recordId:string;state:State;reviewedKm:number|null;reviewedAt:string|null;clearedAt:string|null;sizeBytes:number;checksum:string;objectKey:string;recordKm:number;superseded:boolean};
export type EvidenceResult={status:'ready';evidence:EvidenceRow|null}|{status:'denied'|'invalid'|'conflict'|'limit'|'unavailable'};
export type EvidenceDb=(subject:string,session:string,vehicle:string,details:Record<string,string>)=>Promise<EvidenceResult>;
type PublicRow=Omit<EvidenceRow,'checksum'|'objectKey'>;
export type EvidenceResponse={status:'ready';evidence:PublicRow|null;image?:string;pending?:boolean}|{status:'denied'|'invalid'|'conflict'|'limit'|'unavailable'};
export type EvidenceStore={put:(key:string,bytes:Buffer,bearer:string)=>Promise<boolean>;read:(key:string,bearer:string)=>Promise<Buffer|null>;remove:(key:string,bearer:string)=>Promise<boolean>};
export type EvidenceService=(subject:string,session:string,vehicle:string,payload:unknown,bearer:string)=>Promise<EvidenceResponse>;
const digest=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
function isJpeg(b:Buffer){
 if(b.length<16||b.length>EVIDENCE_MAX_BYTES||b[0]!==255||b[1]!==216||b.at(-2)!==255||b.at(-1)!==217)return false;
 let i=2,dimensions=false;
 while(i+4<b.length){
  if(b[i++]!==255)return false;while(b[i]===255)i++;const marker=b[i++];
  if(marker===218)return dimensions;
  if(marker===217||marker===0||marker===216)return false;
  const n=b.readUInt16BE(i);if(n<2||i+n>b.length)return false;
  if(marker===192||marker===194){if(n<8)return false;const h=b.readUInt16BE(i+3),w=b.readUInt16BE(i+5);if(!w||!h||w>1600||h>1600)return false;dimensions=true;}
  i+=n;
 }
 return false;
}
function parsedImage(v:unknown):Buffer|null{
 if(typeof v!=='string'||v.length>699052||!/^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(v))return null;
 const b=Buffer.from(v,'base64');return b.toString('base64')===v&&isJpeg(b)?b:null;
}
function safe(r:EvidenceResult):EvidenceResponse{
 if(r.status!=='ready')return r;
 if(!r.evidence)return {status:'ready',evidence:null};
 const {checksum,objectKey,...evidence}=r.evidence;return {status:'ready',evidence};
}
const pending=(s:State)=>s==='CONFIRMED_PENDING_DELETE'||s==='REMOVAL_PENDING_DELETE';
export function createEvidenceService(db:EvidenceDb,store:EvidenceStore):EvidenceService{
 return async(subject,session,vehicle,payload,bearer)=>{
  try{
   if(!payload||typeof payload!=='object'||Array.isArray(payload))return {status:'invalid'};
   const p=payload as Record<string,unknown>,action=p.action;
   if(typeof action!=='string'||!['list','upload','view','confirm','remove','retryCleanup'].includes(action)||typeof p.recordId!=='string'||!uuid.test(p.recordId))return {status:'invalid'};
   const allowed=action==='list'?['action','recordId']:action==='upload'?['action','recordId','attachmentId','image']:action==='confirm'?['action','recordId','attachmentId','reviewedKm']:['action','recordId','attachmentId'];
   if(Object.keys(p).some(k=>!allowed.includes(k))||(action!=='list'&&(typeof p.attachmentId!=='string'||!uuid.test(p.attachmentId))))return {status:'invalid'};
   const recordId=p.recordId.toLowerCase(),id=typeof p.attachmentId==='string'?p.attachmentId.toLowerCase():'';
   const call=(op:string,attachmentId?:string,extra:Record<string,string>={})=>db(subject,session,vehicle,{action:op,recordId,...(attachmentId?{attachmentId}:{}),...extra});
   const valid=(r:EvidenceRow)=>r.recordId===recordId&&uuid.test(r.id)&&objectKey.test(r.objectKey)&&r.objectKey.endsWith('/'+r.id+'.jpg')&&/^[0-9a-f]{64}$/.test(r.checksum)&&Number.isInteger(r.sizeBytes)&&r.sizeBytes>=4&&r.sizeBytes<=EVIDENCE_MAX_BYTES;
   async function image(r:EvidenceRow){if(!valid(r))return null;const b=await store.read(r.objectKey,bearer);return b&&b.length===r.sizeBytes&&isJpeg(b)&&digest(b)===r.checksum?b:null;}
   async function cleanup(r:EvidenceRow):Promise<EvidenceResponse>{
    if(!valid(r)||!pending(r.state))return {status:'conflict'};
    // Only an acknowledged Storage API remove, followed by native metadata absence, can clear.
    if(!await store.remove(r.objectKey,bearer))return {...safe({status:'ready',evidence:r}),pending:true} as EvidenceResponse;
    const cleared=await call('markCleared',r.id);
    if(cleared.status==='ready')return safe(cleared);
    if(cleared.status==='denied')return cleared;
    return {...safe({status:'ready',evidence:r}),pending:true} as EvidenceResponse;
   }
   if(action==='upload'){
    const b=parsedImage(p.image);if(!b)return {status:'invalid'};
    const r=await call('reserve',id,{sizeBytes:String(b.length),checksum:digest(b)});
    if(r.status!=='ready'||!r.evidence)return safe(r);
    const e=r.evidence;if(!valid(e)||e.id!==id)return {status:'unavailable'};
    if(e.state!=='RESERVED')return safe(r);
    // A lost success response may be retried; no overwrite. Re-read exact digest.
    await store.put(e.objectKey,b,bearer);
    if(!await image(e))return {...safe(r),pending:true} as EvidenceResponse;
    return safe(await call('markReady',id));
   }
   const r=await call('list');if(r.status!=='ready'||!r.evidence)return action==='list'?safe(r):r.status==='ready'?{status:'conflict'}:r;
   const e=r.evidence;if(!valid(e))return {status:'unavailable'};
   if(action==='list'){
    if(pending(e.state))return cleanup(e);
    if(e.state==='RESERVED'&&!e.superseded&&await image(e))return safe(await call('markReady',e.id));
    return safe(r);
   }
   if(e.id!==id)return {status:'conflict'};
   if(action==='retryCleanup')return pending(e.state)?cleanup(e):safe(r);
   if(action==='view'){
    if(e.state!=='READY'||e.superseded)return {status:'conflict'};
    const b=await image(e);if(!b)return {status:'unavailable'};
    // Reauthorize after the provider read, before releasing bytes.
    const current=await call('list');if(current.status!=='ready'||current.evidence?.id!==id||current.evidence.state!=='READY'||current.evidence.superseded)return {status:'denied'};
    return {...safe(current),image:b.toString('base64')} as EvidenceResponse;
   }
   if(action==='confirm'){
    if(typeof p.reviewedKm!=='string'||!/^\d{1,9}$/.test(p.reviewedKm)||Number(p.reviewedKm)!==e.recordKm)return {status:'invalid'};
    if(e.state==='CONFIRMED_CLEARED')return safe(r);
    if(e.state==='CONFIRMED_PENDING_DELETE')return cleanup(e);
    if(e.state!=='READY'||e.superseded||!await image(e))return {status:'conflict'};
    const confirmed=await call('confirm',id,{reviewedKm:p.reviewedKm});
    if(confirmed.status!=='ready'||!confirmed.evidence)return safe(confirmed);
    return pending(confirmed.evidence.state)?cleanup(confirmed.evidence):safe(confirmed);
   }
   const removed=await call('remove',id);if(removed.status!=='ready'||!removed.evidence)return safe(removed);
   return pending(removed.evidence.state)?cleanup(removed.evidence):safe(removed);
  }catch{return {status:'unavailable'};}
 };
}
export function createSupabaseEvidenceStore(env:NodeJS.ProcessEnv,transport:typeof fetch=fetch):EvidenceStore|undefined{
 if(env.SCC_A14_EVIDENCE_ENABLED!=='true')return undefined;
 const url=env.SCC_AUTH_URL,key=env.SCC_AUTH_PUBLISHABLE_KEY;
 if(env.SCC_ENV!=='dev'||url!=='https://dlgqnjsyseshrsetdvte.supabase.co'||!key||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key))throw Error('Invalid DEV evidence boundary');
 const base=url+'/storage/v1/object',bucket='scc-temp-evidence';
 const request=(path:string,bearer:string,options:RequestInit={})=>transport(base+path,{...options,headers:{apikey:key,Authorization:bearer,...options.headers},cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
 return {
  put:async(k,b,bearer)=>{if(!objectKey.test(k)||!isJpeg(b))return false;try{const r=await request('/'+bucket+'/'+k,bearer,{method:'POST',headers:{'Content-Type':'image/jpeg','x-upsert':'false','Cache-Control':'no-store, max-age=0'},body:new Uint8Array(b)});return r.ok;}catch{return false;}},
  read:async(k,bearer)=>{if(!objectKey.test(k))return null;try{const r=await request('/authenticated/'+bucket+'/'+k,bearer);if(!r.ok||!r.body||!/^image\/jpeg(?:;|$)/i.test(r.headers.get('content-type')??''))return null;const reader=r.body.getReader(),chunks:Buffer[]=[];let size=0;try{for(;;){const x=await reader.read();if(x.done)break;size+=x.value.byteLength;if(size>EVIDENCE_MAX_BYTES){await reader.cancel();return null;}chunks.push(Buffer.from(x.value));}}finally{reader.releaseLock();}return Buffer.concat(chunks);}catch{return null;}},
  remove:async(k,bearer)=>{if(!objectKey.test(k))return false;try{const r=await request('/'+bucket,bearer,{method:'DELETE',headers:{'Content-Type':'application/json'},body:JSON.stringify({prefixes:[k]})});if(!r.ok)return false;const data:unknown=await r.json();return Array.isArray(data)&&data.every(x=>x&&typeof x==='object'&&'name' in x&&x.name===k);}catch{return false;}}
 };
}
