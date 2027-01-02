import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createApi} from '../dist/server.js';
import {createAccountRightsService} from '../dist/account-rights-route.js';
const requestId=randomUUID(),subject=randomUUID(),sessionId=randomUUID(),periodId=randomUUID();
test('vehicle decision entry point: only verified session may save an intention, never execute one',async t=>{
 const calls=[];
 const service=createAccountRightsService({query:async(sql,args)=>{
  calls.push(args);
  return {rows:[{result:{status:'review',transferred:0,unresolved:0,historyReview:true,retentionReviewRequired:true,completed:false,executionAllowed:false,vehicles:[
   {periodId,kind:'PERSONAL',awaitingAcceptance:false,label:'Test vehicle',choice:args[4],revision:args[4]?1:0,private:'excluded'}]}}]};
 }},true);
 const verify=async x=>x==='Bearer fixture'?{kind:'verified',subject,sessionId,providers:[]}:{kind:'unauthorized'};
 const api=createApi({health:async()=>({status:'ready'}),accountRights:service},'isolated',{verify,config:()=>null});
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 t.after(()=>new Promise(resolve=>api.close(resolve)));
 const send=(payload,token='Bearer fixture')=>fetch('http://127.0.0.1:'+api.address().port+'/api/identity/requests/vehicles',
  {method:'POST',headers:{Authorization:token,'Content-Type':'application/json'},body:JSON.stringify(payload)});
 assert.equal((await send({requestId},'Bearer denied')).status,401);
 assert.equal((await send({requestId,subject})).status,400);
 assert.equal((await send({requestId,periodId,revision:0,choice:'execute'})).status,400);
 assert.equal(calls.length,0);
 const r=await send({requestId,periodId,revision:0,choice:'stop_recording'});
 assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
 const body=await r.json();
 assert.equal(body.completed,false);assert.equal(body.executionAllowed,false);
 assert.equal(body.vehicles[0].choice,'stop_recording');assert(!('private' in body.vehicles[0]));
 assert.deepEqual(calls,[[subject,sessionId,requestId,periodId,'stop_recording',0]]);
});