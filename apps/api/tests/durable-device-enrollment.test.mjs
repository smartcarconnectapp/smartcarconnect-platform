import assert from 'node:assert/strict';
import { test } from 'node:test';
import { handleDurableDevice,createClosedGpsDurableDeviceStore } from '../dist/b09-durable-device.js';
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const route='/api/b09/durable-device/';
async function run(store,action,data,verified,method='POST'){
 let status;let json;let headers;
 const res={writeHead:(code,h)=>{status=code;headers=h;},end:raw=>{json=JSON.parse(raw);}};
 const handled=await handleDurableDevice({url:route+action,headers:{authorization:'Bearer web-session'},method},res,store,async()=>data,{verify:async()=>verified});
 assert.equal(handled,true);assert.equal(headers['Cache-Control'],'no-store');
 return {status,json};
}
test('closed by default, closed for coexistence with prior test workflows; no query when disabled',async()=>{
 const q=async()=>{throw Error('unexpected query')};
 for(const prior of ['SCC_B01_ANDROID_ENABLED','SCC_B09_OWNER_TRIAL_ENABLED','SCC_B09_ACCOUNT_ENROLL_ENABLED']){
  assert.equal(createClosedGpsDurableDeviceStore({SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true',[prior]:'true'},q),undefined);
 }
 assert.deepEqual(await run(createClosedGpsDurableDeviceStore({},q),'claim',{},null),{status:404,json:{status:'unavailable'}});
});
test('issue binds authenticated session to exact DB scope; rejects client identity and stale session',async()=>{
 const calls=[];
 const store=createClosedGpsDurableDeviceStore({SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true'},async(sql,args)=>{calls.push({sql,args});return {rows:[{result:true}]};});
 const who={kind:'verified',subject:id(1),sessionId:id(2)};
 const body={attempt:id(3),vehicle:id(4),scope:id(5),period:id(6),kind:'PERSONAL',fleetUse:null,challenge:'a'.repeat(64)};
 assert.equal((await run(store,'issue',{...body,subject:id(99)},who)).status,400);
 assert.equal((await run(store,'issue',body,{kind:'rejected'})).status,401);
 assert.equal((await run(store,'issue',body,who)).status,200);
 assert.equal(calls.length,1);
 assert.match(calls[0].sql,/b09_durable_android_issue_scope/);
 assert.deepEqual(calls[0].args,[id(1),id(2),id(4),'PERSONAL',id(5),id(6),null,id(3),'a'.repeat(64)]);
});
test('account revoke uses verified subject and current session; denied and missing device have same response',async()=>{
 const calls=[];
 const store=createClosedGpsDurableDeviceStore({SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true'},async(sql,args)=>{calls.push({sql,args});return {rows:[{result:args[2]===id(3)}]};});
 const who={kind:'verified',subject:id(1),sessionId:id(2)};
 assert.equal((await run(store,'revoke',{device:id(3)},null)).status,503);
 assert.equal((await run(store,'revoke',{device:id(3),session:id(8)},who)).status,400);
 assert.equal((await run(store,'revoke',{device:id(4)},who)).status,404);
 assert.deepEqual((await run(store,'revoke',{device:id(3)},who)),{status:200,json:{status:'revoked'}});
 assert.equal(calls.length,2);
 assert.match(calls[1].sql,/b09_durable_android_revoke/);
 assert.deepEqual(calls[1].args,[id(1),id(2),id(3)]);
});

test('company driver enrollment opts in independently and keeps mixed fleet use outside this route',async()=>{
 const calls=[],query=async(sql,args)=>{calls.push({sql,args});return {rows:[{result:true}]};};
 const env={SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true'};
 const closed=createClosedGpsDurableDeviceStore(env,query);
 const open=createClosedGpsDurableDeviceStore({...env,SCC_B09_COMPANY_DRIVER_ENROLLMENT_ENABLED:'true'},query);
 const who={kind:'verified',subject:id(1),sessionId:id(2)};
 const body={attempt:id(3),vehicle:id(4),scope:id(5),period:id(6),kind:'COMPANY',fleetUse:null,challenge:'a'.repeat(64)};
 assert.equal((await run(closed,'issue',body,who)).status,400);
 assert.equal((await run(open,'issue',{...body,fleetUse:id(8)},who)).status,400);
 assert.equal(calls.length,0);
 assert.equal((await run(open,'issue',body,who)).status,200);
 assert.equal(calls.length,1);
 assert.match(calls[0].sql,/b09_company_driver_issue_scope/);
 assert.deepEqual(calls[0].args,[id(1),id(2),id(4),id(5),id(6),id(3),'a'.repeat(64)]);
});

test('one personal pilot requires an exact owner, car and ownership period; denies unissued claims and additional devices',async()=>{
 const calls=[];
 const subject=id(1),sessionId=id(2),vehicle=id(4),scope=id(5),period=id(6),attempt=id(3),device=id(7);
 const env={SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true',SCC_DURABLE_ANDROID_PERSONAL_PILOT:JSON.stringify({subject,vehicle,scope,period,validUntil:new Date(Date.now()+600_000).toISOString()})};
 const query=async(sql,args)=>{calls.push({sql,args});return {rows:[{result:sql.includes('claim_route')?device:sql.includes('enrollment_status')?'linked':sql.includes('durable_android_list')?[]:true}]}};
 const p=createClosedGpsDurableDeviceStore(env,query);
 assert.ok(p);
 const who={kind:'verified',subject,sessionId};
 const body={vehicle,scope,period};
 const issue={attempt,...body,kind:'PERSONAL',fleetUse:null,challenge:'a'.repeat(64)};
 const claim={attempt,verifier:'a'.repeat(43),device,deviceDigest:'b'.repeat(64)};
 assert.equal((await run(p,'pilot-available',body,{kind:'rejected'})).status,401);
 assert.equal((await run(p,'pilot-available',body,who)).status,200);
 assert.equal((await run(p,'pilot-available',{...body,vehicle:id(8)},who)).status,404);
 assert.equal((await run(p,'issue',issue,{...who,subject:id(8)})).status,403);
 assert.equal((await run(p,'issue',{...issue,period:id(8)},who)).status,403);
 assert.equal((await run(p,'claim',claim,null)).status,403);
 assert.equal(calls.length,0);
 assert.equal((await run(p,'issue',issue,who)).status,200);
 assert.equal((await run(p,'claim',{...claim,attempt:id(9)},null)).status,403);
 assert.equal((await run(p,'claim',claim,null)).status,200);
 assert.equal((await run(p,'claim',claim,null)).status,403);
 assert.equal((await run(p,'issue',{...issue,attempt:id(9)},who)).status,403);
 assert.equal((await run(p,'enrollment-status',{attempt},who)).json.status,'linked');
 assert.equal(calls.length,4);
 assert.equal(createClosedGpsDurableDeviceStore({...env,SCC_PERSONAL_PHONE_LOCATION_ENABLED:'true'},query),undefined);
 assert.equal(createClosedGpsDurableDeviceStore({...env,SCC_DURABLE_ANDROID_PERSONAL_PILOT:'{}'},query),undefined);
 assert.equal(createClosedGpsDurableDeviceStore({...env,SCC_DURABLE_ANDROID_PERSONAL_PILOT:JSON.stringify({subject,vehicle,scope,period,validUntil:new Date(Date.now()-1_000).toISOString()})},query),undefined);
});
test('a service restart cannot enroll a second phone when the account already has one',async()=>{
 const subject=id(1),vehicle=id(4),scope=id(5),period=id(6);
 const env={SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true',SCC_DURABLE_ANDROID_PERSONAL_PILOT:JSON.stringify({subject,vehicle,scope,period,validUntil:new Date(Date.now()+600_000).toISOString()})};
 const calls=[];
 const p=createClosedGpsDurableDeviceStore(env,async(sql)=>{calls.push(sql);return {rows:[{result:[{id:id(7)}]}]};});
 const issue={attempt:id(3),vehicle,scope,period,kind:'PERSONAL',fleetUse:null,challenge:'a'.repeat(64)};
 assert.equal((await run(p,'issue',issue,{kind:'verified',subject,sessionId:id(2)})).status,403);
 assert.equal(calls.length,1);
 assert.match(calls[0],/b09_durable_android_list/);
});