import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {handleDurableDevice} from '../dist/b09-durable-device.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
import {personalGpsPilotRequested,parsePersonalGpsPilot,personalGpsPilotStores,personalGpsPilotCredentialStore} from '../dist/personal-gps-pilot.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const t=Date.parse('2030-01-01T00:00:00.000Z');
const scope={vehicleId:id(3),periodId:id(4),scopeId:id(5)};
const details={subject:id(1),device:id(2),...scope,validUntil:new Date(t+600_000).toISOString()};
const setting=(v=details)=>({SCC_PERSONAL_GPS_PILOT:JSON.stringify(v)});
test('GPS pilot refuses missing, excessive or expired bounds and coexistence with broader location or enrollment',()=>{
 assert.equal(parsePersonalGpsPilot({},t),null);
 assert.equal(parsePersonalGpsPilot(setting({...details,validUntil:new Date(t).toISOString()}),t),null);
 assert.equal(parsePersonalGpsPilot(setting({...details,validUntil:new Date(t+1_500_001).toISOString()}),t),null);
 assert.equal(parsePersonalGpsPilot(setting({...details,ignore:true}),t),null);
 for(const key of ['SCC_PERSONAL_PHONE_LOCATION_ENABLED','SCC_OWNER_VEHICLE_LOCATION_ENABLED','SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED','SCC_B09_PERSONAL_GUEST_LOCATION_ENABLED','SCC_B09_COMPANY_PHONE_LOCATION_ENABLED','SCC_B01_ANDROID_ENABLED']){
  assert.equal(parsePersonalGpsPilot({...setting(),[key]:'true'},t),null,key);
 }
 assert.ok(parsePersonalGpsPilot(setting(),t));
});
test('GPS writer and owner reader require the exact existing handset, account, car and current period',async()=>{
 const pilot=parsePersonalGpsPilot(setting(),t);
 let now=t, writes=0, reads=0;
 const response={status:'ready',endsAt:new Date(t+8*3600_000).toISOString(),serverNow:new Date(t).toISOString()};
 const {write,read}=personalGpsPilotStores(pilot,async()=>{writes++;return response;},async()=>{reads++;return response;},()=>now);
 const selection={...scope,shareId:id(6)};
 const denied={status:'denied'};
 assert.deepEqual(await write(id(9),'candidate-digest','start',selection,{consent:true}),denied);
 assert.deepEqual(await write(id(2),'candidate-digest','ingest',{...selection,periodId:id(20)},{}),denied);
 assert.deepEqual(await write(id(2),'candidate-digest','audience',selection,{}),denied);
 assert.deepEqual(await read(id(20),id(30),scope),denied);
 assert.deepEqual(await read(id(1),id(30),{...scope,scopeId:id(20)}),denied);
 assert.equal(writes,0);assert.equal(reads,0);
 assert.equal((await write(id(2),'candidate-digest','start',selection,{consent:true,permission:true})).endsAt,details.validUntil);
 assert.equal((await write(id(2),'candidate-digest','permit',selection,{})).endsAt,details.validUntil);
 assert.equal((await read(id(1),id(30),scope)).endsAt,details.validUntil);
 now=t+600_000;
 assert.deepEqual(await write(id(2),'candidate-digest','ingest',selection,{}),denied);
 assert.deepEqual(await write(id(2),'candidate-digest','start',selection,{consent:true}),denied);
 assert.deepEqual(await read(id(1),id(30),scope),denied);
 assert.equal((await write(id(2),'candidate-digest','stop',selection,{})).status,'ready');
 now+=120_000;
 assert.deepEqual(await write(id(2),'candidate-digest','stop',selection,{}),denied);
 assert.equal(writes,3);assert.equal(reads,1);
});

test('pilot verifies only the linked handset without triggering credential rotation',async()=>{
 const pilot=parsePersonalGpsPilot(setting(),t);
 const expiry=new Date(t+30*86400_000);
 let now=t,checks=0;
 const store=personalGpsPilotCredentialStore(pilot,async()=>{checks++;return expiry;},()=>now);
 assert.equal(await store.credential(id(99),'digest','verify',null),null);
 assert.equal(await store.credential(id(2),'digest','rotate','next'),null);
 assert.equal(checks,0);
 assert.equal(await store.credential(id(2),'digest','verify',null),expiry);
 now=t+600_000;
 assert.equal(await store.credential(id(2),'digest','verify',null),null);
 assert.equal(checks,1);
 now=t;
 const delayed=personalGpsPilotCredentialStore(pilot,async()=>{now=pilot.expires;return expiry;},()=>now);
 assert.equal(await delayed.credential(id(2),'digest','verify',null),null);
});
test('pilot device HTTP surface keeps enrollment, rotation, list and revoke closed',async(tst)=>{
 const pilot=parsePersonalGpsPilot(setting(),t);
 let now=t,checks=0;
 const expiry=new Date(t+30*86400_000);
 const store=personalGpsPilotCredentialStore(pilot,async()=>{checks++;return expiry;},()=>now);
 const server=createServer((req,res)=>void handleDurableDevice(req,res,store,async()=>({})));
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));tst.after(()=>server.close());
 const root='http://127.0.0.1:'+server.address().port+'/api/b09/durable-device/';
 const req=(action,device)=>fetch(root+action,{method:'POST',headers:device?{Authorization:'Bearer sccad1.'+device+'.'+'A'.repeat(43)}:{}});
 for(const action of ['pilot-available','issue','claim','enrollment-status','rotate','devices','revoke'])assert.equal((await req(action,id(2))).status,404,action);
 assert.equal((await req('verify')).status,401);
 assert.equal((await req('verify',id(99))).status,403);
 assert.equal(checks,0);
 const verified=await req('verify',id(2));
 assert.equal(verified.status,200);
 assert.deepEqual(await verified.json(),{status:'ready',validUntil:expiry.toISOString()});
 now=pilot.expires;
 assert.equal((await req('verify',id(2))).status,403);
 assert.equal(checks,1);
});


