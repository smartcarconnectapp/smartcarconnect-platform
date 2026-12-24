import test from 'node:test';
import assert from 'node:assert/strict';
import {handleHomeShareHandoff} from '../src/home-share-handoff.ts';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
import {createOwnerPositionHistory} from '../dist/owner-position-history.js';
import {createOwnerStationaryAlerts} from '../dist/owner-stationary-alerts.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={kind:'PERSONAL',vehicleId:id(3),periodId:id(4),scopeId:id(5)};
const known={...scope,action:'start',audienceOwnerId:null};
test('M95 offer only after an authenticated claim, flag and active verified route',async()=>{
 for(const [enabled,offer,action] of [[false,true,'start'],[true,false,'start'],[true,true,'start'],[true,true,'stop']]){
  let out,code,queries=[];
  await handleHomeShareHandoff({method:'POST',headers:{authorization:'Bearer sccad1.'+id(1)+'.'+'a'.repeat(43)}},{writeHead(x){code=x},end(x){out=JSON.parse(x)}},'claim',undefined,async(sql,args)=>{
   queries.push(sql);return {rows:[{result:sql.includes('routine_claim')?offer:{...known,action}}]};
  },async()=>({requestId:id(2)}),id(8),false,false,()=>true,enabled);
  assert.equal(code,200);assert.equal(out.command.edgeArchiveVersion,action==='start'?1:undefined);
  assert.equal(out.command.routineRouteVersion,enabled&&offer&&action==='start'?1:undefined);
  assert.equal(queries.length,enabled&&action==='start'?2:1);
 }
});
test('M95 consent route is opt-in and batch wrapper keeps both existing alert paths',async()=>{
 const queries=[],seen=[];
 const query=async(sql,params)=>{queries.push([sql,params]);return {rows:[{result:{status:'ready',accepted:4,routinePushPending:true,speedPushPending:true,stopPushPending:true}}]};};
 const s={...scope,shareId:id(6)};delete s.kind;
 const normal=createPersonalPhoneLocationStore(query,'personal',false,false,true,false,()=>true,true);
 assert.equal((await normal(id(1),'digest','start-edge-v1',s,{routineNoticePolicy:'ROUTINE_ROUTE_V1'})).status,'denied');
 assert.equal(queries.length,0);
 const route=createPersonalPhoneLocationStore(query,'personal',false,false,true,false,()=>true,true,x=>seen.push('speed:'+x),x=>seen.push('stop:'+x),true,x=>seen.push('route:'+x));
 await route(id(1),'digest','start-edge-v1',s,{archiveConsent:true,consent:true,permission:true,routineNoticePolicy:'ROUTINE_ROUTE_V1'});
 assert.match(queries.at(-1)[0],/gps_routine_start_v1/);
 await route(id(1),'digest','batch-speed-v1',s,{events:[]});
 assert.match(queries.at(-1)[0],/gps_routine_batch_v1/);assert.deepEqual(queries.at(-1)[1].slice(-2),[true,true]);
 assert.deepEqual(seen.sort(),['route:'+s.shareId,'speed:'+s.shareId,'stop:'+s.shareId]);
});
test('M95 owner history default closed and inbox merge isolates routine query failure',async()=>{
 const calls=[];
 const q=async(sql,args)=>{calls.push([sql,args]);if(sql.includes('routine_inbox'))throw Error('isolated');return {rows:[{result:{status:'ready',events:[{kind:'stationary',id:id(9),observedAt:'2026-12-24T12:00:00.000Z'}]}}]};};
 assert.equal(createOwnerPositionHistory(q,true).routineRoute,undefined);
 const route=createOwnerPositionHistory(q,true,false,()=>true,true);
 await route.routineRoute(id(1),id(2),scope,{action:'list'},false);assert.match(calls.at(-1)[0],/gps_routine_route_owner_v1/);
 const inbox=createOwnerStationaryAlerts(q,false,false,true);
 const r=await inbox(id(1),id(2),{action:'inbox'});assert.equal(r.events.length,1);
});
