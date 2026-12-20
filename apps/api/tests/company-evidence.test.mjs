import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createHandoffOwnerStore,parseHandoffOwner} from '../dist/vehicle-handoff-owner.js';
const id=n=>'00000000-0000-4000-8000-00000000000'+n;
const [subject,session,vehicleId,periodId,jobId]=[1,2,3,4,5].map(id);
const queue={action:'work-queue',companyEvidence:true};
test('M55 company marker is restricted and cannot initiate personal accountant invitations',()=>{
 assert.deepEqual(parseHandoffOwner(queue),queue);
 assert.equal(parseHandoffOwner({...queue,companyEvidence:false}),null);
 assert.equal(parseHandoffOwner({action:'account-request',token:jobId,companyEvidence:true}),null);
 assert.equal(parseHandoffOwner({action:'photo-list',vehicleId,periodId,companyEvidence:true}),null);
});
test('company evidence is closed by default, cannot escape the personal pilot, and selects only company SQL',async()=>{
 const calls=[];
 const q=async(sql,args)=>{calls.push({sql,args});return {rows:[{result:{status:'ready'}}]};};
 for(const store of [createHandoffOwnerStore(q,true),createHandoffOwnerStore(q,true,null,true),createHandoffOwnerStore(q,true,{vehicleId,periodId,subjects:new Set([subject]),until:Date.now()+10000},true)]){
  assert.equal((await store(subject,session,queue)).status,'disabled');
 }
 assert.equal(calls.length,0);
 const company=createHandoffOwnerStore(q,true,undefined,true);
 await company(subject,session,queue);
 await company(subject,session,{action:'photo-confirm',companyEvidence:true,vehicleId,periodId,jobId,entry:{amount:'10'}});
 await company(subject,session,{action:'work-queue'});
 assert.match(calls[0].sql,/company_handoff_queue/);
 assert.match(calls[1].sql,/company_handoff_confirm/);
 assert.match(calls[2].sql,/vehicle_handoff_queue/);
 assert.equal(calls.length,3);
});
