import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createB05Store,handleB05} from '../dist/b05-cost-route.js';
const id='00000000-0000-0000-0000-000000000001', other='00000000-0000-0000-0000-000000000002';
test('cost read is disabled by default, checks identity, and redacts underlying evidence',async()=>{
 const from='2026-12-18T12:00:00.000Z',to='2026-12-18T12:20:00.000Z';
 let calls=0, enabled=false;
 const store=createB05Store(async(_sql,args)=>{
  calls++;
  assert.deepEqual(args,[other,id,id,from,to]);
  const cash=[{currency:'THB',entryCount:2,minorUnits:150000}];
  return {rows:[{result:{status:'ready',scope:{garageId:'g',vehicleId:'v',periodId:'p',fromMs:Date.parse(from),toMs:Date.parse(to)},
   cash,expenseKinds:[],verifiedMeters:25000,points:[{id:'private',sourceId:'phone',sessionId:'s',occurredAtMs:Date.parse(from)+1000,
    latitude:13.123456,longitude:100.123456,accuracyMeters:10}]}}]};
 });
 const server=createServer((req,res)=>{void handleB05(req,res,{verify:async h=>h?{kind:'verified',subject:other,sessionId:id}:{kind:'unauthorized'}},
 enabled?store:undefined,async body=>{const c=[];for await(const x of body)c.push(x);return JSON.parse(Buffer.concat(c).toString());});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try {
  const url='http://127.0.0.1:'+server.address().port+'/api/b05/vehicle-cost';
  const post=(extra={},headers={Authorization:'Bearer fixture'})=>fetch(url,{method:'POST',headers,body:JSON.stringify({assignmentId:id,from,to,...extra})});
  assert.equal((await post()).status,404);enabled=true;
  assert.equal((await post({},{})).status,401);
  assert.equal((await post({vehicleId:other})).status,400);assert.equal(calls,0);
  const res=await post();assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'private, no-store');
  const r=await res.json();assert.deepEqual(r.costPerKm,[{currency:'THB',minorUnitsPerKm:6000,basis:'verified_odometer'}]);
  assert.equal('points' in r,false);assert.equal('scope' in r,false);assert.equal(JSON.stringify(r).includes('private'),false);
 }finally{server.close();await once(server,'close');}
});