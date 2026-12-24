import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
const subject='00000000-0000-4000-8000-000000000031',sessionId='10000000-0000-4000-8000-000000000031',vehicleId='20000000-0000-4000-8000-000000000031';
test('usage HTTP authenticates before storage and validates route/body',async()=>{
 let calls=0,status='ready';const gpsEstimate={status:'ready',baselineRecordId:'fixture-actual',baselineKm:120000,estimatedKm:120012,recordedDistanceKm:12,missingRounds:0,asOf:'2026-12-24T12:00:00Z'};
 const api=createApi({health:async()=>({status:'ready'}),personalUsage:async(s,ss,v,d)=>{calls++;assert.equal(s,subject);assert.equal(ss,sessionId);assert.equal(v,vehicleId);assert.ok(['list','fuel'].includes(d.action));return status==='ready'?{status,vehicleId,periodId:sessionId,odometer:[],estimates:[],energy:[],latestActual:{id:'fixture-actual',valueKm:120000},latestEstimate:null,gpsEstimate,metrics:null,replayed:false,historyLimit:100}:{status};}},'fixture',{verify:async(h)=>h==='Bearer fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const headers={Authorization:'Bearer fixture','Content-Type':'application/json'};
 const post=(path,details,extra={})=>fetch(base+path,{method:'POST',headers,body:JSON.stringify({vehicleId,details,...extra})});
 try{
  assert.equal((await fetch(base+'/api/usage/list',{method:'POST'})).status,401);assert.equal(calls,0);
  assert.equal((await fetch(base+'/api/usage/list',{headers})).status,405);
  assert.equal((await post('/api/usage/list',{action:'fuel'})).status,400);
  assert.equal((await post('/api/usage/record',{action:'fuel'},{accountId:'foreign'})).status,400);
  const read=await post('/api/usage/list',{action:'list'});assert.equal(read.status,200);const body=await read.json();assert.deepEqual(body.gpsEstimate,gpsEstimate);assert.equal(body.latestActual.valueKm,120000);
  assert.equal((await post('/api/usage/record',{action:'fuel',amount:'500'})).status,200);
  status='denied';assert.equal((await post('/api/usage/list',{action:'list'})).status,403);
  status='unavailable';assert.equal((await post('/api/usage/list',{action:'list'})).status,503);
 }finally{await new Promise(r=>api.close(r));}
});
