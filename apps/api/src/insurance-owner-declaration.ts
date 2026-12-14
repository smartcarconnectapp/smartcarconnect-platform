import type {Pool} from 'pg';
import type {IdentityResult} from './identity.js';
export const insuranceOwnerDeclarationPath='/api/insurance/owner-declaration';
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const hex=/^[0-9a-f]{64}$/;
const obj=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
const id=(x:unknown):x is string=>typeof x==='string'&&uid.test(x);
const choice=(x:unknown)=>x==='UNKNOWN'||x==='EXISTING'||x==='NONE';
const type=(x:unknown)=>x==='COMPULSORY_INSURANCE'||x==='VOLUNTARY_INSURANCE';
const date=(x:unknown)=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x);
const keys=['status','vehicleId','periodId','type','asOf','expiryId','expiresOn','expiryState','ambiguous','officeLink','choice','savedChoice','revision','contextToken','stale','confirmedAt','replayed','privatePlanningReady','transmitted','revenueEligible','activationEnabled'];
type Result={status:'ready';[key:string]:unknown}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export function createNativeOwnerDeclaration(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string,vehicle:string,payload:unknown):Promise<Result>=>{
  if(!id(subject)||!id(session))return {status:'denied'};
  if(!id(vehicle)||!obj(payload)||!type(payload.type)||(payload.action!=='read'&&payload.action!=='record'))return {status:'invalid'};
  try{
   const {rows}=await pool.query('SELECT scc.a18_insurance_owner_declaration($1::uuid,$2::uuid,$3::uuid,$4::jsonb) AS result',[subject,session,vehicle,JSON.stringify(payload)]);
   const r:unknown=rows[0]?.result;
   if(!obj(r))return {status:'unavailable'};
   if(r.status==='invalid'||r.status==='denied'||r.status==='conflict')return {status:r.status};
   if(r.status!=='ready'||r.vehicleId!==vehicle||r.type!==payload.type||!id(r.periodId)||!choice(r.choice)
   ||!(r.savedChoice===null||choice(r.savedChoice))||!(r.expiryId===null||id(r.expiryId))||!(r.expiresOn===null||date(r.expiresOn))
   ||!date(r.asOf)||!['UNKNOWN','CURRENT','EXPIRING','EXPIRED'].includes(String(r.expiryState))
   ||!['PRESENT','ABSENT','UNRESOLVED'].includes(String(r.officeLink))||!Number.isSafeInteger(r.revision)||Number(r.revision)<0
   ||typeof r.contextToken!=='string'||!hex.test(r.contextToken)||!(r.confirmedAt===null||typeof r.confirmedAt==='string')
   ||!['stale','ambiguous','replayed','privatePlanningReady'].every(k=>typeof r[k]==='boolean')
   ||r.transmitted!==false||r.revenueEligible!==false||r.activationEnabled!==false
   ||(r.stale===true&&r.choice!=='UNKNOWN')||(r.privatePlanningReady===true&&(r.choice!=='NONE'||r.officeLink!=='ABSENT'||r.ambiguous===true||!id(r.expiryId)||!['EXPIRING','EXPIRED'].includes(String(r.expiryState)))))
    return {status:'unavailable'};
   if(payload.action==='record'&&(r.periodId!==payload.periodId||r.choice!==payload.choice||r.stale!==false||r.contextToken!==payload.contextToken))return {status:'conflict'};
   return {...Object.fromEntries(keys.map(k=>[k,r[k]])),status:'ready'};
  }catch{return {status:'unavailable'};}
 };
}
// Mount behind existing same-origin bounded JSON reader and verified bearer.
// Body: {vehicleId,details}; native derives owner/period/expiry/relationship.
export async function handleOwnerDeclaration(method:string|undefined,authorization:string|undefined,dep:{
 verify:(header:string|undefined)=>Promise<IdentityResult>;
 readBody:()=>Promise<unknown>;
 native:ReturnType<typeof createNativeOwnerDeclaration>;
}){
 if(method!=='POST')return {code:405,body:{error:'method_not_allowed'}};
 try{
  const v=await dep.verify(authorization);
  if(v.kind==='unavailable')return {code:503,body:{error:'identity_unavailable'}};
  if(v.kind!=='verified')return {code:401,body:{error:'identity_required'}};
  const body=await dep.readBody();
  if(!obj(body)||Object.keys(body).some(k=>k!=='vehicleId'&&k!=='details')||!id(body.vehicleId)||!obj(body.details))return {code:400,body:{error:'invalid_declaration'}};
  const r=await dep.native(v.subject,v.sessionId,body.vehicleId,body.details);
  const code=r.status==='ready'?200:r.status==='invalid'?400:r.status==='denied'?403:r.status==='conflict'?409:503;
  return {code,body:code===200?r:{error:'declaration_'+r.status}};
 }catch{return {code:503,body:{error:'declaration_unavailable'}};}
}
