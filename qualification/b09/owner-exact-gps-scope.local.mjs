import {createServer} from 'node:http';import {once} from 'node:events';import assert from 'node:assert/strict';
import {createB09OwnerTrial,handleB09OwnerTrial} from '../../apps/api/src/b09-owner-trial.ts';
const allowed='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002',requestId='10000000-0000-4000-8000-000000000003';let calls=[];
const point={latitude:1,longitude:2};
const query=async(sql,values)=>{
 calls.push(values);
 const driver=sql.includes('b09_trial_account')&&values[1]===other;
 return {rows:[{result:driver?(values[0]==='status'?
  {status:'ready',viewerRole:'DRIVER',canControl:true,phoneLinked:true,sharingState:'sharing',latest:null}:{status:'denied'}):
  {status:'ready',viewerRole:'OWNER',canControl:true,phoneLinked:true,sharingState:'sharing',latest:point}}]};
};
const missing=createB09OwnerTrial(query,{});
const candidate=createB09OwnerTrial(query,{SCC_B09_OWNER_COORD_TRIAL_ID:allowed});
assert.equal(missing.canShare(allowed),false);
assert.equal(candidate.canShare(other),false);
for(const a of ['start','permit','ingest','switch_check']){
 assert.equal((await missing.work.work(requestId,allowed,'a'.repeat(64),a,{})).status,'denied');
 assert.equal((await candidate.work.work(requestId,other,'a'.repeat(64),a,{})).status,'denied');
}
assert.equal(calls.length,0);
assert.equal((await candidate.work.work(requestId,other,'a'.repeat(64),'verify',{})).status,'ready');
assert.equal((await candidate.work.work(requestId,allowed,'a'.repeat(64),'ingest',{})).status,'ready');
const identity={verify:async h=>h==='Bearer test'?{kind:'verified',subject:allowed,sessionId:requestId}:h==='Bearer driver'?{kind:'verified',subject:other,sessionId:requestId}:{kind:'denied'}};
const server=createServer(async(req,res)=>{await handleB09OwnerTrial(req,res,identity,candidate,async req=>{let b='';for await(const x of req)b+=x;return JSON.parse(b);});});
server.listen(0,'127.0.0.1'); await once(server,'listening');
const post=(a,b,authorization='Bearer test')=>fetch('http://127.0.0.1:'+server.address().port+'/api/b09/owner-trial/'+a,{method:'POST',headers:{authorization,'Content-Type':'application/json'},body:JSON.stringify(b)});
try{
 assert.equal((await post('switch',{trialId:allowed,requestId,enabled:true},'')).status,401);
 assert.equal((await post('switch',{trialId:other,requestId,enabled:true})).status,403);
 assert.equal((await post('switch',{trialId:allowed,requestId,enabled:true})).status,200);
 assert.equal((await (await post('latest',{trialId:other})).json()).pairingOnly,true);
 assert.equal((await (await post('latest',{trialId:allowed})).json()).pairingOnly,false);
 const status=await (await post('status',{trialId:allowed})).json();
 assert.equal(status.sharingState,'sharing');
 assert.equal(Object.hasOwn(status,'latest'),false);
 assert.equal(Object.hasOwn(status,'apkAvailable'),false);
 assert.deepEqual((await (await post('latest',{trialId:allowed})).json()).latest,point);
 const driverStatus=await post('status',{trialId:allowed},'Bearer driver');
 assert.equal(driverStatus.status,200);
 const hidden=await driverStatus.json();
 assert.equal(hidden.viewerRole,'DRIVER');
 assert.equal(hidden.canControl,true);
 assert.equal(Object.hasOwn(hidden,'latest'),false);
 assert.equal(Object.hasOwn(hidden,'apkAvailable'),false);
 assert.equal((await post('apk',{trialId:allowed},'Bearer driver')).status,403);
 assert.equal((await post('latest',{trialId:allowed},'Bearer driver')).status,403);
 console.log('B09_EXACT_GPS_SCOPE_AND_STATUS_PASS');
}finally{server.closeAllConnections();server.close();}
