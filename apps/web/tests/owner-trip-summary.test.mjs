import assert from 'node:assert/strict';
import {test} from 'node:test';
import {selectTripPoint,summarizeTrip} from '../src/owner-trip-summary.ts';
const t=Date.parse('2026-12-21T04:00:00Z');
const p=(minute,longitude,options={})=>({latitude:15.7,longitude,accuracyMeters:12,segmentStart:false,
 occurredAt:new Date(t+60_000*minute).toISOString(),receivedAt:new Date(t+60_000*minute+500).toISOString(),...options});
test('out-and-back over the same road counts each leg independently using capture time',()=>{
 const points=[p(0,100.13),p(1,100.14),p(3,100.15),p(6,100.14),p(9,100.13)];
 const stats=summarizeTrip(points,[0,2,4]);assert.ok(stats);
 assert.equal(stats.outbound.elapsedSeconds,180);assert.equal(stats.returning.elapsedSeconds,360);
 assert.ok(stats.outbound.distanceMeters>2100&&stats.outbound.distanceMeters<2200);
 assert.equal(stats.outbound.distanceMeters,stats.returning.distanceMeters);
});
test('skips share boundaries, long gaps and low accuracy without bridging them',()=>{
 const points=[p(0,100.1),p(1,100.11),p(2,100.2,{segmentStart:true}),p(12,100.3),p(13,100.31,{accuracyMeters:150})];
 const stats=summarizeTrip(points,[0,2,4]);assert.ok(stats);
 assert.equal(stats.outbound.missingIntervals,1);
 assert.ok(stats.outbound.distanceMeters>1000&&stats.outbound.distanceMeters<1100);
 assert.equal(stats.returning.missingIntervals,2);assert.equal(stats.returning.distanceMeters,null);
 assert.equal(stats.returning.elapsedSeconds,660);
});
test('rejects reversed or duplicate times and does not accumulate GPS drift',()=>{
 const points=[p(0,100.1),p(1,100.10005),p(1,100.10006),p(2,100.1)];
 assert.deepEqual(selectTripPoint(points,[],3),[]);assert.equal(summarizeTrip(points,[0,2,1]),null);
 assert.equal(summarizeTrip(points,[1,2,3]),null);
 assert.equal(summarizeTrip(points,[0,1,3]).outbound.distanceMeters,0);
});
