import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createApi} from '../../apps/api/dist/server.js';
const uid='d31acffe-7777-4000-b000-000000000001';
const trial='d31acffe-7777-4000-b000-000000000002';
const session='d31acffe-7777-4000-b000-000000000003';
const seen=[];
const svc={
 account:async(...args)=>{
  seen.push(args);
  return args[0]==='latest'?{status:'ready',latest:null,sharingState:'stopped'}:{status:'ready',vehicles:[]};
 },
 work:{enrollment:async()=>{throw Error('Legacy enrollment handler cannot be reached');},
 work:async(...args)=>{seen.push(args);return {status:'ready',validUntil:'2026-12-19T00:00:00+00:00',controlRevision:0,vehicleLabel:'Mitsubishi Tritron'};}}
};
const identity={verify:async h=>h==='Bearer owner-fixture'?{kind:'verified',subject:uid,sessionId:session}:{kind:'unauthorized'}};
const run=async (enabled,fn)=>{
 const api=createApi({health:async()=>({status:'ready'}),...(enabled?{b09OwnerTrial:svc}:{})},'owner-trial-test',identity);
 api.listen(0,'127.0.0.1');await once(api,'listening');
 try{await fn('http://127.0.0.1:'+api.address().port);}finally{await new Promise(resolve=>api.close(resolve));}
};
const post=(origin,path,body,token)=>fetch(origin+path,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
await run(false,async base=>{
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{},'owner-fixture')).status,404);
 assert.equal((await post(base,'/api/b09/owner-work/verify',{})).status,404);
 assert.equal((await fetch(base+'/.well-known/assetlinks.json')).status,404);
 assert.equal((await fetch(base+'/b09/owner-open')).status,404);
});
await run(true,async base=>{
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{})).status,401);
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{actorId:uid},'owner-fixture')).status,400);
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{},'owner-fixture')).status,200);
 assert.deepEqual(seen[0].slice(0,3),['vehicles',uid,session]);
 const device=['b01d',uid,trial,'A'.repeat(43)].join('.');
 assert.equal((await post(base,'/api/b01/android/verify',{},device)).status,404);
 assert.equal((await post(base,'/api/b09/owner-work/issue',{},device)).status,404);
 const verified=await post(base,'/api/b09/owner-work/verify',{},device);
 assert.equal(verified.status,200);
 assert.equal((await verified.json()).vehicleLabel,'Mitsubishi Tritron');
 assert.equal(verified.headers.get('cache-control'),'no-store');
 assert.deepEqual(seen[1].slice(0,2),[uid,trial]);
 const latest=await post(base,'/api/b09/owner-trial/latest',{trialId:trial},'owner-fixture');
 assert.deepEqual(await latest.json(),{status:'ready',latest:null,sharingState:'stopped',apkAvailable:false});
 assert.equal(latest.headers.get('cache-control'),'no-store');
 const handoff=await fetch(base+'/b09/owner-open');
 assert.equal(handoff.status,200);
 assert.match(await handoff.text(),/smartcarconnect-platform\.vercel\.app/);
 assert.equal(handoff.headers.get('referrer-policy'),'no-referrer');
 assert.equal(seen.length,3,'browser fallback must not authorize, issue, or start');
 const missing=await post(base,'/api/b09/owner-trial/apk',{trialId:trial},'owner-fixture');
 assert.equal(missing.status,404);
 assert.equal((await post(base,'/api/b09/owner-trial/apk',{trialId:trial})).status,401);
 const dal=await (await fetch(base+'/.well-known/assetlinks.json')).json();
 assert.equal(dal[0].target.package_name,'app.smartcarconnect.b09ownertrial');
 const cb=await fetch(base+'/b09/owner-return');
 assert.equal(cb.status,200);
 assert.equal(cb.headers.get('content-security-policy'),"default-src 'none'");
});
const legacy=createApi({health:async()=>({status:'ready'}),b01:svc.work},'legacy-verify-fixture',identity);
legacy.listen(0,'127.0.0.1');await once(legacy,'listening');
try{
 const base='http://127.0.0.1:'+legacy.address().port;
 const device=['b01d',uid,trial,'A'.repeat(43)].join('.');
 const r=await post(base,'/api/b01/android/verify',{},device);
 assert.equal(r.status,200);
 assert.equal(Object.hasOwn(await r.json(),'vehicleLabel'),false,'owner-specific vehicle label must not leak into B01');
}finally{await new Promise(resolve=>legacy.close(resolve));}
console.log('B09_OWNER_TRIAL_HTTP_PASS');
