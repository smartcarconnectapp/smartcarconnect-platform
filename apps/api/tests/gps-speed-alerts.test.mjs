import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
import {createOwnerStationaryAlerts} from '../dist/owner-stationary-alerts.js';
import {createSpeedPushStore} from '../dist/owner-speed-push.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)},token='Bearer sccad1.'+id(5)+'.'+'a'.repeat(43);
const e={eventId:id(6),occurredAt:'2026-12-24T12:00:00.000Z',latitude:15,longitude:100,accuracyMeters:5,speedMps:35,speedAccuracyMps:0.5};
const actor={verify:async x=>x==='Bearer owner'?{kind:'verified',subject:id(8),sessionId:id(9)}:{kind:'unauthorized'}};
async function serve(db,f){const api=createApi({health:async()=>({status:'ready'}),...db},'local',actor);await new Promise(r=>api.listen(0,'127.0.0.1',r));
 try{await f((path,body,auth)=>fetch('http://127.0.0.1:'+api.address().port+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:auth},body:JSON.stringify(body)}));}finally{await new Promise(r=>api.close(r));}}
const gps='/api/vehicles/personal-phone-location', alerts='/api/vehicles/owner-stationary-alerts';
test('speed protocol closed by default, old batch and permit remain unchanged',async()=>{
 const calls=[];const store=createPersonalPhoneLocationStore(async(sql)=>{calls.push(sql);return{rows:[{result:{status:'ready',eventIds:[e.eventId],accepted:1,replayed:0}}]};},'personal',false,false,true);
 await serve({personalPhoneLocation:store},async call=>{
  assert.equal((await call(gps,{...scope,action:'batch-speed-v1',events:[e]},token)).status,404);
  assert.equal(calls.length,0);
  const {speedMps,speedAccuracyMps,...base}=e;
  assert.equal((await call(gps,{...scope,action:'batch-v1',events:[base]},token)).status,200);
  assert.match(calls[0],/gps_edge_batch_v1/);
 });
});
test('opt-in permit, bounded measured payload, coordinate reply unchanged and private dispatch signal',async()=>{
 const calls=[],notified=[];
 const store=createPersonalPhoneLocationStore(async(sql,args)=>{
 calls.push([sql,args]);
 return{rows:[{result:sql.includes('permit')?{status:'ready',sharingState:'sharing',serverNow:'2026-12-24T12:00:00.000Z',endsAt:'2026-12-24T12:01:00.000Z',edgeSpeedVersion:1}:{status:'ready',eventIds:[e.eventId],accepted:1,replayed:0,speedPushPending:true}}]};
 },'personal',false,false,true,false,()=>true,true,share=>notified.push(share));
 await serve({personalPhoneLocation:store},async call=>{
  const permit=await(await call(gps,{...scope,action:'permit'},token)).json();assert.equal(permit.edgeSpeedVersion,1);
  const invalid=await call(gps,{...scope,action:'batch-speed-v1',events:[{...e,speedAccuracyMps:20}]},token);assert.equal(invalid.status,400);
  const r=await call(gps,{...scope,action:'batch-speed-v1',events:[e]},token);assert.deepEqual(await r.json(),{status:'ready',eventIds:[e.eventId],accepted:1,replayed:0});
  assert.match(calls.at(-1)[0],/gps_speed_batch_v1/);assert.deepEqual(notified,[scope.shareId]);
  const {speedMps,speedAccuracyMps,...base}=e;await call(gps,{...scope,action:'batch-v1',events:[base]},token);
  assert.match(calls.at(-1)[0],/gps_speed_batch_v1/);
 });
});
test('speed settings and acknowledgement are session-bound and merge into original inbox',async()=>{
 const calls=[]; const speedNotice={id:id(11),kind:'overspeed',label:'test',observedAt:'2026-12-24T12:01:00.000Z',limitKmh:100,peakKmh:120,observedSeconds:45,acknowledgedAt:null};
 const old={id:id(12),kind:'stationary',label:'test',observedAt:'2026-12-24T12:00:00.000Z',observedMinutes:20,acknowledgedAt:null};
 const db=createOwnerStationaryAlerts(async(sql,args)=>{calls.push([sql,args]);return{rows:[{result:sql.includes('gps_speed_owner')?args[6]==='inbox'?{status:'ready',events:[speedNotice]}:args[6]==='ack'?{status:'ready',noticeId:id(11),noticeKind:'overspeed',acknowledgedAt:'2026-12-24T12:03:00.000Z'}:{status:'ready',limitKmh:100,enabled:true}:{status:'ready',events:[old]}}]};},true);
 const owned={kind:'PERSONAL',vehicleId:scope.vehicleId,periodId:scope.periodId,scopeId:scope.scopeId};
 await serve({ownerStationaryAlerts:db},async call=>{
  assert.equal((await call(alerts,{...owned,action:'speed-set',limitKmh:100,enabled:true},'Bearer bad')).status,401);
  assert.equal((await call(alerts,{...owned,action:'speed-set',limitKmh:300,enabled:true},'Bearer owner')).status,400);
  assert.equal((await call(alerts,{...owned,action:'speed-set',limitKmh:100,enabled:true},'Bearer owner')).status,200);
  assert.deepEqual((await(await call(alerts,{action:'inbox'},'Bearer owner')).json()).events,[speedNotice,old]);
  assert.equal((await call(alerts,{action:'acknowledge',noticeId:id(11),noticeKind:'overspeed'},'Bearer owner')).status,200);
 });
 assert.deepEqual(calls[0][1].slice(0,2),[id(8),id(9)]);
});
test('push claim rechecks owner scope; rejected ticket sends no push; endpoint never exposed',async()=>{
 const sent=[],queries=[];const endpoint='https://fcm.googleapis.com/fcm/send/fixture-speed';
 const store=createSpeedPushStore(async(sql,args)=>{queries.push([sql,args]);return{rows:sql.includes('claim')?[{ticket:id(20)},{ticket:id(21)}]:sql.includes('recheck')?[{endpoint:args[0]===id(20)?endpoint:null}]:sql.includes('_owner_')?[{result:{status:'ready',registered:true,endpoint}}]:[]};},{publicKey:'A'.repeat(87),send:async u=>{sent.push(u);return 'accepted';}});
 await store.deliver(scope.shareId);
 assert.deepEqual(sent,[endpoint]);assert.ok(queries.some(([sql,args])=>sql.includes('finish')&&args[0]===id(21)&&args[1]==='rejected'));
 await serve({ownerSpeedPush:store},async call=>{
  assert.equal((await call('/api/vehicles/owner-speed-push',{action:'register',endpoint:'https://example.com/forged'},'Bearer owner')).status,400);
  assert.deepEqual(await(await call('/api/vehicles/owner-speed-push',{action:'register',endpoint},'Bearer owner')).json(),{status:'ready',registered:true,publicKey:'A'.repeat(87)});
 });
});
