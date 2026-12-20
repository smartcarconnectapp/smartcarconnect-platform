import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createB07Store,handleB07} from '../dist/b07-answer-route.js';
const id='00000000-0000-0000-0000-000000000001';
test('owner summary is closed by default and never serializes coordinates or private keys',async()=>{
 const now=Date.parse('2026-12-18T13:00:00Z'),iso=t=>new Date(t).toISOString();
 let enabled=false,calls=0;
 const store=createB07Store(async(sql,args)=>{
  calls++;assert.match(sql,/b07_owner_answer/);assert.deepEqual(args,[id,id,id]);
  return {rows:[{result:{status:'ready',serverNow:iso(now),mode:'free',cases:[{key:id,state:'open',observedAtMs:now-10000,validUntilMs:now+30000}],visible:{
   status:'ready',authority:'active',serverNow:iso(now),cadenceSeconds:300,points:[{id,latitude:13.123456,longitude:100.123456,
    accuracyMeters:8,occurredAt:iso(now-1000),receivedAt:iso(now-500)}]}}}]};
 });
 const identity={verify:async h=>h?{kind:'verified',subject:id,sessionId:id}:{kind:'unauthorized'}};
 const server=createServer((req,res)=>{void handleB07(req,res,identity,enabled?store:undefined,async incoming=>{
  const chunks=[];for await(const c of incoming)chunks.push(c);return JSON.parse(Buffer.concat(chunks).toString());});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try{
  const url='http://127.0.0.1:'+server.address().port+'/api/b07/owner-answer';
  const post=(b={assignmentId:id},headers={Authorization:'Bearer fixture'})=>fetch(url,{method:'POST',headers,body:JSON.stringify(b)});
  assert.equal((await post()).status,404);enabled=true;assert.equal((await post(undefined,{})).status,401);
  assert.equal((await post({assignmentId:id,ownerId:id})).status,400);
  const r=await post();assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'private, no-store');
  const data=await r.json();assert.equal(data.operational,'attention');assert.equal(data.source,'phone_only');
  assert.equal('key' in data.attention[0],false);assert.equal(JSON.stringify(data).includes('13.123456'),false);
  assert.equal(calls,1);
 }finally{server.close();await once(server,'close');}
});