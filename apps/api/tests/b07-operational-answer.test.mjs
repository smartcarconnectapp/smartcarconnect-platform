import assert from 'node:assert/strict';
import {test} from 'node:test';
import {buildOperationalAnswer} from '../dist/b07-operational-answer.js';
const ready={nowMs:1000,tracking:'active',visibility:{state:'current',observedAtMs:900,validUntilMs:1200},
 routeMode:'routine',routeCheck:'within',routeValidUntilMs:1200,review:[],cost:null};
test('good current evidence is not generalized to cost, vehicle position or ignored gaps',()=>{
 const r=buildOperationalAnswer(ready);
 assert.equal(r.operational,'recent_operational_evidence');assert.equal(r.source,'phone_only');assert.equal(r.cost,'unknown');
 assert.equal(buildOperationalAnswer({...ready,routeCheck:'unknown'}).operational,'unknown');
 assert.equal(buildOperationalAnswer({...ready,visibility:{...ready.visibility,validUntilMs:1000}}).operational,'unknown');
});
test('inactive is intentional only and never suppresses a genuine review',()=>{
 assert.equal(buildOperationalAnswer({...ready,tracking:'intentionally_inactive',visibility:null}).operational,'intentionally_inactive');
 const f={topic:'route_review',key:'episode',state:'open',observedAtMs:950,validUntilMs:1100};
 const r=buildOperationalAnswer({...ready,tracking:'intentionally_inactive',review:[f,{...f,observedAtMs:960}]});
 assert.equal(r.operational,'attention');assert.equal(r.attention.length,1);assert.equal('key' in r.attention[0],false);
 assert.equal(buildOperationalAnswer({...ready,review:[f,{...f,observedAtMs:970,state:'resolved'}]}).attention.length,0);
});
test('free route needs no route match; pending review and partial cash remain distinct',()=>{
 assert.equal(buildOperationalAnswer({...ready,routeMode:'free',routeCheck:'unknown'}).operational,'recent_operational_evidence');
 assert.equal(buildOperationalAnswer({...ready,routeCheck:'review'}).operational,'attention');
 const cost={periodFromMs:0,periodToMs:900,validUntilMs:1100,verifiedCash:true,completeDistance:false};
 assert.equal(buildOperationalAnswer({...ready,cost}).cost,'cash_only');
});