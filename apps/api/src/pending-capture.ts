import {createHash} from 'node:crypto';
import {isJpeg,parsedImage,type EvidenceStore} from './temporary-evidence.js';
type Status='denied'|'invalid'|'conflict'|'limit'|'unavailable';
type Fact={id:string;kind:'odometer'|'expense'|'service'|'compliance';when:string;value:string;version:string;[key:string]:unknown};
type CaptureActivity='odometer'|'energy'|'expense'|'service'|'tax'|'insurance';
const captureActivities=new Set<string>(['odometer','energy','expense','service','tax','insurance']);
type Capture={captureActivity?:CaptureActivity|null;id:string;state:string;capturedAt:string;sizeBytes:number;checksum:string;objectKey:string;verifiedFact:Fact|null;reviewedAt:string|null;clearedAt:string|null};
export type CaptureResult={status:'ready';capture?:Capture;items?:Omit<Capture,'objectKey'|'checksum'|'sizeBytes'>[];targets?:Fact[]}|{status:Status};
export type CaptureDb=(subject:string,session:string,vehicle:string,details:Record<string,string>)=>Promise<CaptureResult>;
export type CaptureService=(subject:string,session:string,vehicle:string,payload:unknown,bearer:string)=>Promise<CaptureResponse>;
type CaptureResponse={status:'ready';capture?:Omit<Capture,'objectKey'|'checksum'>;items?:Omit<Capture,'objectKey'|'checksum'|'sizeBytes'>[];targets?:Fact[];image?:string;pending?:boolean}|{status:Status};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const key=/^a14\/[0-9a-f-]{36}\/[0-9a-f-]{36}\.jpg$/;
const hash=(b:Buffer)=>createHash('sha256').update(b).digest('hex');
const valid=(c:Capture)=>uuid.test(c.id)&&key.test(c.objectKey)&&c.objectKey.endsWith('/'+c.id+'.jpg')&&/^[0-9a-f]{64}$/.test(c.checksum)&&Number.isInteger(c.sizeBytes)&&c.sizeBytes>=4&&c.sizeBytes<=524288;
const pending=(s:string)=>s==='CONFIRMED_PENDING_DELETE'||s==='REMOVAL_PENDING_DELETE';
function safe(r:CaptureResult):CaptureResponse{
 if(r.status!=='ready')return r;
 if(!r.capture)return {status:'ready',...(r.items?{items:r.items}:{}),...(r.targets?{targets:r.targets}:{})};
 const {objectKey,checksum,...capture}=r.capture;return {status:'ready',capture};
}
export function createCaptureService(db:CaptureDb,store:EvidenceStore):CaptureService{
 return async(subject,session,vehicle,payload,bearer)=>{
  try{
   if(!payload||typeof payload!=='object'||Array.isArray(payload))return {status:'invalid'};
   const p=payload as Record<string,unknown>,action=p.action;
   if(typeof action!=='string'||!['list','targets','upload','view','confirm','remove','retryCleanup'].includes(action))return {status:'invalid'};
   const simple=action==='list'||(action==='targets'&&!('attachmentId' in p)),fields=simple?['action']:action==='targets'?['action','attachmentId']:action==='upload'?['action','attachmentId','image','captureActivity']:action==='confirm'?['action','attachmentId','fact']:['action','attachmentId'];
   const contextKeys=['fleetUseId','ownerReviewUseId'];if(contextKeys.filter(k=>k in p).length>1||contextKeys.some(k=>k in p&&(typeof p[k]!=='string'||!uuid.test(p[k] as string))))return {status:'invalid'};
   const context:Record<string,string>={};for(const k of contextKeys)if(typeof p[k]==='string')context[k]=(p[k] as string).toLowerCase();
   if(Object.keys(p).some(k=>!fields.includes(k)&&!contextKeys.includes(k))||(!simple&&(typeof p.attachmentId!=='string'||!uuid.test(p.attachmentId))))return {status:'invalid'};
   const id=typeof p.attachmentId==='string'?p.attachmentId.toLowerCase():'';
   const call=(op:string,extra:Record<string,string>={})=>db(subject,session,vehicle,{action:op,...context,...(simple?{}:{attachmentId:id}),...extra});
   const read=async(c:Capture)=>{if(!valid(c)||c.id!==id)return null;const b=await store.read(c.objectKey,bearer);return b&&b.length===c.sizeBytes&&isJpeg(b)&&hash(b)===c.checksum?b:null;};
   const cleanup=async(c:Capture):Promise<CaptureResponse>=>{
    if(!valid(c)||c.id!==id||!pending(c.state))return {status:'conflict'};
    if(await store.remove(c.objectKey,bearer)){const r=await call('markCleared');if(r.status==='ready'||r.status==='denied')return safe(r);}
    return {...safe({status:'ready',capture:c}),pending:true} as CaptureResponse;
   };
   if(simple||action==='targets')return safe(await call(action));
   if(action==='upload'){
    const activity=p.captureActivity;
    if(activity!==undefined&&(typeof activity!=='string'||!captureActivities.has(activity)))return {status:'invalid'};
    const b=parsedImage(p.image);if(!b)return {status:'invalid'};
    const r=await call('reserve',{sizeBytes:String(b.length),checksum:hash(b),...(typeof activity==='string'?{captureActivity:activity}:{})});
    if(r.status!=='ready'||!r.capture)return safe(r);
    const c=r.capture;if(!valid(c)||c.id!==id)return {status:'unavailable'};
    // Do not upload or acknowledge a typed capture until the native reservation confirms its durable intent.
    if((c.captureActivity??null)!==(activity??null))return {status:'conflict'};
    if(c.state!=='RESERVED')return safe(r);
    await store.put(c.objectKey,b,bearer);
    if(!await read(c))return {...safe(r),pending:true} as CaptureResponse;
    return safe(await call('markReady'));
   }
   let r=await call('get');if(r.status!=='ready'||!r.capture)return safe(r);
   let c=r.capture;if(!valid(c)||c.id!==id)return {status:'unavailable'};
   if(action==='retryCleanup')return pending(c.state)?cleanup(c):safe(r);
   if(action==='view'){
    if(!['READY','RESERVED'].includes(c.state))return {status:'conflict'};
    const b=await read(c);if(!b)return {...safe(r),pending:c.state==='RESERVED'} as CaptureResponse;
    if(c.state==='RESERVED'){r=await call('markReady');if(r.status!=='ready'||r.capture?.state!=='READY')return safe(r);}
    const current=await call('get');
    if(current.status!=='ready'||current.capture?.id!==id||current.capture.state!=='READY')return {status:'denied'};
    return {...safe(current),image:b.toString('base64')} as CaptureResponse;
   }
   if(action==='confirm'){
    if(!p.fact||typeof p.fact!=='object'||Array.isArray(p.fact))return {status:'invalid'};
    const fact=JSON.stringify(p.fact);if(fact.length>8000)return {status:'invalid'};
    if(c.state==='READY'&&!await read(c))return {status:'conflict'};
    if(!['READY','CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED'].includes(c.state))return {status:'conflict'};
    r=await call('confirm',{fact});if(r.status!=='ready'||!r.capture)return safe(r);
    return pending(r.capture.state)?cleanup(r.capture):safe(r);
   }
   r=await call('remove');if(r.status!=='ready'||!r.capture)return safe(r);
   return pending(r.capture.state)?cleanup(r.capture):safe(r);
  }catch{return {status:'unavailable'};}
 };
}
