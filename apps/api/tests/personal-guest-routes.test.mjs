import test from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createPersonalPhoneLocationStore} from '../dist/personal-phone-location.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const body={shareId:id(1),vehicleId:id(2),periodId:id(3),scopeId:id(4)};
const device='Bearer sccad1.'+id(5)+'.'+'a'.repeat(43);
const path='/api/vehicles/personal-guest-phone-location';
async function withApi(db,run){
 const api=createApi({health:async()=>({status:'ready'}),...db},'guest-local');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 try{return await run((data,headers)=>fetch('http://127.0.0.1:'+api.address().port+path,{method:'POST',headers:{Authorization:headers??device,'Content-Type':'application/json'},body:JSON.stringify(data)}));}
 finally{await new Promise(r=>api.close(r));}
}
test('guest disclosure is closed by default and never falls through to personal writer',async()=>withApi({personalPhoneLocation:()=>{assert.fail('fallback');}},async call=>assert.equal((await call({...body,action:'audience'})).status,404)));
test('guest disclosure uses verified device and exact invitation; only the named owner fields leave the store',async()=>{
 const calls=[];
 const adapter=createPersonalPhoneLocationStore(async(sql,args)=>{
  calls.push([sql,args]);
  return {rows:[{result:{status:'ready',audienceOwnerId:id(6),ownerLabel:'Fixture Owner',latitude:1,privateName:'hidden'}}]};
 },'personal-guest');
 await withApi({personalGuestPhoneLocation:adapter},async call=>{
  assert.equal((await call({...body,action:'audience'},'Bearer web-account')).status,401);
  assert.equal((await call({...body,action:'audience',audienceOwnerId:id(6)})).status,400);
  assert.equal((await call({...body,action:'start',consent:true,permission:true})).status,400);
  assert.equal((await call({...body,action:'start',consent:false,permission:true,audienceOwnerId:id(6)})).status,403);
  const r=await call({...body,action:'audience'});
  assert.deepEqual(await r.json(),{status:'ready',audienceOwnerId:id(6),ownerLabel:'Fixture Owner'});
  assert.equal(r.headers.get('cache-control'),'private, no-store');
 });
 assert.equal(calls.length,1); assert.match(calls[0][0],/b09_personal_guest_phone_location/);
 assert.deepEqual(calls[0][1].slice(2),['audience',body.shareId,body.vehicleId,body.periodId,body.scopeId,'{}']);
});
test('guest affirmative start binds the disclosed owner separately from the invitation URL',async()=>withApi({personalGuestPhoneLocation:async(_d,_dg,a,s,p)=>{
 assert.equal(a,'start');assert.equal(s.scopeId,body.scopeId);assert.deepEqual(p,{consent:true,permission:true,audienceOwnerId:id(6)});
 return {status:'ready',endsAt:'2026-01-01T00:05:00.000Z',serverNow:'2026-01-01T00:00:00.000Z'};
}},async call=>assert.equal((await call({...body,action:'start',consent:true,permission:true,audienceOwnerId:id(6)})).status,200)));
