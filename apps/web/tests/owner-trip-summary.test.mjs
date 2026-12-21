import assert from 'node:assert/strict';
import {test} from 'node:test';
import {confirmedRoundSummary,recordingWindows,selectTripPoint,summarizeTrip} from '../src/owner-trip-summary.ts';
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

test('summarizes blocks automatically, without crossing a gap or inventing a return',()=>{
 const windows=recordingWindows([p(0,100.10),p(1,100.103),p(2,100.107),p(3,100.103),p(4,100.10),
  p(18,100.21,{segmentStart:true}),p(19,100.22),p(20,100.23)]);
 assert.equal(windows.length,2);assert.equal(windows[0].start,5);assert.equal(windows[0].end,7);
 assert.equal(windows[0].roundTrip,null);
 assert.ok(windows[1].roundTrip);
 assert.equal(windows[1].roundTrip.outbound.elapsedSeconds,120);
 assert.equal(windows[1].roundTrip.returning.elapsedSeconds,120);
});
test('does not suggest a return with unreliable points or an ambiguous loop',()=>{
 const quality=[p(0,100.1),p(1,100.103),p(2,100.107,{accuracyMeters:200}),p(3,100.103),p(4,100.1)];
 assert.equal(recordingWindows(quality)[0].roundTrip,null);
 const loop=[p(0,100.1),p(1,100.105),p(2,100.110),p(3,100.101),p(4,100.107),p(5,100.105),p(6,100.1)];
 assert.equal(recordingWindows(loop)[0].roundTrip,null);
 assert.equal(recordingWindows([p(0,100.1)])[0].totals.distanceMeters,null);
});

test('one confirmed round uses the server stop time and does not bridge a GPS gap',()=>{
 const points=[p(1,100.1),p(2,100.11),p(25,100.20,{segmentStart:true}),p(26,100.21)];
 const stats=confirmedRoundSummary(points,p(0,0).occurredAt,p(30,0).occurredAt);
 assert.equal(stats.elapsedSeconds,1800);assert.equal(stats.missingIntervals,1);
 assert.ok(stats.distanceMeters>2100&&stats.distanceMeters<2200);assert.equal(stats.roundTrip,null);
 assert.equal(confirmedRoundSummary(points,p(0,0).occurredAt,null).elapsedSeconds,null);
});
