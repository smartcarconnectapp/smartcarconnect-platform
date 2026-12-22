import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {readFileSync} from 'node:fs';
import {handleOwnerAndroidDownload,readOwnerAndroidArtifact} from '../dist/owner-android-download.js';
const id=i=>'00000000-0000-4000-8000-'+String(i).padStart(12,'0');
const scope={kind:'PERSONAL',vehicleId:id(3),periodId:id(4),scopeId:id(5)};
const car={id:scope.vehicleId,periodId:scope.periodId,status:'ACTIVE'};
const originAuth={verify:async h=>h==='Bearer test'?{kind:'verified',subject:id(1),sessionId:id(2)}:{kind:'denied'}};
const rc3RouteFixture=Buffer.alloc(37272);rc3RouteFixture.write('signed candidate stub');
async function serve(t,{apk=rc3RouteFixture,personal,company,invited}={}){
 const app=createServer((req,res)=>void handleOwnerAndroidDownload(req,res,originAuth,personal,company,apk===null?undefined:apk,async req=>{
  const chunks=[];for await(const c of req)chunks.push(c);return JSON.parse(Buffer.concat(chunks));
 },invited));
 await new Promise(ok=>app.listen(0,'127.0.0.1',ok));t.after(()=>app.close());
 const url='http://127.0.0.1:'+app.address().port+'/api/vehicles/android-app';
 return (body,auth='Bearer test',suffix='',method='POST')=>fetch(url+suffix,{method,headers:{Authorization:auth,'Content-Type':'application/json'},
  ...(method==='POST'?{body:JSON.stringify(body)}:{})});
}
test('disabled route is closed; logged-out users cannot reach vehicle ownership lookup',async t=>{
 const closed=await serve(t,{apk:null});assert.equal((await closed({...scope,action:'download'})).status,404);
 let calls=0;const request=await serve(t,{personal:async()=>{calls++;return null;}});
 assert.equal((await request({...scope,action:'download'},'','')).status,401);
 assert.equal((await request({...scope,action:'download'},'Bearer test','?vehicle=override')).status,404);
 assert.equal((await request(null,'Bearer test','','GET')).status,405);
 assert.equal((await request({...scope,action:'download',role:'OWNER'})).status,400);
 assert.equal(calls,0);
});
test('personal owner receives attachment, but wrong scope, period, archived or unavailable ownership cannot',async t=>{
 let vehicles=[car];const request=await serve(t,{personal:async(subject,session,action)=>{assert.equal(subject,id(1));assert.equal(session,id(2));assert.equal(action,'list');return {status:'ready',garageId:scope.scopeId,vehicles};}});
 const check=await request({...scope,action:'check'});assert.deepEqual(await check.json(),{status:'ready'});
 const r=await request({...scope,action:'download'});
 assert.equal(r.status,200);assert.match(r.headers.get('content-disposition'),/attachment; filename="SmartCarConnect-Android-0.1.0-rc3.apk"/);
 assert.equal(r.headers.get('content-type'),'application/vnd.android.package-archive');
 assert.equal(r.headers.get('cache-control'),'private, no-store');
 assert.equal(r.headers.get('vary'),'Authorization');assert.deepEqual(Buffer.from(await r.arrayBuffer()),rc3RouteFixture);
 for(const other of [{vehicleId:id(33)},{periodId:id(44)},{scopeId:id(55)}])assert.equal((await request({...scope,...other,action:'download'})).status,403);
 vehicles=[{...car,status:'ARCHIVED'}];assert.equal((await request({...scope,action:'download'})).status,403);
});
test('company permits current owners and assigned drivers, not other fleet roles',async t=>{
 let role='OWNER', vehicles=[car];
 const request=await serve(t,{company:async(subject,session,p)=>{assert.equal(subject,id(1));assert.equal(session,id(2));assert.deepEqual(p,{action:'vehicles',organizationId:scope.scopeId,after:id(2)});return {status:'ready',role,vehicles};}});
 const q={...scope,kind:'COMPANY',action:'download'};
 assert.equal((await request(q)).status,200);
 for(const v of ['FLEET_MANAGER','FINANCE']){role=v;assert.equal((await request(q)).status,403);}
 role='DRIVER';assert.equal((await request(q)).status,200);
 vehicles=[];assert.equal((await request(q)).status,403);
 role='OWNER';vehicles=[{...car,fleetUseId:id(11),vehicleOwner:false}];assert.equal((await request(q)).status,403);
 vehicles=[{...car,fleetUseId:id(11),vehicleOwner:true}];assert.equal((await request(q)).status,200);
 vehicles=[{...car,periodId:id(11)}];assert.equal((await request(q)).status,403);
});
test('borrower can download only for the exact current invitation returned by the read-only policy',async t=>{
 const guest={...scope,kind:'PERSONAL_GUEST',action:'download'};
 let rows=[{invitationId:scope.scopeId,vehicleId:scope.vehicleId,periodId:scope.periodId,vehicle:'Tritron',privateValue:'not included'}];
 const request=await serve(t,{invited:async(subject,session)=>{assert.equal(subject,id(1));assert.equal(session,id(2));return rows;}});
 assert.equal((await request(guest)).status,200);
 const list=await request({action:'list-invited'});const x=await list.json();assert.equal(x.vehicles.length,1);assert.equal(x.vehicles[0].privateValue,undefined);
 assert.equal((await request({...guest,scopeId:id(77)})).status,403);
 assert.equal((await request({...guest,periodId:id(77)})).status,403);
 rows=[];assert.equal((await request(guest)).status,403);
});
test('reject download by default or with a missing/corrupt package; release fixture matches pinned bytes',()=>{
 assert.equal(readOwnerAndroidArtifact({}),undefined);
 assert.equal(readOwnerAndroidArtifact({SCC_ENV:'production',SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'true',SCC_ANDROID_RC3_B64_1:'AAAA'}),undefined);
 const artifact=process.env.TEST_SIGNED_ANDROID_RC3;
 if(!artifact)return;
 const raw=readFileSync(artifact);const b64=raw.toString('base64');
 const env={SCC_ENV:'production',SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'true'};
 for(let i=0;i<8;i++)env['SCC_ANDROID_RC3_B64_'+(i+1)]=b64.slice(6212*i,6212*(i+1));
 assert.deepEqual(readOwnerAndroidArtifact(env),raw);
 env.SCC_ANDROID_RC3_B64_2=(env.SCC_ANDROID_RC3_B64_2[0]==='A'?'B':'A')+env.SCC_ANDROID_RC3_B64_2.slice(1);
 assert.equal(readOwnerAndroidArtifact(env),undefined);
});

