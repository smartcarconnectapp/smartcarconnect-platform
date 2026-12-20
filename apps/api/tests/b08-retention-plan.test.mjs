import assert from 'node:assert/strict';
import {test} from 'node:test';
import {planGpsRetention} from '../dist/b08-retention-plan.js';
const approval={garageId:'g',periodId:'p',kind:'archive_then_review',authorizedAtMs:1,endsAtMs:2000,approvedByOwner:true,policyVersion:'v1',currentPolicyVersion:'v1'};
const rows=[
 {id:'old',garageId:'g',ownershipPeriodId:'p',occurredAtMs:100,expiresAtMs:500,hold:false},
 {id:'hold',garageId:'g',ownershipPeriodId:'p',occurredAtMs:100,expiresAtMs:500,hold:true},
 {id:'fresh',garageId:'g',ownershipPeriodId:'p',occurredAtMs:975,expiresAtMs:1200,hold:false}];
const input={garageId:'g',periodId:'p',nowMs:1000,retentionMs:100,observations:rows,approval};
test('retention fails closed on foreign, duplicate, stale-policy or missing-approval input',()=>{
 assert.equal(planGpsRetention({...input,observations:[{...rows[0],garageId:'other'}]}).status,'blocked');
 assert.equal(planGpsRetention({...input,observations:[rows[0],rows[0]]}).status,'blocked');
 assert.equal(planGpsRetention({...input,approval:{...approval,currentPolicyVersion:'v2'}}).status,'blocked');
 assert.equal(planGpsRetention({...input,approval:null}).status,'blocked');
});
test('archiving needs exact verified manifest; even then planning never permits deletion',()=>{
 const archive={garageId:'g',periodId:'p',policyVersion:'v1',verifiedIntegrity:true,rowIds:['old']};
 assert.equal(planGpsRetention(input).status,'archive_not_verified');
 assert.equal(planGpsRetention({...input,archive:{...archive,rowIds:['old','hold']}}).status,'archive_not_verified');
 assert.deepEqual(planGpsRetention({...input,archive}),{status:'awaiting_separate_mutation_authorization',candidateIds:['old'],deletionEnabled:false});
 assert.equal(planGpsRetention({...input,approval:{...approval,kind:'purge_review'}}).deletionEnabled,false);
});