import test from 'node:test';
import assert from 'node:assert/strict';
import {roadGapReview} from '../dist/road-gap.js';
import {createRouteSuggester} from '../dist/route-suggestion.js';

const scope=['subject','session','vehicle','period','observed'];
const anchors=[[15.01,100],[15.055,100]];
const detour=[anchors[0],[15.01,100.014],[15.055,100.014],anchors[1]];
const sample={key:'f'.repeat(64),direct:5004,seconds:1200,anchors};
function fixture(pair=sample,stale=false){
 const writes=[],reads=[];
 const query=async(sql,params)=>{
  assert.match(sql,/road_gap_review_v1/);
  assert.deepEqual(params.slice(0,5),scope);
  if(params[5]===null){reads.push(1);return {rows:[{result:pair}]};}
  writes.push(params.slice(5));return {rows:[{result:stale?null:{applied:true}}]};
 };
 return {writes,reads,query};
}
test('private router adapter, exact endpoints, only a scalar replaces a bridge',async()=>{
 const db=fixture();
 let received;
 const router=createRouteSuggester({SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-loopback'},
 async url=>{
  received=String(url);
  return new Response(JSON.stringify({code:'Ok',routes:[{geometry:{type:'LineString',coordinates:detour.map(([lat,lng])=>[lng,lat])}}],waypoints:anchors.map(([lat,lng])=>({location:[lng,lat]}))}),{headers:{'content-type':'application/json'}});
 },'history');
 assert(await roadGapReview(db.query,router)(scope));assert.match(received,/127\.0\.0\.1/);
 assert.equal(db.writes.length,1);
 assert.equal(db.writes[0][0],sample.key);assert.equal(db.writes[0].length,2);
 assert(db.writes[0][1]>7900&&db.writes[0][1]<8100);
});
for(const [name,line] of Object.entries({
 noRoute:null,short:[anchors[0]],reversed:anchors.slice().reverse(),wrongStart:[[15,100],anchors[1]],
 wrongEnd:[anchors[0],[16,100]],invalid:[anchors[0],[NaN,1],anchors[1]],long:[anchors[0],[16,101],anchors[1]]
})){
 test('fallback without writing: '+name,async()=>{
  const db=fixture();assert.equal(await roadGapReview(db.query,async()=>line)(scope),false);assert.equal(db.writes.length,0);
 });
}
test('no router or no permission: never route',async()=>{
 const db=fixture(null);let calls=0;
 assert.equal(await roadGapReview(db.query,undefined)(scope),false);assert.equal(db.reads.length,0);
 assert.equal(await roadGapReview(db.query,async()=>{calls++;return detour})(scope),false);
 assert.equal(calls,0);
});
test('excess speed, stale context, transport error and timeout keep baseline',async()=>{
 for(const suggest of [async()=>{throw Error()},async()=>new Promise(()=>{})]){
  const db=fixture();assert.equal(await roadGapReview(db.query,suggest,20)(scope),false);assert.equal(db.writes.length,0);
 }
 const fast=fixture({...sample,seconds:100});assert.equal(await roadGapReview(fast.query,async()=>detour)(scope),false);assert.equal(fast.writes.length,0);
 const expired=fixture(sample,true);assert.equal(await roadGapReview(expired.query,async()=>detour)(scope),false);
});
test('overlapping owner reads do not start competing router requests',async()=>{
 const db=fixture();const run=roadGapReview(db.query,async()=>detour);
 assert.deepEqual(await Promise.all([run(scope),run(scope)]),[true,false]);assert.equal(db.writes.length,1);
});
