import type {Pool} from 'pg';
import type {IdentityResult} from './identity.js';
export const accountRightsPreparationPath='/api/identity/requests/prepare';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const obj=(v:unknown):v is Record<string,unknown>=>!!v&&typeof v==='object'&&!Array.isArray(v);
const str=(v:unknown):v is string=>typeof v==='string';
const nil=(v:unknown)=>v===null||str(v);
const stamp=(v:unknown)=>str(v)&&/^\d{4}-\d{2}-\d{2}T/.test(v)&&Number.isFinite(Date.parse(v));
const optionalStamp=(v:unknown)=>v===null||stamp(v);
const id=(v:unknown)=>str(v)&&uuid.test(v);
const requestState=(v:unknown)=>['PENDING','PROCESSING','COMPLETED','FAILED','CANCELLED'].includes(String(v));
type Check=(v:unknown)=>boolean;
const contracts:Record<string,Record<string,Check>>={
 preferences:{timezone:str,locale:str},
 notifications:{category:str,channel:str,enabled:v=>typeof v==='boolean',quietStart:nil,quietEnd:nil},
 consents:{id,purpose:str,policyVersion:str,grantedAt:stamp,revokedAt:optionalStamp},
 savedCategories:{id,name:str,iconKey:str},
 savedItems:{id,title:nil,scope:str,categoryId:v=>v===null||id(v),createdAt:stamp},
 exportRequests:{id,state:requestState,requestedAt:stamp,completedAt:optionalStamp},
 deletionRequests:{id,state:requestState,requestedAt:stamp,completedAt:optionalStamp}
};
const truncationKeys=Object.keys(contracts).filter(k=>k!=='preferences');
const dependencyKeys=['ownership','sharedAccess','fleet','canonicalHistory','transfer','evidence','operatorSupport','serviceRelationships','consentAudit','privateSettings'];
function project(v:unknown,fields:Record<string,Check>){
 if(!obj(v)||!Object.entries(fields).every(([k,check])=>check(v[k])))return null;
 return Object.fromEntries(Object.keys(fields).map(k=>[k,v[k]]));
}
function bools(v:unknown,keys:string[]){
 if(!obj(v)||!keys.every(k=>typeof v[k]==='boolean'))return null;
 return Object.fromEntries(keys.map(k=>[k,v[k]]));
}
const reviewKeys=['deviceLink','personalGps','vehicleGps','retainedEndpoint','gpsMileage','vehiclePolicies','notifications','providerAndDriverLinks'];
function reviewScope(v:unknown){
 if(!obj(v)||v.localDeviceReviewRequired!==true||v.operatorReviewRequired!==true||v.inventoryComplete!==false)return null;
 const data=bools(v,reviewKeys);
 return data?{...data,localDeviceReviewRequired:true,operatorReviewRequired:true,inventoryComplete:false}:null;
}
type Result={status:'prepared';kind:'export'|'delete';requestId:string;[key:string]:unknown}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export function createAccountRightsPreparation(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string,kind:'export'|'delete',requestId:string):Promise<Result>=>{
  if(!uuid.test(subject)||!uuid.test(session))return {status:'denied'};
  if((kind!=='export'&&kind!=='delete')||!uuid.test(requestId))return {status:'invalid'};
  try{
   const params=[subject,session,kind,requestId];
   let rows;
   try{({rows}=await pool.query('SELECT scc.a19_account_rights_prepare_review_v1($1::uuid,$2::uuid,$3::text,$4::uuid) AS result',params));}
   catch(e){
    // Old database during staged rollout remains explicitly PARTIAL. Never fallback on identity denial or generic failure.
    const code=obj(e)?e.code:undefined;
    if(code!=='42883'&&code!=='42501')throw e;
    ({rows}=await pool.query('SELECT scc.a19_account_rights_prepare($1::uuid,$2::uuid,$3::text,$4::uuid) AS result',params));
   }
   const r:unknown=rows[0]?.result;if(!obj(r))return {status:'unavailable'};
   if(r.status==='invalid'||r.status==='denied'||r.status==='conflict')return {status:r.status};
   if(r.status!=='prepared'||r.kind!==kind||r.requestId!==requestId.toLowerCase()||r.completed!==false)return {status:'unavailable'};
   const scope=r.reviewScope===undefined?undefined:reviewScope(r.reviewScope);
   if(r.reviewScope!==undefined&&!scope)return {status:'unavailable'};
   if(kind==='delete'){
    const deps=bools(r.dependencies,dependencyKeys);
    return deps&&r.reviewRequired===true&&r.executionAllowed===false?{status:'prepared',kind,requestId:r.requestId,dependencies:deps,reviewRequired:true,executionAllowed:false,completed:false,...(scope?{reviewScope:scope}:{})}:{status:'unavailable'};
   }
   if(r.completeness!=='PARTIAL'||r.released!==false||!obj(r.data))return {status:'unavailable'};
   const p=project(r.data.profile,{displayName:nil,locale:str,createdAt:stamp}),truncated=bools(r.truncated,truncationKeys);
   if(!p||!truncated)return {status:'unavailable'};
   const data:Record<string,unknown>={profile:p};
   for(const [key,contract] of Object.entries(contracts)){
    const list=r.data[key];if(!Array.isArray(list)||list.length>(key==='preferences'?1:100))return {status:'unavailable'};
    const safe=list.map(v=>project(v,contract));if(safe.some(v=>v===null))return {status:'unavailable'};
    data[key]=safe;
   }
   // Preparation is internal to the candidate. No download, stored artifact or completion claim.
   return {status:'prepared',kind,requestId:r.requestId,completeness:'PARTIAL',data,truncated,released:false,completed:false,...(scope?{reviewScope:scope}:{})};
  }catch{return {status:'unavailable'};}
 };
}
export async function handleAccountRightsPreparation(method:string|undefined,authorization:string|undefined,dep:{
 verify:(authorization:string|undefined)=>Promise<IdentityResult>;
 readBody:()=>Promise<unknown>;
 prepare:ReturnType<typeof createAccountRightsPreparation>;
}){
 if(method!=='POST')return {code:405,body:{error:'method_not_allowed'}};
 try{
  const v=await dep.verify(authorization);
  if(v.kind!=='verified')return {code:v.kind==='unauthorized'?401:503,body:{error:'identity_unavailable'}};
  const b=await dep.readBody();
  if(!obj(b)||Object.keys(b).length!==2||(b.kind!=='export'&&b.kind!=='delete')||typeof b.requestId!=='string'||!uuid.test(b.requestId))return {code:400,body:{error:'invalid_request'}};
  const r=await dep.prepare(v.subject,v.sessionId,b.kind,b.requestId);
  const code=r.status==='prepared'?200:r.status==='invalid'?400:r.status==='denied'?403:r.status==='conflict'?409:503;
  // Public preflight must not return the internal personal-data preparation payload.
    if(r.status==='prepared'){
   const scope=reviewScope(r.reviewScope);
   return {code:200,body:r.kind==='export'?{status:'prepared',kind:r.kind,requestId:r.requestId,completeness:'PARTIAL',released:false,completed:false,...(scope?{reviewScope:scope}:{})}:{status:'prepared',kind:r.kind,requestId:r.requestId,reviewRequired:true,executionAllowed:false,completed:false,...(scope?{reviewScope:scope}:{})}};
  }
  return {code,body:{error:'request_'+r.status}};
 }catch{return {code:503,body:{error:'preparation_unavailable'}};}
}

