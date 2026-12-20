import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
import {createOwnerVehicleLocationStore} from '../dist/owner-vehicle-location.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const subject=id(1),sessionId=id(2),device=id(3);
const scope={vehicleId:id(4),periodId:id(5),scopeId:id(6)}, shareId=id(7);
const identity={verify:async h=>h==='Bearer owner-fixture'?{kind:'verified',subject,sessionId}:{kind:'unauthorized'}};
const deviceHeader='Bearer sccad1.'+device+'.'+'a'.repeat(43);
const now='2026-01-01T00:00:00.000Z',end='2026-01-01T00:15:00.000Z';
const ownerPath='/api/vehicles/company-owner-location',phonePath='/api/vehicles/company-phone-location';
async function withApi(db,fn){
 const api=createApi({health:async()=>({status:'ready'}),...db},'company-local',identity);
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 try{
  const call=(path,data,authorization)=>fetch('http://127.0.0.1:'+api.address().port+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:authorization??''},body:JSON.stringify(data)});
  await fn(call);
 }finally{await new Promise(resolve=>api.close(resolve));}
}
test('distinct company routes are default closed with no owner or personal fallback',async()=>withApi({
 ownerVehicleLocation:async()=>{assert.fail('company view must not fall back to old owner reader');},
 personalPhoneLocation:async()=>{assert.fail('company handset must not fall back to personal writer');},
},async call=>{
 assert.equal((await call(ownerPath,scope,'Bearer owner-fixture')).status,404);
 assert.equal((await call(phonePath,{...scope,shareId,action:'stop'},deviceHeader)).status,404);
}));
test('company handset binds exact scope to dedicated RPC, requires consent and exposes no hidden fields',async()=>{
 let calls=0;
 const companyPhoneLocation=createPersonalPhoneLocationStore(async(sql,args)=>{
  calls++;assert.match(sql,/\bb09_company_phone_location_for_vehicle\(/);
  assert.deepEqual([args[0],...args.slice(2)],[device,'start',shareId,scope.vehicleId,scope.periodId,scope.scopeId,'{"consent":true,"permission":true}']);
  return {rows:[{result:{status:'ready',endsAt:end,serverNow:now,latitude:9,assignmentId:id(8)}}]};
 },'company');
 await withApi({companyPhoneLocation},async call=>{
  const data={...scope,shareId,action:'start',consent:true,permission:true};
  assert.equal((await call(phonePath,{...data,consent:false},deviceHeader)).status,403);
  assert.equal((await call(phonePath,{...data,assignmentId:id(8)},deviceHeader)).status,400);
  assert.equal((await call(phonePath,data,'Bearer owner-fixture')).status,401);
  const ok=await call(phonePath,data,deviceHeader);
  assert.equal(ok.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(await ok.json(),{status:'ready',sharingState:'sharing',endsAt:end,serverNow:now});
 });assert.equal(calls,1);
});
test('company map selects only verified exact company owner projection and drops non-map fields',async()=>{
 let nextKind='COMPANY';let calls=0;
 const companyOwnerLocation=createOwnerVehicleLocationStore(async(sql,args)=>{
  calls++;assert.match(sql,/\bb09_company_owner_location\(/);assert.deepEqual(args,[subject,sessionId,scope.vehicleId,scope.periodId,scope.scopeId]);
  return {rows:[{result:{status:'ready',view:'owner',scope:{kind:nextKind,...scope},sharingState:'stopped',latest:{latitude:9},deviceId:device}}]};
 },false,'company');
 await withApi({companyOwnerLocation},async call=>{
  assert.equal((await call(ownerPath,scope,'Bearer driver-fixture')).status,401);
  const ok=await call(ownerPath,scope,'Bearer owner-fixture');
  assert.equal(ok.status,200);
  assert.deepEqual(await ok.json(),{status:'ready',view:'owner',scope:{kind:'COMPANY',...scope},sharingState:'stopped',latest:null});
  nextKind='PERSONAL';
  assert.equal((await call(ownerPath,scope,'Bearer owner-fixture')).status,503);
 });assert.equal(calls,2);
});
