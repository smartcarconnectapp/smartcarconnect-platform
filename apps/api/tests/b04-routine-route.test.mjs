import assert from 'node:assert/strict';
import {test} from 'node:test';
import {evaluateRoutineRoute} from '../dist/b04-routine-route.js';
const when=10000000;
const profile={id:'v1',mode:'routine',effectiveFromMs:0,effectiveToMs:when+600000,routes:[
 {id:'r1',toleranceMeters:120,coordinates:[{latitude:13,longitude:100},{latitude:13,longitude:100.01}]},
 {id:'r2',toleranceMeters:120,coordinates:[{latitude:13.01,longitude:100},{latitude:13.01,longitude:100.01}]}]};
const pair=(lat=13)=>[
 {id:'one',sourceId:'phone',sessionId:'work',occurredAtMs:when-300000,latitude:lat,longitude:100.003,accuracyMeters:10},
 {id:'two',sourceId:'phone',sessionId:'work',occurredAtMs:when,latitude:lat,longitude:100.005,accuracyMeters:10}];
const policy={minCoverageMs:180000,maxGapMs:420000,maxAccuracyMeters:30};
const calc=(p,fixes,exceptions=[])=>evaluateRoutineRoute(p,fixes,exceptions,policy,when);
test('single, multiple and free profiles avoid unnecessary route reviews',()=>{
 assert.equal(calc({...profile,routes:[profile.routes[0]]},pair()).status,'within');
 assert.equal(calc(profile,pair(13.01)).status,'within');
 assert.equal(calc({...profile,mode:'free'},pair(13.1)).status,'free_mode');
});
test('accuracy overlap, gaps and changes in source stay unknown',()=>{
 assert.equal(calc(profile,pair(13.0011)).status,'unknown');
 const fixes=pair(13.1);fixes[0].sourceId='another';
 assert.equal(calc(profile,fixes).status,'unknown');
 fixes[0].sourceId='phone';fixes[0].occurredAtMs-=300000;
 assert.equal(calc(profile,fixes).status,'unknown');
});
test('material deviation produces a stable review, not a finding of fault',()=>{
 const fixes=pair(13.1),result=calc(profile,fixes);
 assert.equal(result.status,'review');
 assert.equal(calc(profile,[fixes[1],fixes[0],fixes[0]]).reviewKey,result.reviewKey);
 const allowed=calc(profile,fixes,[{id:'approved',profileId:'v1',fromMs:when-600000,toMs:when+60000}]);
 assert.equal(allowed.status,'exception');assert.deepEqual(allowed.evidenceIds,result.evidenceIds);
 assert.equal(calc(profile,fixes,[{id:'past',profileId:'v1',fromMs:when-600000,toMs:when}]).status,'review');
});
