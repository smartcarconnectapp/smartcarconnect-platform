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

test('accountant routes never call the existing driving or owner-permission functions',async()=>{
 const token=id(6), calls=[];
 const store=createHandoffOwnerStore(async(sql,args)=>{
  assert.match(sql,/scc\.vehicle_accountant_invite\(/);calls.push(args);
  return {rows:[{result:args[2]==='request'?{status:'ready',state:'pending',hidden:'private'}:{status:'ready'}}]};
 });
 const server=createServer((req,res)=>{void handleHandoffOwner(req,res,
  {verify:async()=>({kind:'verified',subject,sessionId})},store,async incoming=>{const parts=[];for await(const v of incoming)parts.push(v);return JSON.parse(Buffer.concat(parts));});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const post=body=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/evidence-permissions',
  {method:'POST',body:JSON.stringify(body)});
 try{
  const request=await post({action:'account-request',token});
  assert.equal(request.status,200);
  assert.deepEqual(await request.json(),{status:'ready',state:'pending'});
  assert.equal((await post({action:'account-request',token,vehicleId})).status,400);
  assert.equal((await post({action:'account-approve',vehicleId,periodId,requestId})).status,200);
  for(const unsafe of ['DRIVE','CAPTURE_SUBMIT'])assert.equal((await post({action:'account-access-set',vehicleId,periodId,requestId,
   capabilities:['CAPTURE_REVIEW','ACCOUNTING_CONFIRM',unsafe]})).status,400);
  assert.deepEqual(calls,[[subject,sessionId,'request',null,null,token,null],
   [subject,sessionId,'approve',vehicleId,periodId,requestId,null]]);
 }finally{server.close();await once(server,'close');}
});

test('work queue uses session scope and returns only whitelisted metadata',async()=>{
 const calls=[];
 const store=createHandoffOwnerStore(async(sql,args)=>{
  assert.match(sql,/scc\.vehicle_handoff_queue\(/);calls.push(args);
  return {rows:[{result:{status:'ready',vehicles:[{vehicleId,periodId,label:'Test car',canReview:true,canSubmit:false,plate:'private',jobs:[
   {jobId:requestId,eventType:'TIRES',state:'PENDING',createdAt:'2026-12-20T10:00:00Z',odometerPhotos:1,billPhotos:2,objectKey:'private'}
  ]}]}}]};
 });
 const server=createServer((req,res)=>{void handleHandoffOwner(req,res,
  {verify:async value=>value==='Bearer test'?{kind:'verified',subject,sessionId}:{kind:'unauthorized'}},store,
  async incoming=>{const parts=[];for await(const v of incoming)parts.push(v);return JSON.parse(Buffer.concat(parts));});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const post=(body,authorized=true)=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/evidence-permissions',
  {method:'POST',headers:authorized?{Authorization:'Bearer test'}:{},body:JSON.stringify(body)});
 try{
  assert.equal((await post({action:'work-queue'},false)).status,401);
  assert.equal((await post({action:'work-queue',vehicleId})).status,400);
  assert.equal((await post({action:'work-queue',after:'not-a-uuid'})).status,400);
  const res=await post({action:'work-queue'});
  assert.equal(res.status,200);
  assert.equal(res.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(await res.json(),{status:'ready',next:null,vehicles:[{vehicleId,periodId,label:'Test car',canReview:true,canSubmit:false,
   jobs:[{jobId:requestId,eventType:'TIRES',state:'PENDING',createdAt:'2026-12-20T10:00:00Z',odometerPhotos:1,billPhotos:2}]}]});
  assert.deepEqual(calls,[[subject,sessionId,null]]);
 }finally{server.close();await once(server,'close');}
});
