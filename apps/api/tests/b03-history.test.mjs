import assert from 'node:assert/strict';
import {test} from 'node:test';
import {buildVehicleHistory,phoneDistanceMeters} from '../dist/b03-history.js';
const policy={expectedIntervalMs:300000,maxGapMs:400000,maxAccuracyMeters:25,minMovementMeters:30,maxSpeedMetersPerSecond:60};
const f=(i,latitude,sourceId='a',sessionId='work',accuracyMeters=5)=>({id:String(i),sourceId,sessionId,occurredAtMs:i*300000,latitude,longitude:100.1,accuracyMeters});
test('sorts by event time, deduplicates and distinguishes trip from stop',()=>{
 const a=f(0,13),b=f(1,13.01),c=f(2,13.01);
 const r=buildVehicleHistory([b,c,a,{...b}],policy);
 assert.deepEqual(r,buildVehicleHistory([a,b,c],policy));
 assert.deepEqual(r.slices.map(x=>x.state),['trip','stop']);
 assert.equal(r.estimatedMeters,phoneDistanceMeters(a,b));
});
test('neither offline gaps nor work/source boundaries are joined',()=>{
 const r=buildVehicleHistory([f(0,13),f(2,13.01),f(3,13.02,'a','next'),f(4,13.03,'b','next')],policy);
 assert.deepEqual(r.slices.map(x=>x.reason),['missing_samples','source_or_session_change','source_or_session_change']);
 assert.equal(r.estimatedMeters,null); assert.equal(r.unknownMs,1200000);
});
test('parallel, conflicting, inaccurate or implausible facts do not count as distance',()=>{
 const a=f(0,13),b=f(1,13.01),c=f(2,13.02);
 const parallel={...f(1,13,'b'),occurredAtMs:301000};
 assert.equal(buildVehicleHistory([a,b,c,parallel],policy).estimatedMeters,phoneDistanceMeters(a,b));
 assert.equal(buildVehicleHistory([a,b,c,f(0,13,'b'),f(2,13.02,'b')],policy).estimatedMeters,null);
 assert.equal(buildVehicleHistory([a,b,{...b,latitude:14},c],policy).estimatedMeters,null);
 assert.deepEqual(buildVehicleHistory([a,f(1,13.01,'a','work',99),c,f(3,60)],policy).slices.map(x=>x.reason),['quality','implausible']);
});
