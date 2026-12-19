import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {handleB09OwnerTrial} from '../../apps/api/src/b09-owner-trial.ts';
import {handleB01} from '../../apps/api/src/b01-android.ts';
const id=(x)=>'fa123000-2000-4000-9000-'+String(x).padStart(12,'0');
const [owner,session,trial,phone,request,work]=[1,2,3,4,5,6].map(id);
const auth={verify:async b=>b==='Bearer fixture-owner'?{kind:'verified',subject:owner,sessionId:session}:{kind:'unauthorized'}};
const normalPrefix='/api/b01/android/',testPrefix='/api/b09/owner-work/',webPrefix='/api/b09/owner-trial/';
const calls=[];
const store={
 account:async(...args)=>{calls.push(args);return args[0]==='latest'?{status:'ready',phoneLinked:true,sharingState:'sharing',deliveryHealth:{state:'stale',lastFreshAt:null}}:{status:'ready'};},
 work:{work:async(...args)=>{calls.push(args);return {status:'ready'};},enrollment:async()=>({status:'denied'})},
};
const read=async r=>{let s='';for await(const b of r)s+=b;try{return JSON.parse(s);}catch{return null;}};
const server=createServer(async(req,res)=>{
 if(await handleB09OwnerTrial(req,res,auth,store,read))return;
 if(await handleB01(req,res,auth,store.work,read,true,testPrefix))return;
 if(await handleB01(req,res,auth,store.work,read,false,normalPrefix))return;
 res.writeHead(404);res.end();
});
server.listen(0,'127.0.0.1');await once(server,'listening');
const base='http://127.0.0.1:'+server.address().port;
const device='Bearer b01d.'+phone+'.'+trial+'.'+'A'.repeat(43);
const post=(path,payload,authorization)=>fetch(base+path,{method:'POST',headers:{authorization,'content-type':'application/json'},body:JSON.stringify(payload)});
try{
 const change={trialId:trial,requestId:request,enabled:true};
 assert.equal((await post(webPrefix+'switch',change,'Bearer random')).status,401);
 assert.equal((await post(webPrefix+'switch',{...change,extra:true},'Bearer fixture-owner')).status,400);
 assert.equal((await post(webPrefix+'switch',change,'Bearer fixture-owner')).status,200);
 assert.deepEqual(calls[0],['switch_on',owner,session,trial,request,null,null,null]);
 assert.equal((await post(testPrefix+'switch_check',{requestId:request,enabled:true},'Bearer random')).status,401);
 assert.equal((await post(normalPrefix+'switch_check',{requestId:request,enabled:true},device)).status,404);
 assert.equal((await post(testPrefix+'switch_check',{requestId:request,enabled:true},device)).status,200);
 const workStart={sessionId:work,permission:true,consent:true,controlRevision:1};
 assert.equal((await post(testPrefix+'start',workStart,device)).status,400);
 assert.equal((await post(testPrefix+'start',{...workStart,requestId:request},device)).status,200);
 assert.equal((await post(normalPrefix+'start',{...workStart,requestId:request},device)).status,400);
 assert.equal((await post(normalPrefix+'start',workStart,device)).status,200,'legacy B01 wire contract unchanged');
 const before=calls.length;
 assert.equal((await fetch(base+'/b09/owner-open')).status,200);
 assert.equal(calls.length,before,'App Link fallback cannot issue a command');
 const x=await post(webPrefix+'latest',{trialId:trial},'Bearer fixture-owner');
 assert.equal(x.headers.get('cache-control'),'no-store');
 assert.deepEqual((await x.json()).deliveryHealth,{state:'stale',lastFreshAt:null});
 console.log('B09_SWITCH_HTTP_PASS 15 checks');
}finally{await new Promise(done=>server.close(done));}
