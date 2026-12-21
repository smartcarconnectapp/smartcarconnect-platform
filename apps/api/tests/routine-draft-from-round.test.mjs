import assert from 'node:assert/strict';
import { test } from 'node:test';
import { estimateHistoryRoad } from '../dist/owner-history-road.js';
import { draftRoutineFromCompletedRound } from '../dist/routine-draft-from-round.js';
const at = minute => new Date(Date.UTC(2026,11,21,9,minute)).toISOString();
const fix = (minute, latitude, segmentStart = false) => ({ latitude, longitude: 100, occurredAt: at(minute), segmentStart, accuracyMeters: 10 });
const round = { startedAt: at(0), endedAt: at(22), partial: false };
const samples = [fix(0,15,true), fix(1,15.003), fix(21,15.025,true), fix(22,15.029)];
const road = async points => points;
test('distinguishes an estimated signal gap without adding a fake GPS point', async () => {
 const r = await draftRoutineFromCompletedRound(samples,round,road);
 assert.deepEqual(r.segments.map(x=>x.kind),['sampled','signal_gap','sampled']);
 assert.equal(r.segments[1].from,at(1));assert.equal(r.segments[1].to,at(21));
 assert.equal(r.requiresReview,true);assert.equal(r.incomplete,false);assert.ok(r.alignment);
 assert.equal(samples.length,4);
});
test('unroutable gap or truncated history cannot be saved as a complete alignment', async () => {
 const r = await draftRoutineFromCompletedRound(samples,round,async points=>points[0][0]===15.003?null:points);
 assert.equal(r.alignment,null);assert.equal(r.segments[1].road,null);assert.equal(r.incomplete,true);
 const partial = await draftRoutineFromCompletedRound(samples,{...round,partial:true},road);
 assert.equal(partial.alignment,null);
});
test('uses explicitly reviewed waypoints for a gap and does not allow arbitrary gap indexes', async () => {
 const via = [15.016,100.001];
 const r = await draftRoutineFromCompletedRound(samples,round,road,new Map([[0,[via]]]));
 assert.deepEqual(r.segments[1].road,[[15.003,100],via,[15.025,100]]);
 assert.equal(await draftRoutineFromCompletedRound(samples,round,road,new Map([[1,[via]]])),null);
});
test('does not turn a stopped vehicle or reversed timestamps into a routine', async () => {
 assert.equal(await draftRoutineFromCompletedRound(samples.map(x=>({...x,latitude:15})),round,road),null);
 assert.equal(await draftRoutineFromCompletedRound([samples[1],samples[0],...samples.slice(2)],round,road),null);
});

test('uses moderately accurate fixes as anchors and leaves imprecise fixes out', async () => {
 const data=[fix(0,15,true),{...fix(5,15.02),longitude:100.015,accuracyMeters:75},
  {...fix(10,15.04),longitude:100.013,accuracyMeters:85},{...fix(12,15.042),longitude:100.02,accuracyMeters:150},fix(17,15.06),fix(22,15.08)];
 const received=[];
 const r=await draftRoutineFromCompletedRound(data,round,async anchors=>{received.push(anchors);return anchors;});
 assert.equal(r.usableFixCount,5);assert.equal(r.excludedFixCount,1);
 assert.ok(received.some(anchors=>anchors.some(x=>x[0]===15.02&&x[1]===100.015)));
 assert.ok(received.every(anchors=>anchors.every(x=>x[0]!==15.042)));
});
test('does not offer a savable alignment when the proposed road skips a usable intermediate fix', async () => {
 const data=[fix(0,15,true),{...fix(5,15.02),longitude:100.015,accuracyMeters:75},fix(10,15.04)];
 const r=await draftRoutineFromCompletedRound(data,{...round,endedAt:at(10)},async anchors=>anchors[0][0]===15?[[15,100],[15.04,100]]:anchors);
 assert.equal(r.usableFixCount,3);assert.equal(r.alignment,null);assert.equal(r.incomplete,true);
});

test('keeps the same supported purple legs as history and labels low accuracy separately',async ()=>{
 const data=[fix(0,15,true),fix(5,15.004),{...fix(10,15.008),accuracyMeters:130},fix(15,15.012),fix(20,15.016)];
 const proposed=await draftRoutineFromCompletedRound(data,{...round,endedAt:at(20)},road);
 const history=await estimateHistoryRoad(data,road);
 assert.deepEqual(proposed.segments.filter(x=>x.kind==='sampled').map(x=>x.road),history.lines);
 const gap=proposed.segments.find(x=>x.kind==='signal_gap');
 assert.equal(gap.reason,'low_accuracy');
 assert.equal(gap.from,at(5));assert.equal(gap.to,at(15));
 const trueGap=await draftRoutineFromCompletedRound(samples,round,road);
 assert.equal(trueGap.segments.find(x=>x.kind==='signal_gap').reason,'missing_fix');
});
