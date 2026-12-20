import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createHandoffOwnerStore,handleHandoffOwner} from '../dist/vehicle-handoff-owner.js';
const id=n=>'00000000-0000-0000-0000-00000000000'+n;
const [vehicleId,periodId,requestId,subject,sessionId]=[1,2,3,4,5].map(id);
test('owner permissions are disabled by default, require identity, and only accept explicit capabilities',async()=>{
 const calls=[];let enabled=false;
 const store=createHandoffOwnerStore(async(sql,args)=>{
  assert.match(sql,/vehicle_handoff_owner_action/);calls.push(args);
  return {rows:[{result:{status:'ready',capabilities:['CAPTURE_SUBMIT'],hidden:'private'}}]};
 });
 const server=createServer((req,res)=>{void handleHandoffOwner(req,res,
  {verify:async value=>value==='Bearer test'?{kind:'verified',subject,sessionId}:{kind:'unauthorized'}},
  enabled?store:undefined,async incoming=>{const parts=[];for await(const v of incoming)parts.push(v);return JSON.parse(Buffer.concat(parts));});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const post=(extra,authorized=true)=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/evidence-permissions',
  {method:'POST',headers:authorized?{Authorization:'Bearer test'}:{},body:JSON.stringify({vehicleId,periodId,requestId,...extra})});
 try{
  assert.equal((await post({action:'member-read'})).status,404);enabled=true;
  assert.equal((await post({action:'member-read'},false)).status,401);
  for(const capabilities of [['DRIVE'],['CAPTURE_SUBMIT','CAPTURE_SUBMIT'],['ACCOUNTING_CONFIRM']])
   assert.equal((await post({action:'member-set',capabilities})).status,400);
  assert.equal((await post({action:'member-read',memberId:id(9)})).status,400);
  const result=await post({action:'member-read'});
  assert.equal(result.status,200);
  assert.equal(result.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(await result.json(),{status:'ready',capabilities:['CAPTURE_SUBMIT']});
  assert.equal((await post({action:'member-set',capabilities:[]})).status,200);
  assert.deepEqual(calls,[[subject,sessionId,vehicleId,periodId,'member-read',requestId,null,null],
   [subject,sessionId,vehicleId,periodId,'member-set',requestId,[],null]]);
 }finally{server.close();await once(server,'close');}
});
