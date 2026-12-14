// A18 native draft transport, not mounted until the registered SQL migration
// and shared API ownership are reconciled. No elevated pool or direct table access.
import type {Pool} from 'pg';
type DraftObject=Record<string,unknown>;
type Result={status:'ready';activationEnabled:false;draft:DraftObject}|{status:'ready';activationEnabled:false;partners:DraftObject[];agreements:DraftObject[]}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const record=(x:unknown):x is DraftObject=>!!x&&typeof x==='object'&&!Array.isArray(x);
const partner=(x:unknown):x is DraftObject=>record(x)&&typeof x.id==='string'&&uuid.test(x.id)&&x.status==='DRAFT'&&typeof x.code==='string'&&typeof x.displayName==='string'&&['INSURER','BROKER','OTHER'].includes(String(x.kind));
const agreement=(x:unknown):x is DraftObject=>record(x)&&typeof x.id==='string'&&uuid.test(x.id)&&typeof x.partnerId==='string'&&uuid.test(x.partnerId)&&x.state==='DRAFT'&&Number.isSafeInteger(x.version)&&typeof x.channel==='string'&&['quoteDistributionAllowed','referralAllowed','dataSharingAllowed','remunerationAllowed'].every(k=>x[k]===false);
const project=(x:DraftObject,keys:string[])=>Object.fromEntries(keys.map(k=>[k,x[k]]));
const partnerKeys=['id','code','displayName','kind','status'];
const agreementKeys=['id','partnerId','version','channel','state','effectiveFrom','effectiveTo','evidenceId','remunerationTerms','quoteDistributionAllowed','referralAllowed','dataSharingAllowed','remunerationAllowed'];
export function createNativeInsuranceDraft(pool:Pick<Pool,'query'>){
 return async(subject:string,session:string,payload:unknown):Promise<Result>=>{
  if(!uuid.test(subject)||!uuid.test(session))return {status:'denied'};
  if(!record(payload)||!['list','draftPartner','draftAgreement'].includes(String(payload.action)))return {status:'invalid'};
  try{
   const {rows}=await pool.query('SELECT scc.a18_insurance_draft($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)]);
   const r:unknown=rows[0]?.result;
   if(!record(r))return {status:'unavailable'};
   if(r.status==='invalid'||r.status==='denied'||r.status==='conflict')return {status:r.status};
   if(r.status!=='ready'||r.activationEnabled!==false)return {status:'unavailable'};
   if(payload.action==='list'&&Array.isArray(r.partners)&&Array.isArray(r.agreements)&&r.partners.every(partner)&&r.agreements.every(agreement))
    return {status:'ready',activationEnabled:false,partners:r.partners.map(x=>project(x,partnerKeys)),agreements:r.agreements.map(x=>project(x,agreementKeys))};
   if(payload.action==='draftPartner'&&partner(r.draft)&&r.draft.id===payload.requestId)
    return {status:'ready',activationEnabled:false,draft:project(r.draft,partnerKeys)};
   if(payload.action==='draftAgreement'&&agreement(r.draft)&&r.draft.id===payload.requestId&&r.draft.partnerId===payload.partnerId&&r.draft.authorizedAt===null&&r.draft.authorizedById===null&&r.draft.approvedLandingUrl===null)
    return {status:'ready',activationEnabled:false,draft:project(r.draft,[...agreementKeys,'authorizedAt','authorizedById','approvedLandingUrl'])};
   return {status:'unavailable'};
  }catch{return {status:'unavailable'};}
 };
}
