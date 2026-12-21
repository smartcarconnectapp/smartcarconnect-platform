import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {once} from 'node:events';
import {setTimeout as sleep} from 'node:timers/promises';
import {spawn} from 'node:child_process';
import {createApi} from '../../apps/api/dist/server.js';
import {createRouteSuggester} from '../../apps/api/dist/route-suggestion.js';
const u=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner='owner-load-fixture';
const credential='sccad1.'+u(1)+'.'+'X'.repeat(43);
const share={shareId:u(2),vehicleId:u(3),periodId:u(4),scopeId:u(5)};
const scope={kind:'PERSONAL',vehicleId:share.vehicleId,periodId:share.periodId,scopeId:share.scopeId};
const root='http://127.0.0.1:5000';
const path='/api/vehicles/';
let router,server,sampler,peak=0,osrmPeak=0,nodePeak=0,routerUp=false;
let gotIngest=0, gotRouting=0;
const results={};
function osrmRSS(){
 try{return Number(readFileSync('/proc/'+router.pid+'/status','utf8').match(/^VmRSS:\s+(\d+)\s+kB$/m)?.[1]||0)*1024;}catch{return 0;}
}
function sample(){
 const a=process.memoryUsage.rss(), b=osrmRSS();
 nodePeak=Math.max(a,nodePeak);osrmPeak=Math.max(b,osrmPeak);
 peak=Math.max(peak,a+b);
}
const p95=a=>{const s=a.slice().sort((a,b)=>a-b);return Math.round(s[Math.ceil(s.length*.95)-1]*10)/10};
const MiB=b=>Math.round(b/1048576*10)/10;
try{
 const probe=await fetch(root+'/nearest/v1/driving/100,15',{signal:AbortSignal.timeout(1200)}).catch(()=>null);
 if(probe)throw Error('Port 5000 already serves HTTP; refusing to reuse a running process');
 router=spawn(process.env.SCC_LINUX_OSRM_BIN??'./binding_napi_v8/osrm-routed',['--ip','127.0.0.1','--port','5000','--algorithm','mld','--threads','2',process.env.SCC_LINUX_OSRM_DATA??'nakhon-sawan-banphot-roads.osrm'],{stdio:'ignore'});
 const started=performance.now();
 const nearest=async coords=>{
  const r=await fetch(root+'/nearest/v1/driving/'+coords.join(',')+'?number=1',{signal:AbortSignal.timeout(1200)});
  const j=await r.json();assert.equal(j.code,'Ok');return j.waypoints[0].location.slice().reverse();
 };
 let first;
 for(let i=0;i<55;i++){
  if(router.exitCode!==null)throw Error('Native process stopped before ready');
  try{first=await nearest([100.124,15.7013]);break;}catch{await sleep(60);}
 }
 assert.ok(first,'Native OSRM graph did not become ready');
 results.routerColdStartMs=Math.round(performance.now()-started);routerUp=true;
 const anchors=[first,...await Promise.all([[100.142,15.7112],[100.127,15.6647]].map(nearest))];
 const t=Date.parse('2026-12-21T09:00:00.000Z');
 const points=anchors.map(([latitude,longitude],i)=>({latitude,longitude,accuracyMeters:12,
  occurredAt:new Date(t+i*300000).toISOString(),receivedAt:new Date(t+i*300000+500).toISOString(),segmentStart:i===0}));
 const suggest=createRouteSuggester({SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED:'true',SCC_OWNER_ROUTE_ROUTER:'osrm-loopback'},fetch,'history');
 assert.ok(suggest);
 const db={health:async()=>({status:'ready'}),historyRoadSuggester:suggest,
  ownerPositionHistory:async(subject,session,s)=>{assert.deepEqual([subject,session,s],[u(90),u(91),scope]);return {status:'ready',scope,points};},
  personalPhoneLocation:async(_device,_digest,action,s,payload)=>{
    assert.equal(action,'ingest');assert.deepEqual(s,share);assert.equal(typeof payload.occurredAt,'string');gotIngest++;await sleep(8);return {status:'ready',replayed:false};
  }};
 server=createApi(db,'linux-isolated-281ee59',{verify:async a=>a==='Bearer '+owner?{kind:'verified',subject:u(90),sessionId:u(91)}:{kind:'denied'}});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const base='http://127.0.0.1:'+server.address().port;
 const post=(endpoint,auth,payload)=>fetch(base+path+endpoint,{method:'POST',headers:{Authorization:'Bearer '+auth,'content-type':'application/json'},body:JSON.stringify(payload),signal:AbortSignal.timeout(6000)});
 const health=async()=>{
  const h=await fetch(base+'/api/health/live',{signal:AbortSignal.timeout(2000)});
  assert.equal(h.status,200);assert.equal((await h.json()).revision,'linux-isolated-281ee59');
 };
 let n=100;
 const ingest=async list=>{
  const a=performance.now();const r=await post('personal-phone-location',credential,{...share,action:'ingest',eventId:u(n++),occurredAt:new Date().toISOString(),latitude:15,longitude:100,accuracyMeters:15});
  assert.equal(r.status,200);assert.equal((await r.json()).status,'ready');list.push(performance.now()-a);
 };
 const road=async (list,expected)=>{
  const a=performance.now();const r=await post('owner-position-history-road-estimate',owner,{...scope,through:points.at(-1).occurredAt});
  assert.equal(r.status,200);const j=await r.json();assert.equal(j.status,'ready');
  if(expected)assert.ok(j.lines.length>0);else{assert.equal(j.lines.length,0);assert.equal(j.partial,true);}
  gotRouting+=j.lines.length;list.push(performance.now()-a);
 };
 const burst=async (n,step,fn)=>{
  const jobs=[];for(let i=0;i<n;i++){jobs.push(fn());if(i+1<n)await sleep(step);}
  await Promise.all(jobs);
 };
 sampler=setInterval(sample,30);sample();
 const baseline=[], mixed=[], roadTimes=[], degraded=[];
 await health();await burst(30,100,()=>ingest(baseline));
 const denied=await post('owner-position-history-road-estimate','outsider',{...scope,through:points.at(-1).occurredAt});
 assert.equal(denied.status,401);await denied.arrayBuffer();
 await Promise.all([burst(80,100,()=>ingest(mixed)),burst(25,310,()=>road(roadTimes,true))]);
 await health();sample();
 router.kill('SIGTERM');await once(router,'exit');routerUp=false;
 await Promise.all([burst(12,80,()=>ingest(degraded)),road([],false)]);
 await health();sample();
 assert.equal(gotIngest,122);assert.equal(roadTimes.length,25);assert.ok(gotRouting>=25);
 const output={...results,node:process.version,ramMiB:{nodePeak:MiB(nodePeak),osrmPeak:MiB(osrmPeak),sampledCombinedPeak:MiB(peak),hardLimitEnforced:false},
  baselineGps:{requests:baseline.length,p95Ms:p95(baseline)},mixedGps:{requests:mixed.length,p95Ms:p95(mixed)},road:{requests:roadTimes.length,p95Ms:p95(roadTimes),segments:gotRouting},routerStoppedGps:{requests:degraded.length,p95Ms:p95(degraded)},passedHealthAfterRouterStop:true,unknownOwnerHttp:401,db:'isolated in-memory store'};
 assert.ok(peak<384*1024*1024,'Measured upper bound exceeded proposed safety reserve');
 console.log(JSON.stringify(output));
}finally{
 if(sampler)clearInterval(sampler);
 if(server){server.closeAllConnections();await new Promise(r=>server.close(r));}
 if(router&&router.exitCode===null){router.kill('SIGTERM');await once(router,'exit');}
}
