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
 const session={number:1,startedAt:p.occurredAt,endedAt:'2026-12-21T05:18:00.000Z',state:'stopped',partial:false,deviceId:'never serialize'};
 result={status:'ready',scope,points:[{...p,round:1},{...p,round:1,occurredAt:'2026-12-21T05:00:00.000Z',receivedAt:'2026-12-21T05:00:01.000Z'}],rounds:[session]};
 const history=await post(scope);assert.equal(history.status,200);
 const data=await history.json();
 assert.equal(data.rounds.length,1);assert.equal(data.rounds[0].endedAt,session.endedAt);
 assert.equal(data.rounds[0].deviceId,undefined);assert.deepEqual(data.points.map(p=>p.round),[1,1]);
 result={...result,points:[{...p,round:3}]};assert.equal((await post(scope)).status,503);
 result={status:'denied'};assert.equal((await post(scope)).status,403);
 result={status:'ready',scope:{...scope,scopeId:id(8)},points:[p]};assert.equal((await post(scope)).status,503);
 result={status:'ready',scope,points:[{...p,latitude:92}]};assert.equal((await post(scope)).status,503);
 result={status:'ready',scope,points:new Array(1440).fill(p)};
 const minuteHistory=await post(scope);
 assert.equal(minuteHistory.status,200);
 assert.equal((await minuteHistory.json()).points.length,1440);
 result={status:'ready',scope,points:new Array(1501).fill(p)};assert.equal((await post(scope)).status,503);
});

test('road estimate is opt-in, owner-scoped, snapshot-bound, and leaves uncertain intervals disconnected',async t=>{
 const base=Date.parse(p.occurredAt);
 const sample=(m,lat,acc,segmentStart=false)=>({...p,occurredAt:new Date(base+m*60000).toISOString(),receivedAt:new Date(base+m*60000+1000).toISOString(),latitude:lat,accuracyMeters:acc,segmentStart});
 const points=[sample(0,15,10,true),sample(5,15.002,10),sample(10,15.004,120),sample(15,15.006,10),
  sample(20,15.008,10,true),sample(33,15.010,10),sample(38,15.012,10),sample(43,15.014,10)];
 let active=false,deny=false,calls=[];
 const store=async()=>deny?{status:'denied'}:{status:'ready',scope,points};
 const idn={verify:async h=>h==='Bearer owner'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
 const estimate=async anchors=>{calls.push(anchors);if(anchors[0][0]>15.009)return [anchors[0],[15.8,100],anchors[1]];return [anchors[0],[15.001,100.0005],anchors[1]]};
 const read=async req=>{let raw='';for await(const b of req)raw+=b;return JSON.parse(raw);};
 const server=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,idn,store,read,active?estimate:undefined));
 server.listen(0,'127.0.0.1');await once(server,'listening');t.after(()=>server.close());
 const through=points[6].occurredAt;
 const post=(body={...scope,through},token='owner',estimate=true)=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history'+(estimate?'-road-estimate':''),{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await post()).status,404);active=true;
 assert.equal((await post(undefined,'other')).status,401);
 assert.equal((await post({...scope,through,latitude:15})).status,400);
 deny=true;assert.equal((await post()).status,403);deny=false;
 assert.equal((await post(scope,'owner',false)).status,200);
 assert.equal(calls.length,0);
 const res=await post();assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'private, no-store');
 const data=await res.json();assert.equal(data.through,through);assert.equal(data.partial,true);assert.equal(data.lines.length,1);
 assert.deepEqual(calls,[[[15,100],[15.002,100]],[[15.01,100],[15.012,100]]]);
 assert.deepEqual(data.lines[0],[[15,100],[15.001,100.0005],[15.002,100]]);
});

test('road request uses only the selected round, rejects a stale selector, and stays owner-only',async t=>{
 const second='2026-12-21T04:10:00.000Z',third='2026-12-21T04:11:00.000Z';
 const row=(round,occurredAt,latitude,segmentStart)=>({...p,round,occurredAt,receivedAt:occurredAt,latitude,accuracyMeters:10,segmentStart});
 const points=[row(1,p.occurredAt,15,true),row(1,'2026-12-21T04:01:00.000Z',15.001,false),row(2,second,15.01,true),row(2,third,15.012,false)];
 const rounds=[{number:1,startedAt:p.occurredAt,endedAt:second,state:'stopped',partial:false},{number:2,startedAt:second,endedAt:third,state:'stopped',partial:false}];
 const seen=[];
 const suggest=async anchors=>{seen.push(anchors);return [anchors[0],[15.011,100.0001],anchors[1]];};
 const identity={verify:async a=>a==='Bearer owner'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
 const store=async()=>({status:'ready',scope,points,rounds});
 const read=async req=>{let raw='';for await(const chunk of req)raw+=chunk;return JSON.parse(raw);};
 const server=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,identity,store,read,suggest));
 server.listen(0,'127.0.0.1');await once(server,'listening');t.after(()=>server.close());
 const round={number:2,startedAt:second};
 const post=(body,auth='owner')=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history-road-estimate',
  {method:'POST',headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},body:JSON.stringify(body)});
 assert.equal((await post({...scope,through:third,round},'other')).status,401);
 assert.equal((await post({...scope,through:third,round:{...round,unexpected:true}})).status,400);
 for(const body of [{...scope,through:third,round:{...round,startedAt:p.occurredAt}},{...scope,through:p.occurredAt,round}]){
  assert.deepEqual((await (await post(body)).json()).lines,[]);
 }
 assert.equal(seen.length,0);
 const data=await (await post({...scope,through:third,round})).json();
 assert.deepEqual(data.round,round);
 assert.deepEqual(seen,[[[15.01,100],[15.012,100]]]);
 assert.equal(data.lines.length,1);
});

