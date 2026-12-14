import test from 'node:test';
import assert from 'node:assert/strict';
import {createInsuranceDraftService,preparePrivateOpportunity} from '../dist/insurance-commerce.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const actor={subject:id(1),session:id(2)};
function fixture(){
 const partners=new Map(),agreements=new Map(),receipts=new Map();
 let live=true,operatorId=id(3),failReceipt=false;
 const repo={async withOwnerDraftTransaction(identity,work){
  if(!live||identity.subject!==actor.subject||identity.session!==actor.session)return null;
  const p=new Map(partners),a=new Map(agreements),r=new Map(receipts);
  const result=await work({operatorId,receipt:async k=>r.get(k)??null,partnerByCode:async c=>[...p.values()].find(v=>v.code===c)??null,lockDraftPartner:async k=>p.get(k)??null,maxAgreementVersion:async k=>Math.max(0,...[...a.values()].filter(v=>v.partnerId===k).map(v=>v.version)),evidenceExists:async k=>k===id(99),insertPartner:async v=>p.set(v.id,v),insertAgreement:async v=>a.set(v.id,v),insertReceipt:async(k,v)=>{if(failReceipt)throw Error('rollback fixture');r.set(k,v);}});
  for(const [dst,src] of [[partners,p],[agreements,a],[receipts,r]]){dst.clear();for(const [k,v] of src)dst.set(k,v);}
  return result;
 }};
 return {service:createInsuranceDraftService(repo),partners,agreements,receipts,revoke:()=>live=false,changeOperator:()=>operatorId=id(4),fail:()=>failReceipt=true};
}
const partner={action:'draftPartner',requestId:id(10),code:'FIXTURE_BROKER',displayName:'Synthetic office',kind:'BROKER'};
const agreement={action:'draftAgreement',requestId:id(11),partnerId:id(10),channel:'DRAFT_CHANNEL',effectiveFrom:'2027-01-01',effectiveTo:'2027-12-31',evidenceId:null,remunerationTerms:null};
test('draft partner and successive agreement versions use existing contract with all permissions off',async()=>{
 const f=fixture();const p=await f.service(actor,partner);assert.equal(p.status,'ready');assert.equal(p.draft.status,'DRAFT');
 const a=await f.service(actor,agreement);assert.equal(a.status,'ready');assert.equal(a.draft.version,1);
 for(const key of ['quoteDistributionAllowed','referralAllowed','dataSharingAllowed','remunerationAllowed'])assert.equal(a.draft[key],false);
 assert.equal(a.draft.authorizedById,null);assert.equal(a.draft.authorizedAt,null);assert.equal(a.draft.approvedLandingUrl,null);assert.equal(a.activationEnabled,false);
 assert.deepEqual(await f.service(actor,agreement),a);
 const next=await f.service(actor,{...agreement,requestId:id(12),evidenceId:id(99)});assert.equal(next.draft.version,2);
 assert.equal(f.partners.size,1);assert.equal(f.agreements.size,2);assert.equal(f.receipts.size,3);
});
test('reject activation, invalid evidence, duplicate code and altered replay',async()=>{
 const f=fixture();await f.service(actor,partner);
 assert.equal((await f.service(actor,{...partner,displayName:'Changed'})).status,'conflict');
 assert.equal((await f.service(actor,{...partner,requestId:id(13)})).status,'conflict');
 for(const p of [{...agreement,referralAllowed:true},{...agreement,action:'authorize'},{...agreement,effectiveTo:'2026-12-31'},{...agreement,evidenceId:id(98)}])assert.equal((await f.service(actor,p)).status,'invalid');
 assert.equal((await f.service(actor,{...agreement,partnerId:id(77)})).status,'conflict');
 assert.equal(f.agreements.size,0);
});
test('revoked/other session or changed operator cannot replay; failed atomic receipt rolls back draft',async()=>{
 const f=fixture();await f.service(actor,partner);
 assert.equal((await f.service({...actor,session:id(77)},agreement)).status,'denied');
 f.changeOperator();assert.equal((await f.service(actor,partner)).status,'conflict');
 f.fail();assert.equal((await f.service(actor,agreement)).status,'unavailable');assert.equal(f.agreements.size,0);assert.equal(f.receipts.size,1);
 f.revoke();assert.equal((await f.service(actor,partner)).status,'denied');
});
const type='VOLUNTARY_INSURANCE',vehicleId=id(20),periodId=id(21),expiryId=id(22);
const facts={actorId:id(1),vehicleId,periodId,ownerAuthorized:true,currentPeriod:true,type,asOf:'2026-12-14',officeLink:'ABSENT',expiry:{id:expiryId,vehicleId,periodId,type,expiresOn:'2026-12-21',state:'EXPIRING',superseded:false},expiryAmbiguous:false};
const request={vehicleId,periodId,type,expiryId,officeChoice:'NONE',requestAssistance:true};
test('owner-confirmed current need yields only a private unsaved draft, never revenue or transmission',()=>{
 const r=preparePrivateOpportunity(facts,request);
 assert.equal(r.status,'private_draft');assert.equal(r.stored,false);assert.equal(r.transmitted,false);assert.equal(r.revenueEligible,false);assert.equal(r.draft.expiryId,expiryId);
});
test('missing link is not confirmation, existing office and unresolved identity are protected',()=>{
 assert.equal(preparePrivateOpportunity(facts,{...request,officeChoice:'UNKNOWN'}).reason,'OFFICE_UNKNOWN');
 assert.equal(preparePrivateOpportunity(facts,{...request,officeChoice:'EXISTING'}).reason,'KEEP_EXISTING_OFFICE');
 for(const officeLink of ['PRESENT','UNRESOLVED'])assert.equal(preparePrivateOpportunity({...facts,officeLink},request).reason,'RECONCILE_OFFICE_RELATIONSHIP');
 assert.equal(preparePrivateOpportunity(facts,{...request,requestAssistance:false}).reason,'OWNER_CHOICE_REQUIRED');
});
test('deny stale owner or cross-period requests and reject superseded/conflicting or non-due expiry',()=>{
 for(const scope of [{ownerAuthorized:false},{currentPeriod:false}])assert.equal(preparePrivateOpportunity({...facts,...scope},request).status,'denied');
 for(const p of [{periodId:id(55)},{type:'COMPULSORY_INSURANCE'},{contact:'private'}])assert.equal(preparePrivateOpportunity(facts,{...request,...p}).status,'invalid');
 for(const e of [null,{...facts.expiry,superseded:true},{...facts.expiry,expiresOn:null},{...facts.expiry,periodId:id(44)}])assert.equal(preparePrivateOpportunity({...facts,expiry:e},request).reason,'VERIFY_CANONICAL_EXPIRY');
 assert.equal(preparePrivateOpportunity({...facts,expiryAmbiguous:true},request).reason,'VERIFY_CANONICAL_EXPIRY');
 assert.equal(preparePrivateOpportunity({...facts,expiry:{...facts.expiry,state:'CURRENT'}},request).reason,'NO_VERIFIED_RENEWAL_NEED');
});