test('RC6 selection preserves owner authorization, download headers and pinning',async t=>{
 const artifact=process.env.TEST_SIGNED_ANDROID_RC6;
 if(!artifact)return;
 const raw=readFileSync(artifact),data=raw.toString('base64');
 const env={SCC_ENV:'production',SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'true',SCC_ANDROID_DOWNLOAD_RELEASE:'rc6'};
 for(let i=0;i<8;i++)env['SCC_ANDROID_RC6_B64_'+(i+1)]=data.slice(7000*i,7000*(i+1));
 const apk=readOwnerAndroidArtifact(env);assert.deepEqual(apk,raw);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_ANDROID_DOWNLOAD_RELEASE:'other'}),undefined);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_ANDROID_RC6_B64_2:'AAAA'}),undefined);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'false'}),undefined);
 const request=await serve(t,{apk,personal:async()=>({status:'ready',garageId:scope.scopeId,vehicles:[car]})});
 assert.equal((await request({...scope,action:'download'},'')).status,401);
 assert.equal((await request({...scope,vehicleId:id(99),action:'download'})).status,403);
 const response=await request({...scope,action:'download'});
 assert.equal(response.status,200);
 assert.equal(response.headers.get('content-disposition'),'attachment; filename="SmartCarConnect-Android-0.1.0-rc6.apk"');
 assert.equal(response.headers.get('content-length'),String(raw.length));
 assert.deepEqual(Buffer.from(await response.arrayBuffer()),raw);
});

test('RC13 signed artifact is pinned and an installed-device check remains private',async t=>{
 const path=process.env.TEST_SIGNED_ANDROID_RC13;
 if(!path){t.skip('Signed RC13 fixture not supplied');return;}
 const raw=readFileSync(path), b64=raw.toString('base64');
 const env={SCC_ENV:'production',SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'true',SCC_ANDROID_DOWNLOAD_RELEASE:'rc13'};
 for(let i=0;i<10;i++)env['SCC_ANDROID_RC13_B64_'+(i+1)]=b64.slice(i*7000,(i+1)*7000);
 const apk=readOwnerAndroidArtifact(env);
 assert.deepEqual(apk,raw);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_ANDROID_RC13_B64_10:'AAAA'}),undefined);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'false'}),undefined);
 const request=await serve(t,{apk,personal:async()=>({status:'ready',garageId:scope.scopeId,vehicles:[car]})});
 assert.equal((await request({...scope,action:'check'},'')).status,401);
 assert.equal((await request({...scope,vehicleId:id(99),action:'check'})).status,403);
 assert.deepEqual(await (await request({...scope,action:'check'})).json(),{status:'ready',release:'rc13'});
 const response=await request({...scope,action:'download'});
 assert.equal(response.headers.get('content-disposition'),'attachment; filename="SmartCarConnect-Android-0.1.0-rc13.apk"');
 assert.deepEqual(Buffer.from(await response.arrayBuffer()),raw);
});
test('RC15 exact Huawei-tested signed artifact is pinned; owner and invited guest retain scoped downloads',async t=>{
 const path=process.env.TEST_SIGNED_ANDROID_RC15;
 if(!path){t.skip('Signed RC15 fixture not supplied');return;}
 const raw=readFileSync(path),b64=raw.toString('base64');
 const env={SCC_ENV:'production',SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'true',SCC_ANDROID_DOWNLOAD_RELEASE:'rc15'};
 for(let i=0;i<11;i++)env['SCC_ANDROID_RC15_B64_'+(i+1)]=b64.slice(i*7000,(i+1)*7000);
 const apk=readOwnerAndroidArtifact(env);assert.deepEqual(apk,raw);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_ANDROID_RC15_B64_11:'AAAA'}),undefined);
 assert.equal(readOwnerAndroidArtifact({...env,SCC_OWNER_ANDROID_DOWNLOAD_ENABLED:'false'}),undefined);
 const request=await serve(t,{apk,personal:async()=>({status:'ready',garageId:scope.scopeId,vehicles:[car]}),
  invited:async()=>[{invitationId:scope.scopeId,vehicleId:scope.vehicleId,periodId:scope.periodId,vehicle:'fixture'}]});
 for(const kind of ['PERSONAL','PERSONAL_GUEST']){
  const q={...scope,kind,action:'check'};
  assert.equal((await request(q,'')).status,401);
  assert.equal((await request({...q,periodId:id(99)})).status,403);
  assert.deepEqual(await (await request(q)).json(),{status:'ready',release:'rc15'});
  const response=await request({...q,action:'download'});
  assert.equal(response.headers.get('content-disposition'),'attachment; filename="SmartCarConnect-Android-0.1.0-rc15.apk"');
  assert.equal(response.headers.get('content-length'),String(raw.length));
  assert.deepEqual(Buffer.from(await response.arrayBuffer()),raw);
 }
});