test('routine preview requires a confirmed close, rechecks owner rights, and makes no writes',async t=>{
 const base=Date.parse(p.occurredAt),stamp=m=>new Date(base+m*60000).toISOString();
 const selected={number:1,startedAt:stamp(0),endedAt:stamp(22),state:'stopped',partial:false};
 const points=[0,1,21,22].map((m,i)=>({...p,occurredAt:stamp(m),receivedAt:stamp(m),round:1,segmentStart:i===0||i===2,accuracyMeters:10,latitude:[15,15.003,15.025,15.029][i]}));
 let reads=0,lose=false,rounds=[selected],requests=0;
 const store=async()=>{reads++;return lose&&reads===2?{status:'denied'}:{status:'ready',scope,points,rounds};};
 const saved=[];
 store.routineDrafts=async(subject,session,s,d)=>{
  assert.equal(subject,id(4));assert.equal(session,id(5));assert.deepEqual(s,scope);
  if(d.action==='list')return {status:'ready',scope,drafts:saved};
  if(saved.some(x=>x.name===d.name))return {status:'name_exists'};
  assert.equal(d.sourceRound,1);assert.equal(d.estimatedGapCount,1);
  const item={id:id(9),name:d.name,alignment:d.alignment,estimatedGapCount:d.estimatedGapCount};
  saved.push(item);return {status:'ready',scope,savedDraft:item};
 };
 const identity={verify:async h=>h==='Bearer owner'?{kind:'verified',subject:id(4),sessionId:id(5)}:{kind:'denied'}};
 const read=async req=>{let raw='';for await(const b of req)raw+=b;return JSON.parse(raw);};
 const suggest=async anchors=>{requests++;return anchors;};
 const server=http.createServer((req,res)=>void handleOwnerPositionHistory(req,res,identity,store,read,suggest));
 server.listen(0,'127.0.0.1');await once(server,'listening');t.after(()=>server.close());
 const post=(auth='owner',extra={})=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history-routine-draft',
  {method:'POST',headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},body:JSON.stringify({...scope,round:{number:1,startedAt:selected.startedAt},...extra})});
 assert.equal((await post('other')).status,401);
 rounds=[{...selected,state:'active',endedAt:null}];assert.equal((await post()).status,422);assert.equal(requests,0);
 rounds=[selected];reads=0;lose=true;assert.equal((await post()).status,403);
 lose=false;reads=0;
 const r=await post();assert.equal(r.status,200);assert.equal(reads,2);
 const data=await r.json();
 assert.equal(data.draft.requiresReview,true);assert.deepEqual(data.draft.segments.map(x=>x.kind),['sampled','signal_gap','sampled']);
 const via=[15.014,100.002];
 const revised=await post('owner',{via:[{gap:0,points:[via]}]});
 assert.equal(revised.status,200);assert.deepEqual((await revised.json()).draft.segments[1].road[1],via);
 const before=requests;
 assert.equal((await post('owner',{via:[{gap:0,points:[[95,100]]}]})).status,400);
 assert.equal((await post('owner',{via:[{gap:1,points:[via]}]})).status,422);
 assert.equal((await post('owner',{via:[{gap:0,points:[via]},{gap:0,points:[via]}]})).status,400);
 assert.equal((await post('other',{via:[{gap:0,points:[via]}]})).status,401);
 assert.equal(requests,before);
 const selectedShape=data.draft.alignment;
 assert.ok(selectedShape.length>=2);
 const wrong=await post('owner',{save:{name:'Weekend',alignment:[[15,100],[15.2,100]]}});
 assert.equal(wrong.status,409);assert.equal(saved.length,0);
 const right={save:{name:'Weekend',alignment:selectedShape}};
 const result=await post('owner',right);
 assert.equal(result.status,200);assert.deepEqual((await result.json()).savedDraft.alignment,selectedShape);
 assert.equal((await post('owner',right)).status,409);assert.equal(saved.length,1);
 const list=token=>fetch('http://127.0.0.1:'+server.address().port+'/api/vehicles/owner-position-history-routine-drafts',
  {method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(scope)});
 assert.equal((await list('other')).status,401);
 assert.equal((await (await list('owner')).json()).drafts[0].name,'Weekend');
});
