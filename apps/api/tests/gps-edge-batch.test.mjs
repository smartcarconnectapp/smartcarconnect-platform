import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const selection={shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)};
const auth='Bearer sccad1.'+id(5)+'.'+'a'.repeat(43);
const events=Array.from({length:4},(_,i)=>({eventId:id(i+10),occurredAt:new Date(1700000000000+i*15000).toISOString(),latitude:15,longitude:100,accuracyMeters:10}));
async function withApi(db,kind,run){
 const api=createApi({health:async()=>({status:'ready'}),...db},'batch-local');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 try{return await run((body,token=auth)=>fetch('http://127.0.0.1:'+api.address().port+'/api/vehicles/'+kind+'-phone-location',{method:'POST',headers:{Authorization:token,'Content-Type':'application/json'},body:JSON.stringify(body)}));}
 finally{await new Promise(r=>api.close(r));}
}
const payload=()=>({...selection,action:'batch-v1',events});
test('batch default closed, no DB query',async()=>withApi({personalPhoneLocation:createPersonalPhoneLocationStore(async()=>assert.fail('unexpected DB'))},'personal',async call=>assert.equal((await call(payload())).status,404)));
for(const [kind,property,grant] of [['personal','personalPhoneLocation',false],['personal-guest','personalGuestPhoneLocation',false],['company','companyPhoneLocation',false],['company','companyPhoneLocation',true]]){
 test('bounded batch exact receipt '+kind+' grant='+grant,async()=>{
 const calls=[];
 const store=createPersonalPhoneLocationStore(async(sql,args)=>{calls.push([sql,args]);return {rows:[{result:{status:'ready',eventIds:events.map(e=>e.eventId),accepted:4,replayed:0,latitude:99}}]};},kind,false,false,true,grant);
 await withApi({[property]:store},kind,async call=>{
  assert.equal((await call(payload(),'Bearer bad')).status,401);
  assert.equal((await call({...payload(),events:[]})).status,400);
  assert.equal((await call({...payload(),events:[events[0],events[0]]})).status,400);
  assert.equal((await call({...payload(),events:[{...events[0],longitude:181}]})).status,400);
  assert.equal((await call({...payload(),events:[events[1],events[0]]})).status,400);
  const r=await call(payload());assert.equal(r.status,200);assert.deepEqual(await r.json(),{status:'ready',eventIds:events.map(e=>e.eventId),accepted:4,replayed:0});
  assert.equal(r.headers.get('cache-control'),'private, no-store');
 });
 assert.equal(calls.length,1);assert.match(calls[0][0],/gps_edge_batch_v1/);
 assert.equal(calls[0][1][0],grant?'company-grant':kind);assert.deepEqual(calls[0][1].slice(3,7),Object.values(selection));
 });
}
test('receipt mismatch fails closed',async()=>withApi({personalPhoneLocation:createPersonalPhoneLocationStore(async()=>({rows:[{result:{status:'ready',eventIds:[id(9)],accepted:1,replayed:0}}]}),'personal',false,false,true)},'personal',async call=>assert.equal((await call(payload())).status,503)));
test('edge start requires affirmative archive consent, only supported permit advertises capability',async()=>{
 const calls=[];
 const store=createPersonalPhoneLocationStore(async(sql,args)=>{calls.push([sql,args]);return {rows:[{result:{status:'ready',sharingState:'sharing',serverNow:'2026-12-24T00:00:00.000Z',endsAt:'2026-12-24T01:00:00.000Z'}}]};},'personal',false,false,true);
 await withApi({personalPhoneLocation:store},'personal',async call=>{
  assert.equal((await call({...selection,action:'start-edge-v1',consent:true,permission:true,archiveConsent:false})).status,403);
  assert.equal((await call({...selection,action:'start-edge-v1',consent:true,permission:true})).status,400);
  const r=await call({...selection,action:'start-edge-v1',consent:true,permission:true,archiveConsent:true});assert.equal(r.status,200);
  assert.equal((await r.json()).edgeBatchVersion,undefined);
  const p=await call({...selection,action:'permit'});assert.equal((await p.json()).edgeBatchVersion,1);
 });
 assert.equal(calls.length,2);assert.match(calls[0][0],/gps_edge_start_v1/);assert.match(calls[1][0],/b09_personal_phone_location/);
});
test('pilot vehicle and phone fence hides capability from other scopes',async()=>{
 const calls=[];
 const store=createPersonalPhoneLocationStore(async(sql,args)=>{calls.push([sql,args]);return {rows:[{result:{status:'ready',sharingState:'sharing',serverNow:'2026-01-01T00:00:00.000Z',endsAt:'2026-01-01T01:00:00.000Z'}}]};},'personal',false,false,true,false,(device,s)=>device===id(5)&&s.vehicleId===selection.vehicleId);
 await withApi({personalPhoneLocation:store},'personal',async call=>{
  const denied={...selection,vehicleId:id(99),action:'start-edge-v1',consent:true,permission:true,archiveConsent:true};
  assert.equal((await call(denied)).status,404);assert.equal(calls.length,0);
  const p=await call({...selection,vehicleId:id(99),action:'permit'});assert.equal((await p.json()).edgeBatchVersion,undefined);
  const a=await call({...selection,action:'permit'});assert.equal((await a.json()).edgeBatchVersion,1);
 });
});
