import test from 'node:test';
import assert from 'node:assert/strict';
import {displaySpeed,summarizeDisplaySpeed} from '../src/gps-display-speed.ts';
const base=Date.parse('2026-12-24T12:00:00.000Z');
const p=(sec,m,acc=5,segmentStart=false)=>({occurredAt:new Date(base+sec*1000).toISOString(),receivedAt:new Date(base+sec*1000).toISOString(),latitude:15+m/111195,longitude:100,accuracyMeters:acc,segmentStart});
test('200 m in 15 s about 48 km/h, stationary confirmed and high speed not automatically discarded',()=>{
 assert.equal(displaySpeed(p(0,0),p(15,200)),48);assert.equal(displaySpeed(p(0,0),p(15,0)),0);assert.equal(displaySpeed(p(0,0),p(15,850)),204);
});
test('low-quality, signal gap and uncertain zero are unknown, not stopped',()=>{
 assert.equal(displaySpeed(p(0,0,31),p(15,200)),null);assert.equal(displaySpeed(p(0,0),p(61,200)),null);assert.equal(displaySpeed(p(0,0,30),p(15,10,30)),null);
 const s=summarizeDisplaySpeed([p(0,0),p(15,200),p(30,200),p(90,400,5,true)]);assert.deepEqual(s,{peakKmh:48,movingSeconds:15,stoppedSeconds:15,unknownSeconds:60});
});
