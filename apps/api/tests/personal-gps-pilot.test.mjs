import assert from 'node:assert/strict';
import {test} from 'node:test';
import {parsePersonalGpsPilot,personalGpsPilotStores} from '../dist/personal-gps-pilot.js';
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
