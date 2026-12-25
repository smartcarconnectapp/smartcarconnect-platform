import test from 'node:test';
import assert from 'node:assert/strict';
import {createAccountRightsPreparation,handleAccountRightsPreparation,createAccountVehicleRightsPreparation} from '../dist/account-rights-preparation.js';
const subject='00000000-0000-4000-8000-000000000191',session='10000000-0000-4000-8000-000000000191',requestId='20000000-0000-4000-8000-000000000191';
const data={profile:{displayName:'Fixture',locale:'th-TH',createdAt:'2026-12-14T00:00:00Z',authSubject:'excluded'},preferences:[],notifications:[],consents:[],savedCategories:[],savedItems:[],exportRequests:[],deletionRequests:[],thirdParty:'excluded'};
const truncated=Object.fromEntries(['notifications','consents','savedCategories','savedItems','exportRequests','deletionRequests'].map(k=>[k,false]));
const exportResult={status:'prepared',kind:'export',requestId,completeness:'PARTIAL',released:false,completed:false,data,truncated};
const dependencies=Object.fromEntries(['ownership','sharedAccess','fleet','canonicalHistory','transfer','evidence','operatorSupport','serviceRelationships','consentAudit','privateSettings'].map(k=>[k,true]));
const deleteResult={status:'prepared',kind:'delete',requestId,dependencies,reviewRequired:true,executionAllowed:false,completed:false};
function reader(result){return createAccountRightsPreparation({query:async(sql,params)=>{assert.match(sql,/a19_account_rights_prepare/);assert.equal(params[0],subject);assert.equal(params[1],session);assert.equal(params[3],requestId);return {rows:[{result}]};}});}
test('partial account preparation uses only verified identity and allowlisted fields',async()=>{
 const r=await handleAccountRightsPreparation('POST','Bearer fixture',{verify:async()=>({kind:'verified',subject,sessionId:session,providers:['google']}),readBody:async()=>({kind:'export',requestId}),prepare:reader(exportResult)});
 assert.equal(r.code,200);assert.equal(r.body.completeness,'PARTIAL');assert.equal(r.body.completed,false);assert.equal(r.body.released,false);assert.equal('data' in r.body,false);
 const internal=await reader(exportResult)(subject,session,'export',requestId);assert.equal('authSubject' in internal.data.profile,false);assert.equal('thirdParty' in internal.data,false);
});
test('deletion preparation cannot authorize deletion, even with no dependency',async()=>{
 const r=await reader(deleteResult)(subject,session,'delete',requestId);assert.equal(r.executionAllowed,false);assert.equal(r.reviewRequired,true);
 for(const bad of [{...deleteResult,executionAllowed:true},{...deleteResult,completed:true},{...deleteResult,dependencies:{}}])assert.equal((await reader(bad)(subject,session,'delete',requestId)).status,'unavailable');
});
test('rejects completed or oversized export and foreign payload fields',async()=>{
 for(const bad of [{...exportResult,completed:true},{...exportResult,completeness:'COMPLETE'},{...exportResult,data:{...data,consents:Array(101).fill({})}}])assert.equal((await reader(bad)(subject,session,'export',requestId)).status,'unavailable');
 const dep={verify:async()=>({kind:'verified',subject,sessionId:session,providers:['google']}),readBody:async()=>({kind:'export',requestId,userId:subject}),prepare:async()=>{throw Error('unexpected');}};
 assert.equal((await handleAccountRightsPreparation('POST',undefined,dep)).code,400);
 assert.equal((await handleAccountRightsPreparation('POST',undefined,{...dep,verify:async()=>({kind:'unauthorized'})})).code,401);
});

test('internal vehicle preparation reuses canonical scoped history without raw fields',async()=>{
 const periodId='30000000-0000-4000-8000-000000000191';
 const row={id:requestId,kind:'odometer',when:'2026-12-14T00:00:00Z',detail:'',km:100,amount:null,currency:null,superseded:false,privateActor:'excluded'};
 const base={status:'prepared',requestId,completeness:'PARTIAL',released:false,completed:false,history:{status:'ready',periodId,rows:[row]}};
 const prep=result=>createAccountVehicleRightsPreparation({query:async(sql,params)=>{assert.match(sql,/a19_account_vehicle_rights_prepare/);assert.deepEqual(params,[subject,session,requestId,periodId]);return {rows:[{result}]};}});
 const r=await prep(base)(subject,session,requestId,periodId);assert.equal(r.status,'prepared');assert.equal(r.history.rows[0].km,100);assert.equal('privateActor' in r.history.rows[0],false);
 assert.equal((await prep({...base,history:{...base.history,periodId:requestId}})(subject,session,requestId,periodId)).status,'unavailable');
});

const reviewScope={deviceLink:true,personalGps:true,vehicleGps:true,retainedEndpoint:true,gpsMileage:false,vehiclePolicies:true,notifications:true,providerAndDriverLinks:false,localDeviceReviewRequired:true,operatorReviewRequired:true,inventoryComplete:false};
test('M102 extends scope without exposing raw data or claiming completion',async()=>{
 const result={...exportResult,reviewScope:{...reviewScope,endpoint:'private',coordinates:[1,2]}};
 const r=await handleAccountRightsPreparation('POST','Bearer fixture',{verify:async()=>({kind:'verified',subject,sessionId:session,providers:['google']}),readBody:async()=>({kind:'export',requestId}),prepare:reader(result)});
 assert.equal(r.code,200);assert.deepEqual(r.body.reviewScope,reviewScope);assert.equal(r.body.completed,false);assert.equal(r.body.released,false);assert.equal('data' in r.body,false);
 const d=await reader({...deleteResult,reviewScope})(subject,session,'delete',requestId);assert.equal(d.executionAllowed,false);assert.deepEqual(d.reviewScope,reviewScope);
 for(const malformed of [{...reviewScope,inventoryComplete:true},{...reviewScope,localDeviceReviewRequired:false},{...reviewScope,deviceLink:'yes'}])assert.equal((await reader({...exportResult,reviewScope:malformed})(subject,session,'export',requestId)).status,'unavailable');
});
test('compatibility fallback is partial only on absent/closed function, never on denied session',async()=>{
 for(const code of ['42883','42501']){let calls=0;const p=createAccountRightsPreparation({query:async(sql)=>{calls++;if(calls===1){assert.match(sql,/review_v1/);throw Object.assign(Error('fixture'),{code});}assert.doesNotMatch(sql,/review_v1/);return {rows:[{result:exportResult}]};}});const r=await p(subject,session,'export',requestId);assert.equal(calls,2);assert.equal(r.status,'prepared');assert.equal(r.completeness,'PARTIAL');assert.equal(r.reviewScope,undefined);}
 let calls=0;const p=createAccountRightsPreparation({query:async()=>{calls++;return {rows:[{result:{status:'denied'}}]};}});assert.equal((await p(subject,session,'export',requestId)).status,'denied');assert.equal(calls,1);
});