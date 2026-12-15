import type {Pool} from 'pg';
import type {IdentityResult} from './identity.js';
export const accountRequestStatusPath='/api/identity/requests/status';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const states=['PENDING','PROCESSING','COMPLETED','FAILED','CANCELLED'] as const;
type State=typeof states[number];
type Item={id:string;state:State;requestedAt:string;completedAt:string|null};
type Result={status:'ready';exports:Item[];deletions:Item[];moreExports:boolean;moreDeletions:boolean}|{status:'denied'|'unavailable'};
const obj=(v:unknown):v is Record<string,unknown>=>!!v&&typeof v==='object'&&!Array.isArray(v);
const stamp=(v:unknown):v is string=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T/.test(v)&&Number.isFinite(Date.parse(v));
function items(v:unknown):Item[]|null{
 if(!Array.isArray(v)||v.length>20)return null;
 const out:Item[]=[];const seen=new Set<string>();
 for(const r of v){
  if(!obj(r)||typeof r.id!=='string'||!uuid.test(r.id)||seen.has(r.id)||!states.includes(r.state as State)||!stamp(r.requestedAt)||!(r.completedAt===null||stamp(r.completedAt)))return null;
  seen.add(r.id);out.push({id:r.id,state:r.state as State,requestedAt:r.requestedAt,completedAt:r.completedAt});
 }
 return out;
}
export function createAccountRequestStatus(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string):Promise<Result>=>{
  if(!uuid.test(subject)||!uuid.test(session))return {status:'denied'};
  try{
   const {rows}=await pool.query('SELECT scc.a19_account_request_status($1::uuid,$2::uuid) AS result',[subject,session]);
   const r:unknown=rows[0]?.result;
   if(!obj(r))return {status:'unavailable'};
   if(r.status==='denied')return {status:'denied'};
   const e=items(r.exports),d=items(r.deletions);
   if(r.status!=='ready'||!e||!d||typeof r.moreExports!=='boolean'||typeof r.moreDeletions!=='boolean')return {status:'unavailable'};
   return {status:'ready',exports:e,deletions:d,moreExports:r.moreExports,moreDeletions:r.moreDeletions};
  }catch{return {status:'unavailable'};}
 };
}
// Candidate integration hook: use the verified identity and existing no-store API response policy.
export async function handleAccountRequestStatus(method:string|undefined,authorization:string|undefined,dep:{
 verify:(authorization:string|undefined)=>Promise<IdentityResult>;
 read:ReturnType<typeof createAccountRequestStatus>;
}){
 if(method!=='GET')return {code:405,body:{error:'method_not_allowed'}};
 try{
  const identity=await dep.verify(authorization);
  if(identity.kind!=='verified')return {code:identity.kind==='unauthorized'?401:503,body:{error:'identity_unavailable'}};
  const r=await dep.read(identity.subject,identity.sessionId);
  return r.status==='ready'?{code:200,body:r}:r.status==='denied'?{code:403,body:{error:'scope_denied'}}:{code:503,body:{error:'request_status_unavailable'}};
 }catch{return {code:503,body:{error:'request_status_unavailable'}};}
}

export const accountRequestCancelPath='/api/identity/requests/cancel';
type CancelResult={status:'cancelled';requestId:string}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export function createAccountRequestCancel(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string,kind:'export'|'delete',requestId:string):Promise<CancelResult>=>{
  if(!uuid.test(subject)||!uuid.test(session))return {status:'denied'};
  if((kind!=='export'&&kind!=='delete')||!uuid.test(requestId))return {status:'invalid'};
  try{
   const {rows}=await pool.query('SELECT scc.a19_account_request_cancel($1::uuid,$2::uuid,$3::text,$4::uuid) AS result',[subject,session,kind,requestId]);
   const r:unknown=rows[0]?.result;
   if(!obj(r))return {status:'unavailable'};
   if(r.status==='cancelled'&&r.requestId===requestId.toLowerCase())return {status:'cancelled',requestId:r.requestId};
   if(r.status==='invalid'||r.status==='denied'||r.status==='conflict')return {status:r.status};
   return {status:'unavailable'};
  }catch{return {status:'unavailable'};}
 };
}
export async function handleAccountRequestCancel(method:string|undefined,authorization:string|undefined,dep:{
 verify:(authorization:string|undefined)=>Promise<IdentityResult>;
 readBody:()=>Promise<unknown>; // existing bounded same-origin reader
 cancel:ReturnType<typeof createAccountRequestCancel>;
}){
 if(method!=='POST')return {code:405,body:{error:'method_not_allowed'}};
 try{
  const identity=await dep.verify(authorization);
  if(identity.kind!=='verified')return {code:identity.kind==='unauthorized'?401:503,body:{error:'identity_unavailable'}};
  const body=await dep.readBody();
  if(!obj(body)||Object.keys(body).length!==2||(body.kind!=='export'&&body.kind!=='delete')||typeof body.requestId!=='string'||!uuid.test(body.requestId))return {code:400,body:{error:'invalid_request'}};
  const r=await dep.cancel(identity.subject,identity.sessionId,body.kind,body.requestId);
  const code=r.status==='cancelled'?200:r.status==='invalid'?400:r.status==='denied'?403:r.status==='conflict'?409:503;
  return {code,body:code===200?r:{error:'request_'+r.status}};
 }catch{return {code:503,body:{error:'request_status_unavailable'}};}
}
