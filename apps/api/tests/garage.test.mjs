import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
const subject='00000000-0000-4000-8000-000000000011',sessionId='10000000-0000-4000-8000-000000000011',vehicleId='20000000-0000-4000-8000-000000000011';
test('garage HTTP identity, request validation and database admission',async()=>{
 let calls=0;let status='ready';
 const api=createApi({health:async()=>({status:'ready'}),personalGarage:async(s,ss,op,id,details)=>{calls++;assert.equal(s,subject);assert.equal(ss,sessionId);if(op==='create'){assert.equal(id,vehicleId);assert.deepEqual(details,{nickname:'Car'});}return status==='ready'?{status,garageId:null,selectedVehicleId:null,vehicles:[]}:{status};}},'fixture',{verify:async(h)=>h==='Bearer fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;const headers={Authorization:'Bearer fixture','Content-Type':'application/json'};
 try{
  assert.equal((await fetch(base+'/api/garage')).status,401);assert.equal(calls,0);
  assert.equal((await fetch(base+'/api/garage',{headers})).status,200);
  assert.equal((await fetch(base+'/api/garage/vehicles/create',{method:'POST',headers,body:JSON.stringify({vehicleId,details:{nickname:'Car'},accountId:'foreign'})})).status,400);
  assert.equal((await fetch(base+'/api/garage/vehicles/create',{method:'POST',headers,body:JSON.stringify({vehicleId,details:{nickname:'Car'}})})).status,200);
  status='denied';assert.equal((await fetch(base+'/api/garage',{headers})).status,403);
  status='unavailable';assert.equal((await fetch(base+'/api/garage',{headers})).status,503);
 }finally{await new Promise(r=>api.close(r));}
});
