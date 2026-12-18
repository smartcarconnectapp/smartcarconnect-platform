import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createApi} from '../../apps/api/dist/server.js';
const uid='d31acffe-7777-4000-b000-000000000001';
const trial='d31acffe-7777-4000-b000-000000000002';
const session='d31acffe-7777-4000-b000-000000000003';
const seen=[];
const svc={
 account:async(...args)=>{seen.push(args);return {status:'ready',vehicles:[]};},
 work:{enrollment:async()=>{throw Error('Legacy enrollment handler cannot be reached');},
 work:async(...args)=>{seen.push(args);return {status:'ready',validUntil:'2026-12-19T00:00:00+00:00',controlRevision:0};}}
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
});
await run(true,async base=>{
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{})).status,401);
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{actorId:uid},'owner-fixture')).status,400);
 assert.equal((await post(base,'/api/b09/owner-trial/vehicles',{},'owner-fixture')).status,200);
 assert.deepEqual(seen[0].slice(0,3),['vehicles',uid,session]);
 const device=['b01d',uid,trial,'A'.repeat(43)].join('.');
 assert.equal((await post(base,'/api/b01/android/verify',{},device)).status,404);
 assert.equal((await post(base,'/api/b09/owner-work/issue',{},device)).status,404);
 assert.equal((await post(base,'/api/b09/owner-work/verify',{},device)).status,200);
 assert.deepEqual(seen[1].slice(0,2),[uid,trial]);
 const dal=await (await fetch(base+'/.well-known/assetlinks.json')).json();
 assert.equal(dal[0].target.package_name,'app.smartcarconnect.b09ownertrial');
 const cb=await fetch(base+'/b09/owner-return');
 assert.equal(cb.status,200);
 assert.equal(cb.headers.get('content-security-policy'),"default-src 'none'");
});
console.log('B09_OWNER_TRIAL_HTTP_PASS');
