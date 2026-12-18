import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createB07FleetStore,handleB07Fleet} from '../dist/b07-fleet-route.js';
const id=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
test('owner fleet page ranks attention and preserves ambiguous assignment without exposing raw data',async()=>{
 const now=Date.parse('2026-12-18T10:00:00.000Z'),at=new Date(now).toISOString();
 const raw={status:'ready',serverNow:at,mode:'free',visible:{status:'ready',authority:'active',serverNow:at,cadenceSeconds:300,
  points:[{id:id(9),latitude:13.234567,longitude:100.45678,accuracyMeters:10,occurredAt:at,receivedAt:at}]},
  cases:[{key:id(8),state:'open',observedAtMs:now-1000,validUntilMs:now+30000}]};
 let enabled=false,calls=0;
 const store=createB07FleetStore(async(_sql,args)=>{
  calls++;assert.deepEqual(args,[id(1),id(2),id(3),null]);
  return {rows:[{result:{status:'ready',items:[{vehicleId:id(4),label:'unassigned',assignmentState:'none'},
    {vehicleId:id(5),label:'ambiguous',assignmentState:'ambiguous',snapshot:raw},
    {vehicleId:id(6),label:'attention',assignmentState:'one',snapshot:raw}],next:null}}]};
 });
 const identity={verify:async h=>h?{kind:'verified',subject:id(1),sessionId:id(2)}:{kind:'unauthorized'}};
 const server=createServer((req,res)=>{void handleB07Fleet(req,res,identity,enabled?store:undefined,async incoming=>{
  const c=[];for await(const x of incoming)c.push(x);return JSON.parse(Buffer.concat(c).toString());});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try{
  const url='http://127.0.0.1:'+server.address().port+'/api/b07/owner-fleet-answer';
  const post=(b={organizationId:id(3),after:null},headers={Authorization:'Bearer fixture'})=>fetch(url,{method:'POST',headers,body:JSON.stringify(b)});
  assert.equal((await post()).status,404);enabled=true;assert.equal((await post(undefined,{})).status,401);
  assert.equal((await post({organizationId:id(3),after:null,assignmentId:id(9)})).status,400);
  const result=await post();assert.equal(result.status,200);assert.equal(result.headers.get('cache-control'),'private, no-store');
  const data=await result.json();assert.equal(data.items[0].vehicleId,id(6));assert.equal(data.items[0].operational,'attention');
  assert.equal(data.items.find(v=>v.vehicleId===id(5)).operational,'unknown');
  assert.equal(JSON.stringify(data).includes('13.234567'),false);assert.equal(JSON.stringify(data).includes(id(8)),false);assert.equal(calls,1);
 }finally{server.close();await once(server,'close');}
});