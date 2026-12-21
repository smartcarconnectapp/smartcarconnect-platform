import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {once} from 'node:events';
import {handleOwnerPositionHistory} from '../dist/owner-position-history.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'PERSONAL',vehicleId:id(1),periodId:id(2),scopeId:id(3)};
const p={latitude:15,longitude:100,accuracyMeters:40,occurredAt:'2026-12-21T04:00:00.000Z',receivedAt:'2026-12-21T04:00:01.000Z',segmentStart:true,credential:'must never serialize'};
test('owner history gate, exact session and scope, projection, and no-store',async t=>{
 let count=0, result={status:'ready',scope,points:[p]},active=true;
 const identity={verify:async a=>a==='Bearer owner-fixture'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
 const store=async(a,b,c)=>{count++;assert.deepEqual([a,b,c],[id(4),id(5),scope]);return result};
 const read=async req=>{let raw='';for await(const b of req)raw+=b;return JSON.parse(raw);};
 const server=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,identity,active?store:undefined,read));
 server.listen(0,'127.0.0.1');await once(server,'listening');t.after(()=>server.close());
 const post=(body,auth='Bearer owner-fixture')=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history',
  {method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(body)});
 active=false;assert.equal((await post(scope)).status,404);active=true;
 assert.equal((await post(scope,'Bearer outsider')).status,401);
 assert.equal((await post({...scope,limit:300})).status,400);
 assert.equal(count,0);
 const response=await post(scope);
 assert.equal(response.headers.get('cache-control'),'private, no-store');
 assert.equal(response.status,200);
 const {credential,...clean}=p;
 assert.deepEqual((await response.json()).points,[clean]);
 result={status:'denied'};assert.equal((await post(scope)).status,403);
 result={status:'ready',scope:{...scope,scopeId:id(8)},points:[p]};assert.equal((await post(scope)).status,503);
 result={status:'ready',scope,points:[{...p,latitude:92}]};assert.equal((await post(scope)).status,503);
 result={status:'ready',scope,points:new Array(101).fill(p)};assert.equal((await post(scope)).status,503);
});

test('road estimate routes only the authorized stored points, never across gaps or stops',async t=>{
 const make=(m,lat,segmentStart=false,accuracyMeters=18)=>({...p,latitude:lat,segmentStart,accuracyMeters,
  occurredAt:new Date(Date.parse(p.occurredAt)+m*60000).toISOString(),
  receivedAt:new Date(Date.parse(p.receivedAt)+m*60000).toISOString()});
 const points=[make(0,15,true),make(5,15),make(10,15.01),make(25,15.02),make(30,15.03),make(35,15.04,true),make(40,15.05),make(45,15.06,false,150)];
 let enabled=true,authorized=true;const calls=[];
 const identity={verify:async a=>a==='Bearer owner-fixture'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
 const store=async()=>authorized?{status:'ready',scope,points}:{status:'denied'};
 const read=async req=>{let raw='';for await(const b of req)raw+=b;return JSON.parse(raw);};
 const server=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,identity,store,read,enabled?async anchors=>{
  calls.push(anchors);return anchors[0][0]===15.02?null:[anchors[0],[anchors[0][0],100.01],...anchors.slice(1)];
 }:undefined));
 server.listen(0,'127.0.0.1');await once(server,'listening');t.after(()=>server.close());
 const post=(body=scope,auth='Bearer owner-fixture',suffix='-road-estimate')=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history'+suffix,{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(body)});
 enabled=false;assert.equal((await post()).status,404);enabled=true;
 assert.equal((await post(scope,'Bearer outsider')).status,401);
 authorized=false;assert.equal((await post()).status,403);authorized=true;
 assert.equal((await post({...scope,points})).status,400);
 assert.equal((await post(scope,'Bearer owner-fixture','')).status,200);
 assert.deepEqual(calls,[]);
 const response=await post();
 assert.equal(response.status,200);
 assert.equal(response.headers.get('cache-control'),'private, no-store');
 assert.deepEqual(calls,[[[15,100],[15.01,100]],[[15.02,100],[15.03,100]],[[15.04,100],[15.05,100]]]);
 assert.deepEqual(await response.json(),{status:'ready',scope,lines:[[[15,100],[15,100.01],[15.01,100]],[[15.04,100],[15.04,100.01],[15.05,100]]],partial:true});
});
