import test from 'node:test';
import assert from 'node:assert/strict';
import {immediateFrame,nextMapFrame} from '../src/map-point-playback.ts';
const base=Date.parse('2026-12-24T10:00:00.000Z');
const sample=(s,received=s)=>({occurredAt:new Date(base+s*1000).toISOString(),receivedAt:new Date(base+received*1000).toISOString(),latitude:15+s/100000,longitude:100.13,accuracyMeters:6});
test('four actual points play at 0, 15, 30, 45 seconds without inventing points',()=>{
 const old=sample(0),points=[old,...[15,30,45,60].map(s=>sample(s,60))],latest=points.at(-1);
 let frame=immediateFrame(old,base);
 for(let i=1;i<=4;i++){
  const next=nextMapFrame(frame,latest,points,base+60000+(i===1?0:(i-2)*15000));
  assert.equal(next.wait,i===1?0:15000);
  assert.equal(next.frame.point,points[i]);
  assert.equal(next.frame.shownAt,base+60000+(i-1)*15000);
  frame=next.frame;
 }
 assert.equal(nextMapFrame(frame,latest,points,base+110000),null);
});
test('single fix immediate, duplicate and older snapshot never replay',()=>{
 let p=sample(0),q=sample(15),frame=immediateFrame(p,base);
 let next=nextMapFrame(frame,q,[p,q],base+1000);assert.equal(next.wait,0);assert.equal(next.frame.point,q);
 assert.equal(nextMapFrame(next.frame,q,[p,q,q],base+2000),null);
 assert.equal(nextMapFrame(next.frame,p,[p],base+2000),null);
});
test('history pending is bounded, backfill burst or gap jumps to actual latest',()=>{
 const p=sample(0),q=sample(60),frame=immediateFrame(p,base);
 let next=nextMapFrame(frame,q,[p],base+60000);assert.equal(next.wait,8000);assert.equal(next.frame.point,q);
 const burst=[p,...[15,30,45,60,75].map(s=>sample(s))];
 next=nextMapFrame(frame,burst.at(-1),burst,base+75000);assert.equal(next.wait,0);assert.equal(next.frame.point,burst.at(-1));
 const gap=sample(180);next=nextMapFrame(frame,gap,[p,sample(165),gap],base+180000);assert.equal(next.wait,0);assert.equal(next.frame.point,gap);
});