import test from 'node:test';
import assert from 'node:assert/strict';
import {readOwnerLocation as read} from '../src/vehicle-location-model.ts';
const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const a={kind:'PERSONAL',vehicleId:uuid(1),periodId:uuid(2),scopeId:uuid(3)};
const c={kind:'COMPANY',vehicleId:uuid(1),periodId:uuid(2),scopeId:uuid(4),fleetUseId:uuid(5)};
const time=Date.parse('2026-01-01T12:06:00.000Z'), at=t=>new Date(time+t).toISOString();
const point={occurredAt:at(-5000),receivedAt:at(-4000),latitude:15,longitude:100,accuracyMeters:30};
const payload=(scope=a)=>({status:'ready',view:'owner',scope,sharingState:'sharing',startedAt:at(-600000),endsAt:at(600000),latest:point});
test('personal and company owner snapshots for the exact selected scope are accepted',()=>{for(const s of [a,c])assert.equal(read(payload(s),s,time).kind,'fresh');});
test('driver, old car, former ownership period, other garage and different fleet use are denied',()=>{
  for(const x of [{...payload(),view:'driver'},payload({...a,vehicleId:uuid(9)}),payload({...a,periodId:uuid(9)}),payload(c)])assert.deepEqual(read(x,a,time),{kind:'unavailable',point:null});
  assert.equal(read(payload({...c,fleetUseId:uuid(9)}),c,time).point,null);
});
test('when sharing stops or ends, hide any coordinates rather than marking them live',()=>{
  assert.deepEqual(read({...payload(),sharingState:'stopped'},a,time),{kind:'off',point:null});
  assert.deepEqual(read({...payload(),endsAt:at(0)},a,time),{kind:'off',point:null});
});
test('a grace window without a new point is distinct from waiting; late retry does not make an old fix live',()=>{
  assert.equal(read({...payload(),latest:{...point,occurredAt:at(-365000)}},a,time).kind,'fresh');
  assert.equal(read({...payload(),latest:null,startedAt:at(-419999)},a,time).kind,'waiting');
  assert.equal(read({...payload(),latest:null,startedAt:at(-420000)},a,time).kind,'stale');
  assert.equal(read({...payload(),latest:{...point,occurredAt:at(-421000)}},a,time).kind,'stale');
});
test('out-of-bounds, future or pre-session points fail closed',()=>{
  for(const latest of [{...point,longitude:181},{...point,occurredAt:at(31000)},{...point,occurredAt:at(-610000)}])
   assert.deepEqual(read({...payload(),latest},a,time),{kind:'unavailable',point:null});
});
