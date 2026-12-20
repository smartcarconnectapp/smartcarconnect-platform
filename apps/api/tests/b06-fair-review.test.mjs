import assert from 'node:assert/strict';
import {test} from 'node:test';
import {planFairReview} from '../dist/b06-fair-review.js';
const initial={version:0,status:'open',lastActionMs:100,latestLabel:null};
test('owner can solicit context and assigned driver can explain without deciding',()=>{
 const asked=planFairReview(initial,'owner',{expectedVersion:0,kind:'request_clarification',label:'clarification_needed'},110);
 assert.equal(asked.status,'ready');assert.equal(asked.next.status,'awaiting_context');
 const explained=planFairReview(asked.next,'assigned_driver',{expectedVersion:1,kind:'explanation',label:'normal_exception',note:'  ถนนปิด  '},120);
 assert.equal(explained.status,'ready');assert.equal(explained.append.note,'ถนนปิด');
 assert.equal(explained.next.status,'open');assert.equal(initial.version,0);
 assert.equal(planFairReview(explained.next,'assigned_driver',{expectedVersion:2,kind:'resolved',label:'normal_exception'},130).status,'denied');
});
test('correction appends an explanation; final decision and re-open are explicit',()=>{
 const corrected=planFairReview(initial,'owner',{expectedVersion:0,kind:'corrected',label:'record_corrected',note:'แก้เวลาอ้างอิง'},110);
 const closed=planFairReview(corrected.next,'owner',{expectedVersion:1,kind:'resolved',label:'record_corrected'},120);
 assert.equal(closed.next.status,'resolved');
 assert.equal(planFairReview(closed.next,'owner',{expectedVersion:2,kind:'corrected',label:'record_corrected',note:'เพิ่มหลักฐาน'},130).status,'conflict');
 assert.equal(planFairReview(closed.next,'owner',{expectedVersion:2,kind:'reopened',label:'new_evidence'},130).next.status,'open');
});
test('stale decision, incorrect transition and unsafe note are rejected',()=>{
 assert.equal(planFairReview(initial,'owner',{expectedVersion:1,kind:'resolved',label:'normal_exception'},110).status,'conflict');
 assert.equal(planFairReview(initial,'owner',{expectedVersion:0,kind:'corrected',label:'record_corrected'},110).status,'invalid');
 assert.equal(planFairReview(initial,'assigned_driver',{expectedVersion:0,kind:'explanation',label:'other',note:'x\u202Ey'},110).status,'invalid');
});