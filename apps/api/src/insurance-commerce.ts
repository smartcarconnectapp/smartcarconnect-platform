import {createHash} from 'node:crypto';

// Draft-only business commands. The adapter MUST authenticate live session,
// lock the operator and partner, and commit the draft + audit atomically.
// No live adapter, provider network, activation, lead store or route is supplied here.
type Identity={subject:string;session:string};
type Kind='INSURER'|'BROKER'|'OTHER';
type PartnerDraft={id:string;code:string;displayName:string;kind:Kind;status:'DRAFT'};
type AgreementDraft={id:string;partnerId:string;version:number;channel:string;state:'DRAFT';effectiveFrom:string|null;effectiveTo:string|null;evidenceId:string|null;remunerationTerms:string|null;authorizedById:null;authorizedAt:null;quoteDistributionAllowed:false;referralAllowed:false;dataSharingAllowed:false;remunerationAllowed:false;approvedLandingUrl:null};
type Receipt={operatorId:string;digest:string;draft:PartnerDraft|AgreementDraft};
type DraftResult={status:'ready';draft:PartnerDraft|AgreementDraft;activationEnabled:false}|{status:'invalid'|'denied'|'conflict'|'unavailable'};
export interface DraftTransaction{
 readonly operatorId:string;
 receipt(requestId:string):Promise<Receipt|null>;
 partnerByCode(code:string):Promise<PartnerDraft|null>;
 lockDraftPartner(id:string):Promise<PartnerDraft|null>;
 maxAgreementVersion(partnerId:string):Promise<number>;
 evidenceExists(id:string):Promise<boolean>;
 insertPartner(draft:PartnerDraft):Promise<void>;
 insertAgreement(draft:AgreementDraft):Promise<void>;
 insertReceipt(requestId:string,receipt:Receipt):Promise<void>;
}
export interface DraftRepository{
 // Return null for any inactive, revoked, non-OWNER or stale session.
 // Serialize concurrent commands for the same request, partner code and agreement
 // partner; all exceptions must roll back. Recheck identity within transaction.
 withOwnerDraftTransaction<T>(identity:Identity,work:(tx:DraftTransaction)=>Promise<T>):Promise<T|null>;
}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const validId=(x:unknown):x is string=>typeof x==='string'&&uuid.test(x);
const string=(x:unknown,max:number):x is string=>typeof x==='string'&&x.length>0&&x.length<=max&&x===x.trim()&&!/[\u0000-\u001f\u007f]/.test(x);
function date(x:unknown):x is string{
 if(typeof x!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(x))return false;
 const n=Date.parse(x+'T00:00:00Z');return Number.isFinite(n)&&new Date(n).toISOString().slice(0,10)===x;
}
const exact=(p:Record<string,unknown>,keys:string[])=>Object.keys(p).every(k=>keys.includes(k))&&keys.every(k=>Object.hasOwn(p,k));
const record=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
type Command={action:'draftPartner';requestId:string;code:string;displayName:string;kind:Kind}|{action:'draftAgreement';requestId:string;partnerId:string;channel:string;effectiveFrom:string|null;effectiveTo:string|null;evidenceId:string|null;remunerationTerms:string|null};
function parse(x:unknown):Command|null{
 if(!record(x)||!validId(x.requestId))return null;
 if(x.action==='draftPartner'&&exact(x,['action','requestId','code','displayName','kind'])&&typeof x.code==='string'&&/^[A-Z0-9][A-Z0-9_-]{0,63}$/.test(x.code)&&string(x.displayName,160)&&(x.kind==='INSURER'||x.kind==='BROKER'||x.kind==='OTHER'))
  return {action:x.action,requestId:x.requestId,code:x.code,displayName:x.displayName,kind:x.kind};
 if(x.action==='draftAgreement'&&exact(x,['action','requestId','partnerId','channel','effectiveFrom','effectiveTo','evidenceId','remunerationTerms'])&&validId(x.partnerId)&&string(x.channel,80)&&(x.effectiveFrom===null||date(x.effectiveFrom))&&(x.effectiveTo===null||date(x.effectiveTo))&&(!x.effectiveFrom||!x.effectiveTo||x.effectiveFrom<=x.effectiveTo)&&(x.evidenceId===null||validId(x.evidenceId))&&(x.remunerationTerms===null||string(x.remunerationTerms,500)))
  return {action:x.action,requestId:x.requestId,partnerId:x.partnerId,channel:x.channel,effectiveFrom:x.effectiveFrom,effectiveTo:x.effectiveTo,evidenceId:x.evidenceId,remunerationTerms:x.remunerationTerms};
 return null;
}
const ready=(draft:PartnerDraft|AgreementDraft):DraftResult=>({status:'ready',draft,activationEnabled:false});
export function createInsuranceDraftService(repository:DraftRepository){
 return async(identity:Identity,payload:unknown):Promise<DraftResult>=>{
  const command=parse(payload);if(!command)return {status:'invalid'};
  if(!validId(identity.subject)||!validId(identity.session))return {status:'denied'};
  const digest=createHash('sha256').update(JSON.stringify(command)).digest('hex');
  try{
   const result=await repository.withOwnerDraftTransaction<DraftResult>(identity,async tx=>{
    if(!validId(tx.operatorId))return {status:'denied'};
    const prior=await tx.receipt(command.requestId);
    if(prior)return prior.operatorId===tx.operatorId&&prior.digest===digest?ready(prior.draft):{status:'conflict'};
    let draft:PartnerDraft|AgreementDraft;
    if(command.action==='draftPartner'){
     if(await tx.partnerByCode(command.code))return {status:'conflict'};
     draft={id:command.requestId,code:command.code,displayName:command.displayName,kind:command.kind,status:'DRAFT'};
     await tx.insertPartner(draft);
    }else{
     const partner=await tx.lockDraftPartner(command.partnerId);
     if(!partner||partner.id!==command.partnerId||partner.status!=='DRAFT')return {status:'conflict'};
     if(command.evidenceId&&!await tx.evidenceExists(command.evidenceId))return {status:'invalid'};
     const version=await tx.maxAgreementVersion(partner.id);
     if(!Number.isSafeInteger(version)||version<0||version>=2147483647)return {status:'conflict'};
     draft={id:command.requestId,partnerId:partner.id,version:version+1,channel:command.channel,state:'DRAFT',effectiveFrom:command.effectiveFrom,effectiveTo:command.effectiveTo,evidenceId:command.evidenceId,remunerationTerms:command.remunerationTerms,authorizedById:null,authorizedAt:null,quoteDistributionAllowed:false,referralAllowed:false,dataSharingAllowed:false,remunerationAllowed:false,approvedLandingUrl:null};
     await tx.insertAgreement(draft);
    }
    await tx.insertReceipt(command.requestId,{operatorId:tx.operatorId,digest,draft});
    return ready(draft);
   });
   return result??{status:'denied'};
  }catch{return {status:'unavailable'};}
 };
}
type InsuranceType='COMPULSORY_INSURANCE'|'VOLUNTARY_INSURANCE';
type OfficeChoice='UNKNOWN'|'EXISTING'|'NONE';
// These facts must come from the same server-side, current ownership-scoped
// read; never construct from browser payload or from a provider name.
export type OpportunityFacts=Readonly<{
 actorId:string;vehicleId:string;periodId:string;ownerAuthorized:boolean;currentPeriod:boolean;
 type:InsuranceType;asOf:string;officeLink:'PRESENT'|'ABSENT'|'UNRESOLVED';
 expiry:Readonly<{id:string;vehicleId:string;periodId:string;type:InsuranceType;expiresOn:string|null;state:'CURRENT'|'EXPIRING'|'EXPIRED'|'UNKNOWN'|'FUTURE';superseded:boolean}>|null;
 expiryAmbiguous:boolean;
}>;
export type OpportunityResult={status:'private_draft';draft:{actorId:string;vehicleId:string;periodId:string;type:InsuranceType;expiryId:string;officeChoice:'NONE'};stored:false;transmitted:false;revenueEligible:false}|{status:'denied'|'invalid'|'not_ready';reason:string};
export function preparePrivateOpportunity(facts:OpportunityFacts,payload:unknown):OpportunityResult{
 if(!facts.ownerAuthorized||!facts.currentPeriod||!validId(facts.actorId)||!validId(facts.vehicleId)||!validId(facts.periodId))return {status:'denied',reason:'OWNER_SCOPE_REQUIRED'};
 if(!record(payload)||!exact(payload,['vehicleId','periodId','type','expiryId','officeChoice','requestAssistance'])||payload.vehicleId!==facts.vehicleId||payload.periodId!==facts.periodId||payload.type!==facts.type||!validId(payload.expiryId)||!['UNKNOWN','EXISTING','NONE'].includes(String(payload.officeChoice))||typeof payload.requestAssistance!=='boolean')return {status:'invalid',reason:'INVALID_REQUEST'};
 const choice=payload.officeChoice as OfficeChoice;
 if(choice==='EXISTING')return {status:'not_ready',reason:'KEEP_EXISTING_OFFICE'};
 if(choice!=='NONE')return {status:'not_ready',reason:'OFFICE_UNKNOWN'};
 if(facts.officeLink!=='ABSENT')return {status:'not_ready',reason:'RECONCILE_OFFICE_RELATIONSHIP'};
 if(!payload.requestAssistance)return {status:'not_ready',reason:'OWNER_CHOICE_REQUIRED'};
 const e=facts.expiry;
 if(!e||facts.expiryAmbiguous||e.superseded||e.id!==payload.expiryId||e.vehicleId!==facts.vehicleId||e.periodId!==facts.periodId||e.type!==facts.type||!date(e.expiresOn)||!date(facts.asOf))return {status:'not_ready',reason:'VERIFY_CANONICAL_EXPIRY'};
 if(!((e.state==='EXPIRING'&&e.expiresOn>=facts.asOf)||(e.state==='EXPIRED'&&e.expiresOn<facts.asOf)))return {status:'not_ready',reason:'NO_VERIFIED_RENEWAL_NEED'};
 return {status:'private_draft',draft:{actorId:facts.actorId,vehicleId:facts.vehicleId,periodId:facts.periodId,type:facts.type,expiryId:e.id,officeChoice:'NONE'},stored:false,transmitted:false,revenueEligible:false};
}
