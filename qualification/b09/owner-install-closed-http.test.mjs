import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createHash} from 'node:crypto';
import {createApi} from '../../apps/api/dist/server.js';
import {createB09OwnerInstall} from '../../apps/api/dist/b09-owner-install.js';

const subject='d31acffe-7777-4000-b000-000000000001';
const session='d31acffe-7777-4000-b000-000000000002';
const other='d31acffe-7777-4000-b000-000000000003';
const scope={kind:'COMPANY',organizationId:'d31acffe-7777-4000-b000-000000000004',vehicleId:'d31acffe-7777-4000-b000-000000000005',periodId:'d31acffe-7777-4000-b000-000000000006',fleetUseId:'d31acffe-7777-4000-b000-000000000007'};
const digest='c35a72603b4c411842eb32c3c6f8ac4a31f4f47f54b4348f953ece7543b6f7a2';
let now=Date.parse('2026-12-19T02:00:00Z'),role='OWNER',live=true,queries=[];
const env={SCC_ENV:'dev',SCC_B09_OWNER_INSTALL_ENABLED:'true',SCC_B09_OWNER_TRIAL_APK_SHA256:digest,
 SCC_B09_OWNER_INSTALL_PERMIT:JSON.stringify({subject,scope,expiresAt:'2026-12-19T03:00:00Z'})};
const db=async(sql,params)=>{queries.push({sql,params});return {rows:[{result:live?{status:'ready',role,vehicles:[{id:scope.vehicleId,periodId:scope.periodId,fleetUseId:scope.fleetUseId}]}:{status:'denied'}}]};};
const identity={verify:async auth=>auth==='Bearer fixture-owner'?{kind:'verified',subject,sessionId:session}:
 auth==='Bearer fixture-other'?{kind:'verified',subject:other,sessionId:session}:{kind:'unauthorized'}};
assert.equal(createB09OwnerInstall({...env,SCC_ENV:'production'},db,()=>now),undefined);
assert.equal(createB09OwnerInstall({...env,SCC_B09_OWNER_TRIAL_ENABLED:'true'},db,()=>now),undefined);
assert.equal(createB09OwnerInstall({...env,SCC_B01_ANDROID_ENABLED:'true'},db,()=>now),undefined);
assert.equal(createB09OwnerInstall({...env,SCC_B09_OWNER_INSTALL_PERMIT:'{}'},db,()=>now),undefined);
const run=async(cfg,fn)=>{
 const install=createB09OwnerInstall(cfg,db,()=>now);
 const api=createApi({health:async()=>({status:'ready'}),b09OwnerInstall:install},'owner-install-test',identity);
 api.listen(0,'127.0.0.1');await once(api,'listening');
 const base='http://127.0.0.1:'+api.address().port;
 try {await fn(base);}finally{await new Promise(resolve=>api.close(resolve));}
};
const post=(base,path,body={scope},token='fixture-owner')=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
await run(env,async base=>{
 assert.equal((await post(base,'/api/b09/owner-install/status',{scope},'')).status,401);
 assert.equal((await post(base,'/api/b09/owner-install/apk',{scope},'fixture-other')).status,403);
 assert.equal((await post(base,'/api/b09/owner-install/status',{scope:{...scope,periodId:other}})).status,403);
 assert.equal((await post(base,'/api/b09/owner-install/status',{scope:{...scope,extra:true}})).status,400);
 assert.equal(queries.length,0,'no database query for wrong owner, scope or malformed body');
 role='DRIVER';
 assert.equal((await post(base,'/api/b09/owner-install/status')).status,403);
 role='OWNER';live=false;
 assert.equal((await post(base,'/api/b09/owner-install/apk')).status,403);
 live=true;
 assert.deepEqual(await (await post(base,'/api/b09/owner-install/status')).json(),{status:'ready',apkAvailable:true});
 const dl=await post(base,'/api/b09/owner-install/apk');
 assert.equal(dl.status,200);
 assert.equal(dl.headers.get('cache-control'),'no-store');
 assert.equal(dl.headers.get('content-type'),'application/vnd.android.package-archive');
 assert.equal(createHash('sha256').update(Buffer.from(await dl.arrayBuffer())).digest('hex'),digest);
 assert.equal((await fetch(base+'/api/b09/owner-install/apk')).status,405);
 const dal=await fetch(base+'/.well-known/assetlinks.json');
 assert.equal(dal.status,200);
 assert.equal((await dal.json())[0].target.package_name,'app.smartcarconnect.b09ownertrial');
 assert.equal((await fetch(base+'/b09/owner-open')).status,404);
 for(const p of ['/api/b09/owner-trial/authorize','/api/b09/owner-trial/redeem','/api/b09/owner-work/verify','/api/b09/owner-work/start','/api/b09/owner-work/ingest'])
  assert.equal((await post(base,p,{})).status,404);
 assert(queries.every(x=>x.sql.startsWith('SELECT scc.a17_fleet')&&JSON.parse(x.params[2]).action==='vehicles'));
 now+=3600_000;
 assert.equal((await post(base,'/api/b09/owner-install/status')).status,404);
 assert.equal((await fetch(base+'/.well-known/assetlinks.json')).status,404);
});
now=Date.parse('2026-12-19T02:00:00Z');
await run({...env,SCC_B09_OWNER_TRIAL_APK_SHA256:'0'.repeat(64)},async base=>{
 assert.deepEqual(await (await post(base,'/api/b09/owner-install/status')).json(),{status:'ready',apkAvailable:false});
 assert.equal((await post(base,'/api/b09/owner-install/apk')).status,404);
});
console.log('B09_DEV_INSTALL_ONLY_SIGNED_APK_AND_GPS_CLOSED_HTTP_PASS');
