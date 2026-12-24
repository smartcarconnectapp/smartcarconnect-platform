import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {once} from 'node:events';
import {handleOwnerPositionHistory} from '../dist/owner-position-history.js';
import {handleEdgeArchive} from '../dist/edge-archive-history.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'PERSONAL',vehicleId:id(1),periodId:id(2),scopeId:id(3)};
const identity={verify:async a=>a==='Bearer owner-fixture'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
const read=async req=>{let raw='';for await(const b of req)raw+=b;return JSON.parse(raw);};
const key='a'.repeat(64),snap='2026-12-24T08:00:00.000Z';
test('edge history owner session pages and response projection',async t=>{
 const store=async()=>assert.fail('legacy store invoked');
 let calls=0;
 store.edgePage=async(a,b,s,p)=>{calls++;assert.deepEqual([a,b,s],[id(4),id(5),scope]);const round=p.roundKey;
 return {status:'ready',scope,roundKey:round,snapshotAt:snap,rounds:round?[]:[{roundKey:key,startedAt:snap,endedAt:null,state:'active',edge:true,partial:false,deviceId:'hidden'}],
 points:round?[{latitude:1,longitude:2,accuracyMeters:20,occurredAt:snap,receivedAt:snap,segmentStart:true,eventId:'hidden'}]:[],hasMore:false,nextAfter:snap};};
 const s=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,identity,store,read));s.listen(0,'127.0.0.1');await once(s,'listening');t.after(()=>s.close());
 const post=(b,auth='Bearer owner-fixture')=>fetch('http://127.0.0.1:'+s.address().port+'/api/vehicles/owner-position-history-edge-page',{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(b)});
 const p={...scope,roundKey:null,after:null,snapshotAt:null};assert.equal((await post(p,'Bearer driver')).status,401);assert.equal((await post({...p,roundKey:'bad'})).status,400);assert.equal(calls,0);
 const c=await (await post(p)).json();assert.equal(c.rounds[0].deviceId,undefined);assert.equal(c.points.length,0);
 const page=await (await post({...p,roundKey:key,snapshotAt:snap})).json();assert.equal(page.points[0].eventId,undefined);assert.equal(page.rounds.length,0);assert.equal(calls,2);
});
test('archive issue and native claim route never expose raw points, require exact verified owner and device auth',async t=>{
 let issued=0,claimed=0;
 const store={issue:async(a,b,s)=>{issued++;assert.deepEqual([a,b,s],[id(4),id(5),{...scope,deviceId:null}]);return {status:'ready',requestId:id(6),points:'hidden'};},
 claim:async(request,device,digest)=>{claimed++;assert.equal(request,id(6));assert.equal(device,id(7));assert.match(digest,/^[0-9a-f]{64}$/);return {status:'ready',scope,from:'2026-12-01T00:00:00.000Z',through:snap,viewSeconds:120,points:'hidden'};}};
 const s=http.createServer((req,res)=>void handleEdgeArchive(req,res,identity,store,read));s.listen(0,'127.0.0.1');await once(s,'listening');t.after(()=>s.close());
 const post=(path,b,auth)=>fetch('http://127.0.0.1:'+s.address().port+'/api/vehicles/owner-edge-archive-'+path,{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(b)});
 assert.equal((await post('issue',{...scope,deviceId:null},'Bearer driver')).status,401);
 assert.equal((await post('issue',{...scope,deviceId:null,extra:1},'Bearer owner-fixture')).status,400);
 const r=await(await post('issue',{...scope,deviceId:null},'Bearer owner-fixture')).json();assert.deepEqual(r,{status:'ready',requestId:id(6)});
 assert.equal((await post('claim',{requestId:id(6)},'Bearer owner-fixture')).status,401);
 const c=await(await post('claim',{requestId:id(6)},'Bearer sccad1.'+id(7)+'.'+'a'.repeat(43))).json();assert.deepEqual(c,{status:'ready',scope,from:'2026-12-01T00:00:00.000Z',through:snap,viewSeconds:120});assert.equal(issued,1);assert.equal(claimed,1);
});
