import type {IdentityResult} from './identity.js';
import type {createNativeInsuranceDraft} from './insurance-commerce-native.js';

// Mount through the existing server's same-origin, bounded JSON reader and
// response writer. This handler cannot authenticate from request-body claims.
export const insuranceCommercePath='/api/admin/insurance-commerce';
type Dependencies={
 verify:(authorization:string|undefined)=>Promise<IdentityResult>;
 readBody:()=>Promise<unknown>;
 native:ReturnType<typeof createNativeInsuranceDraft>;
};
export async function handleInsuranceCommerce(method:string|undefined,authorization:string|undefined,dep:Dependencies){
 if(method!=='POST')return {code:405,body:{error:'method_not_allowed'}};
 try{
  const identity=await dep.verify(authorization);
  if(identity.kind==='unavailable')return {code:503,body:{error:'identity_unavailable'}};
  if(identity.kind!=='verified')return {code:401,body:{error:'identity_required'}};
  const payload=await dep.readBody();
  if(!payload||typeof payload!=='object'||Array.isArray(payload))return {code:400,body:{error:'invalid_insurance_draft'}};
  const result=await dep.native(identity.subject,identity.sessionId,payload);
  switch(result.status){
   case 'ready':return {code:200,body:result};
   case 'invalid':return {code:400,body:{error:'invalid_insurance_draft'}};
   case 'denied':return {code:403,body:{error:'insurance_draft_denied'}};
   case 'conflict':return {code:409,body:{error:'insurance_draft_conflict'}};
   default:return {code:503,body:{error:'insurance_draft_unavailable'}};
  }
 }catch{return {code:503,body:{error:'insurance_draft_unavailable'}};}
}
