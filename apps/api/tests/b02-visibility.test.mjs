import assert from 'node:assert/strict';
import {test} from 'node:test';
import {projectB02} from '../dist/b02-visibility.js';
const now='2026-12-18T10:30:00.000Z';
const iso=seconds=>new Date(Date.parse(now)-seconds*1000).toISOString();
const fix=(seconds,latitude=13.1,id='00000000-0000-0000-0000-000000000001',accuracyMeters=6)=>({
 id,occurredAt:iso(seconds),receivedAt:iso(1),latitude,longitude:100.4,accuracyMeters
});
const r=(authority,points=[])=>({status:'ready',authority,points,serverNow:now,cadenceSeconds:300});
test('event time governs freshness even after new offline receipt',()=>{
 assert.equal(projectB02(r('active',[fix(280)])).state,'current');
 assert.equal(projectB02(r('active',[fix(361)])).state,'stale');
 assert.equal(projectB02(r('active',[fix(721)])).state,'no_recent_signal');
 assert.equal(projectB02(r('active',[fix(-10)])).state,'unknown');
});
test('ambiguous, inactive, undetectable and denied responses never retain coordinates',()=>{
 for(const authority of ['inactive','ambiguous','unknown']){
  const v=projectB02(r(authority,[fix(10)]));
  assert.equal(v.state,authority);
  assert.equal('lastSeen' in v,false);
 }
 assert.deepEqual(projectB02({status:'denied',points:[fix(2)]}),{status:'denied'});
 assert.equal('lastSeen' in projectB02(r('active',[fix(2,13.1,undefined,null)])),false);
});
test('motion requires adjacent accurate readings and reported source stays phone',()=>{
 const earlier='00000000-0000-0000-0000-000000000002';
 const current=projectB02(r('active',[fix(10,13.101),fix(310,13.1,earlier)]));
 assert.equal(current.motion,'estimated_moving');
 assert.equal(current.source,'personal_phone');
 assert.equal('id' in current.lastSeen,false);
 assert.equal(projectB02(r('active',[fix(10),fix(310,13.1,earlier)])).motion,'estimated_stationary');
 assert.equal(projectB02(r('active',[fix(10),fix(700,13.1,earlier)])).motion,'unknown');
 assert.equal(projectB02(r('active',[fix(10),fix(310,13.1,earlier,40)])).motion,'unknown');
});

import {createServer} from 'node:http';
import {once} from 'node:events';
import {handleB02,createB02Store} from '../dist/b02-visibility.js';
test('protected route stays off by default and accepts only session-derived owner scope',async()=>{
 const assignment='00000000-0000-0000-0000-000000000011';
 const actor={kind:'verified',subject:'00000000-0000-0000-0000-000000000012',sessionId:'00000000-0000-0000-0000-000000000013'};
 let enabled=false,calls=0,denied=false;
 const identity={verify:async authorization=>authorization==='Bearer local-fixture'?actor:{kind:'unauthorized'}};
 const store=createB02Store(async(sql,args)=>{
  ++calls; assert.match(sql,/scc\.b02_android_visibility/);
  assert.deepEqual(args,[actor.subject,actor.sessionId,assignment]);
  return {rows:[{result:denied?{status:'denied'}:r('active',[fix(10)])}]};
 });
 const server=createServer((req,res)=>{void handleB02(req,res,identity,enabled?store:undefined,async req=>{
  const chunks=[];for await (const x of req)chunks.push(x);return JSON.parse(Buffer.concat(chunks).toString());
 });});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try {
  const base='http://127.0.0.1:'+server.address().port+'/api/b02/android/visibility';
  const request=(body,headers={Authorization:'Bearer local-fixture'},suffix='')=>fetch(base+suffix,{method:'POST',body:JSON.stringify(body),headers});
  assert.equal((await request({assignmentId:assignment})).status,404);
  enabled=true;
  assert.equal((await request({assignmentId:assignment},{})).status,401);
  assert.equal((await request({assignmentId:assignment,vehicleId:assignment})).status,400);
  assert.equal((await request({assignmentId:assignment},undefined,'?extra=true')).status,404);
  assert.equal(calls,0);
  const yes=await request({assignmentId:assignment}); assert.equal(yes.status,200);
  assert.equal(yes.headers.get('cache-control'),'private, no-store'); assert.equal((await yes.json()).state,'current');
  denied=true;
  const no=await request({assignmentId:assignment}); assert.equal(no.status,403); assert.deepEqual(await no.json(),{status:'denied'});
  assert.equal(calls,2);
 } finally {server.close();await once(server,'close');}
});