test('composed monitoring pilot accepts only explicit route start on the identical personal vehicle/device',async()=>{
 const pilot=parsePersonalGpsPilot(setting(),t);
 const calls=[];
 const {write}=personalGpsPilotStores(pilot,async(...args)=>{calls.push(args);return {status:'ready'};},async()=>null,()=>t,true);
 const select={...scope,shareId:id(7)};
 const consent={consent:true,permission:true,watchPolicy:'OWNER_WATCH_V1'};
 assert.deepEqual(await write(pilot.device,'digest','start',select,{consent:true,permission:true}),{status:'denied'});
 assert.deepEqual(await write(id(99),'digest','start',select,consent),{status:'denied'});
 assert.deepEqual(await write(pilot.device,'digest','start',{...select,periodId:id(99)},consent),{status:'denied'});
 assert.equal(calls.length,0);
 assert.equal((await write(pilot.device,'digest','start',select,consent)).status,'ready');
 assert.equal(calls[0][4].watchPolicy,'OWNER_WATCH_V1');
});

test('position-only pilot uses normal handset consent while route monitoring and push stay disabled',async()=>{
 const env={...setting(),SCC_PERSONAL_GPS_PILOT_MODE:'position'};
 assert.ok(parsePersonalGpsPilot(env,t));
 for(const key of ['SCC_OWNER_ROUTE_WATCH_ENABLED','SCC_OWNER_ROUTE_PUSH_ENABLED']){
  assert.equal(parsePersonalGpsPilot({...env,[key]:'true'},t),null);
 }
 assert.equal(parsePersonalGpsPilot({...env,SCC_PERSONAL_GPS_PILOT_MODE:'typo'},t),null);
 const calls=[];
 const store=createPersonalPhoneLocationStore(async(sql,params)=>{calls.push({sql,params});return {rows:[{result:{status:'ready'}}]};},'personal',false,true);
 const {write}=personalGpsPilotStores(parsePersonalGpsPilot(env,t),store,async()=>null,()=>t);
 const selection={...scope,shareId:id(7)};
 assert.deepEqual(await write(id(2),'digest','start',selection,{consent:true,permission:true,watchPolicy:'OWNER_WATCH_V1'}),{status:'denied'});
 assert.deepEqual(await write(id(2),'digest','start',selection,{consent:true,permission:true,watchPolicy:'OWNER_POSITION_ONLY_V1'}),{status:'denied'});
 assert.deepEqual(await write(id(99),'digest','start',selection,{consent:true,permission:true}),{status:'denied'});
 assert.deepEqual(await write(id(2),'digest','start',selection,{consent:false,permission:true}),{status:'denied'});
 assert.equal(calls.length,0);
 assert.deepEqual(await write(id(2),'digest','start',selection,{consent:true,permission:true}),{status:'ready'});
 assert.match(calls[0].sql,/scc\.route_watch_start/);
 assert.deepEqual(JSON.parse(calls[0].params[7]),{consent:true,permission:true,watchPolicy:'OWNER_POSITION_ONLY_V1'});
 await write(id(2),'digest','ingest',selection,{eventId:id(40),occurredAt:details.validUntil,latitude:13,longitude:100,accuracyMeters:10});
 assert.match(calls[1].sql,/scc\.b09_personal_phone_location/);
});

test('explicitly retired pilot leaves the all-vehicle gate available, malformed settings do not',()=>{
 assert.equal(personalGpsPilotRequested({}),false);
 assert.equal(personalGpsPilotRequested({SCC_PERSONAL_GPS_PILOT:'off',SCC_PERSONAL_GPS_PILOT_MODE:'off'}),false);
 assert.equal(personalGpsPilotRequested({SCC_PERSONAL_GPS_PILOT:'{}',SCC_PERSONAL_GPS_PILOT_MODE:'off'}),true);
 assert.equal(personalGpsPilotRequested({SCC_PERSONAL_GPS_PILOT:'off',SCC_PERSONAL_GPS_PILOT_MODE:'typo'}),true);
 assert.equal(personalGpsPilotRequested({SCC_PERSONAL_GPS_PILOT:''}),true);
 assert.equal(parsePersonalGpsPilot({SCC_PERSONAL_GPS_PILOT:'off',SCC_PERSONAL_GPS_PILOT_MODE:'off'}),null);
});