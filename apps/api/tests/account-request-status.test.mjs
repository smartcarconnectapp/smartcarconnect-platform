import test from 'node:test';
import assert from 'node:assert/strict';
import {createAccountRequestStatus,handleAccountRequestStatus,createAccountRequestCancel,handleAccountRequestCancel} from '../dist/account-request-status.js';
const subject='00000000-0000-4000-8000-000000000001',session='10000000-0000-4000-8000-000000000001',id='20000000-0000-4000-8000-000000000001';
const row={id,state:'PENDING',requestedAt:'2026-12-14T00:00:00Z',completedAt:null,privatePayload:'must not escape'};
const data={status:'ready',exports:[row],deletions:[],moreExports:false,moreDeletions:false,privatePayload:'must not escape'};
test('uses only verified subject/session and projects allowed request fields',async()=>{
 let calls=0;
 const read=createAccountRequestStatus({query:async(sql,params)=>{calls++;assert.equal(sql,'SELECT scc.a19_account_request_status($1::uuid,$2::uuid) AS result');assert.deepEqual(params,[subject,session]);return {rows:[{result:data}]};}});
 const res=await handleAccountRequestStatus('GET','Bearer fixture',{verify:async()=>({kind:'verified',subject,sessionId:session,providers:['google']}),read});
 assert.equal(res.code,200);assert.equal(calls,1);assert.equal(res.body.exports[0].state,'PENDING');assert.equal('privatePayload' in res.body,false);assert.equal('privatePayload' in res.body.exports[0],false);
});
test('denies unauthenticated and non-read operations without database access',async()=>{
 const dep={verify:async()=>({kind:'unauthorized'}),read:async()=>{throw Error('unexpected');}};
 assert.equal((await handleAccountRequestStatus('GET',undefined,dep)).code,401);
 assert.equal((await handleAccountRequestStatus('POST',undefined,dep)).code,405);
});
test('rejects malformed state, duplicate rows and database errors',async()=>{
 for(const r of [{...data,exports:[{...row,state:'DONE'}]},{...data,exports:[row,row]},null]){
  const read=createAccountRequestStatus({query:async()=>({rows:[{result:r}]})});
  assert.equal((await read(subject,session)).status,'unavailable');
 }
 const read=createAccountRequestStatus({query:async()=>{throw Error('fixture');}});
 assert.equal((await read(subject,session)).status,'unavailable');
});

test('withdraws only the exact verified pending request, projects safe result',async()=>{
 const cancel=createAccountRequestCancel({query:async(sql,params)=>{assert.match(sql,/a19_account_request_cancel/);assert.deepEqual(params,[subject,session,'delete',id]);return {rows:[{result:{status:'cancelled',requestId:id,privatePayload:'hidden'}}]};}});
 const dep={verify:async()=>({kind:'verified',subject,sessionId:session,providers:['google']}),readBody:async()=>({kind:'delete',requestId:id}),cancel};
 assert.deepEqual(await handleAccountRequestCancel('POST','Bearer fixture',dep),{code:200,body:{status:'cancelled',requestId:id}});
 assert.equal((await handleAccountRequestCancel('POST','Bearer fixture',{...dep,readBody:async()=>({kind:'delete',requestId:id,userId:subject})})).code,400);
 assert.equal((await handleAccountRequestCancel('POST',undefined,{...dep,verify:async()=>({kind:'unauthorized'})})).code,401);
 assert.equal((await handleAccountRequestCancel('POST','Bearer fixture',{...dep,cancel:async()=>({status:'conflict'})})).code,409);
 assert.equal((await handleAccountRequestCancel('POST','Bearer fixture',{...dep,cancel:async()=>({status:'denied'})})).code,403);
});
