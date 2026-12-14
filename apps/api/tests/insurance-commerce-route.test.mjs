import {test} from 'node:test';
import assert from 'node:assert/strict';
import {handleInsuranceCommerce} from '../dist/insurance-commerce-route.js';
const actor='10000000-0000-4000-8000-000000000001',session='20000000-0000-4000-8000-000000000001';
const identity={kind:'verified',subject:actor,sessionId:session,providers:['google']};
test('A18 route uses verified identity and native draft boundary, not body identity',async()=>{
 const payload={action:'list'};let calls=0;
 const r=await handleInsuranceCommerce('POST','Bearer test',{verify:async h=>{assert.equal(h,'Bearer test');return identity;},readBody:async()=>payload,native:async (u,s,p)=>{calls++;assert.equal(u,actor);assert.equal(s,session);assert.equal(p,payload);return {status:'ready',activationEnabled:false,partners:[],agreements:[]};}});
 assert.equal(calls,1);assert.equal(r.code,200);assert.equal(r.body.activationEnabled,false);
});
test('A18 route blocks bad method and invalid identity before native',async()=>{
 const fail=async()=>{throw Error('unexpected call');};
 for(const [method,kind,code] of [['GET','verified',405],['POST','unauthorized',401],['POST','unavailable',503]]){
  const r=await handleInsuranceCommerce(method,undefined,{verify:async()=>({kind}),readBody:fail,native:fail});assert.equal(r.code,code);
 }
});
test('A18 route maps native denial, invalid, conflict and unavailable without raw exception',async()=>{
 for(const [status,code] of [['denied',403],['invalid',400],['conflict',409],['unavailable',503]]){
  const r=await handleInsuranceCommerce('POST','Bearer test',{verify:async()=>identity,readBody:async()=>({action:'list'}),native:async()=>({status})});
  assert.equal(r.code,code);assert.equal(typeof r.body.error,'string');
 }
 const r=await handleInsuranceCommerce('POST','Bearer test',{verify:async()=>identity,readBody:async()=>({action:'list'}),native:async()=>{throw Error('private');}});assert.deepEqual(r,{code:503,body:{error:'insurance_draft_unavailable'}});
});