// Internal candidate only; no HTTP route for these records. Reuse A15 canonical projection.
export function createAccountVehicleRightsPreparation(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string,requestId:string,periodId:string|null)=>{
  if(!uuid.test(subject)||!uuid.test(session))return {status:'denied'} as const;
  if(!uuid.test(requestId)||(periodId!==null&&!uuid.test(periodId)))return {status:'invalid'} as const;
  try{
   const {rows}=await pool.query('SELECT scc.a19_account_vehicle_rights_prepare($1::uuid,$2::uuid,$3::uuid,$4::uuid) AS result',[subject,session,requestId,periodId]);
   const r:unknown=rows[0]?.result;if(!obj(r))return {status:'unavailable'} as const;
   if(r.status==='denied'||r.status==='conflict'||r.status==='limit')return {status:r.status};
   if(r.status!=='prepared'||r.requestId!==requestId.toLowerCase()||r.completeness!=='PARTIAL'||r.released!==false||r.completed!==false||!obj(r.history))return {status:'unavailable'} as const;
   const h=r.history;const fields:Record<string,Check>=periodId===null?{id,vehicleId:id,label:str,startedAt:stamp,endedAt:optionalStamp}:{id,kind:v=>['odometer','service','expense'].includes(String(v)),when:stamp,detail:str,km:v=>v===null||Number.isSafeInteger(v),amount:nil,currency:nil,superseded:v=>typeof v==='boolean'};
   const list=periodId===null?h.periods:h.rows;
   if(h.status!=='ready'||(periodId!==null&&h.periodId!==periodId.toLowerCase())||!Array.isArray(list)||list.length>(periodId===null?1000:3000))return {status:'unavailable'} as const;
   const safe=list.map(v=>project(v,fields));if(safe.some(v=>v===null))return {status:'unavailable'} as const;
   return {status:'prepared',requestId:r.requestId,completeness:'PARTIAL',released:false,completed:false,history:periodId===null?{periods:safe}:{periodId:periodId.toLowerCase(),rows:safe}} as const;
  }catch{return {status:'unavailable'} as const;}
 };
}
