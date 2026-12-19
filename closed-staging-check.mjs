import assert from 'node:assert/strict';
import { createApi } from './apps/api/dist/server.js';
import { createStagingDurablePool, assertStagingDatabaseUrl } from './apps/api/dist/b09-staging-boundary.js';
const x=new URL('postgresql://scc_b09_staging_device.mnoevtwjngysachswivj:fixture@aws-1-ap-southeast-1.pooler.supabase.com:5432/postgres');
assert.doesNotThrow(()=>assertStagingDatabaseUrl(x.href,'scc_b09_staging_device'));
for(const value of [x.href.replace('mnoevtwjngysachswivj','dlgqnjsyseshrsetdvte'),x.href+'?sslmode=disable',x.href.replace('aws-1-ap-southeast-1.pooler.supabase.com','example.test')]) assert.throws(()=>assertStagingDatabaseUrl(value,'scc_b09_staging_device'));
assert.equal(createStagingDurablePool({SCC_ENV:'dev',SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true'}),undefined);
assert.equal(createStagingDurablePool({SCC_ENV:'b09-staging',SCC_AUTH_URL:'https://mnoevtwjngysachswivj.supabase.co',SCC_B01_ANDROID_ENABLED:'true',SCC_DURABLE_ANDROID_ENROLLMENT_ENABLED:'true'}),undefined);
const health=async()=>({status:'ready'});
async function withServer(db,check){
 const server=createApi(db,'isolated');
 try{
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  await check('http://127.0.0.1:'+server.address().port);
 } finally {await new Promise(resolve=>server.close(resolve));}
}
await withServer({health},async(base)=>{
 assert.equal((await fetch(base+'/api/b09/durable-device/issue',{method:'POST'})).status,404);
 assert.equal((await fetch(base+'/.well-known/assetlinks.json')).status,404);
});
await withServer({health,stagingDeviceLinks:true},async(base)=>{
 const r=await fetch(base+'/.well-known/assetlinks.json');
 assert.equal(r.status,200);assert.equal((await r.json())[0].target.package_name,'app.smartcarconnect.b09stagingdevice');
 assert.equal((await fetch(base+'/api/b09/durable-device/claim',{method:'POST'})).status,404);
 assert.equal((await fetch(base+'/b09/durable-android')).status,200);
});
console.log('PASS: exact Staging DB boundary, default-off device routes, opt-in stage-only App Links');
