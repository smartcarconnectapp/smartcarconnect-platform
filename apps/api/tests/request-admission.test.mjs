import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {setTimeout as delay} from 'node:timers/promises';
import {createRequestAdmission,wasAdmissionLimited} from '../dist/request-admission.js';
import {createApi} from '../dist/server.js';
import {startRequestMetrics} from '../dist/request-metrics.js';
const id=n=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
const phone=n=>`Bearer sccad1.${id(n)}.${'a'.repeat(43)}`;
const gps='/api/vehicles/personal-phone-location';
const ready='/api/health/ready';
const jwt=n=>`Bearer a.b.${n}`;
const fake=(method,url,auth,extra={})=>{
 const req={method,url,headers:{...(auth?{authorization:auth}:{}),...extra}};
 const res={statusCode:200,headers:{},setHeader(k,v){this.headers[k]=v;},writeHead(code,h){this.statusCode=code;Object.assign(this.headers,h);},end(s){this.body=JSON.parse(s);}};
 return {req,res};
};
function take(guard,method,path,auth,extra){const {req,res}=fake(method,path,auth,extra);return {release:guard.enter(req,res),res};}
function busy(x){assert.equal(x.release,null);assert.equal(x.res.statusCode,503);assert.equal(x.res.headers['Retry-After'],'2');assert.equal(x.res.headers.Connection,'close');assert.deepEqual(x.res.body,{status:'unavailable',error:'temporarily_busy'});assert.equal(wasAdmissionLimited(x.res),true);}

test('separate bounded lanes, independent health, no forwarded-header reliance or identity disclosure',()=>{
 const g=createRequestAdmission(()=>0),web=Array.from({length:32},(_,i)=>take(g,'GET','/api/garage',jwt(i),{'x-forwarded-for':'shared-NAT'}));
 assert.ok(web.every(x=>x.release));busy(take(g,'GET','/api/garage',jwt(99),{'x-forwarded-for':'spoofed'}));
 const phonePaths=[gps,'/api/vehicles/company-phone-location','/api/vehicles/personal-guest-phone-location','/api/b09/durable-device/verify','/api/b09/durable-device/rotate','/api/vehicles/owner-edge-archive-claim'];
 const handsets=Array.from({length:24},(_,i)=>take(g,'POST',phonePaths[i%phonePaths.length],phone(i)));
 assert.ok(handsets.every(x=>x.release));busy(take(g,'POST',gps,phone(99)));
 const anon=Array.from({length:8},()=>take(g,'POST',gps,'Bearer malformed'));
 assert.ok(anon.every(x=>x.release));busy(take(g,'POST',gps,'Bearer other'));
 const probe1=take(g,'GET',ready),probe2=take(g,'GET',ready);assert.ok(probe1.release&&probe2.release);busy(take(g,'GET',ready));assert.ok(take(g,'GET','/api/health/live').release);assert.ok(take(g,'GET','/api/identity/config').release);
 for(const x of [...web,...handsets,...anon,probe1,probe2]){x.release();x.release();}
 assert.ok(take(g,'GET','/api/garage',jwt(100)).release);assert.ok(take(g,'POST',gps,phone(100)).release);
});
test('burst budget refills monotonically; per credential holds only in-flight; maximum existing photo size accepted',()=>{
 let ms=0;const g=createRequestAdmission(()=>ms);
 const active=Array.from({length:4},()=>take(g,'POST',gps,phone(1)));assert.ok(active.every(x=>x.release));busy(take(g,'POST',gps,phone(1)));active.forEach(x=>x.release());
 for(let i=0;i<116;i++){const x=take(g,'POST',gps,phone(i+2));assert.ok(x.release);x.release();}
 busy(take(g,'POST',gps,phone(1)));ms=-10;busy(take(g,'POST',gps,phone(1)));ms=100;const next=take(g,'POST',gps,phone(1));assert.ok(next.release);next.release();
 const photo=take(g,'POST','/api/evidence/odometer',jwt(9),{'content-length':'710000'});assert.ok(photo.release);photo.release();
 const oversized=take(g,'POST','/api/evidence/odometer',jwt(9),{'content-length':'710001'});assert.equal(oversized.release,null);assert.equal(oversized.res.statusCode,413);assert.equal(wasAdmissionLimited(oversized.res),false);
});
async function until(fn){for(let i=0;i<200;i++){if(fn())return;await delay(10);}throw new Error('fixture timed out');}
async function boot(t,db){const identity={config:()=>null,verify:async()=>({kind:'verified',subject:id(1),sessionId:id(2),providers:['google']})};const api=createApi({health:async()=>({status:'ready'}),...db},'fixture',identity);api.listen(0,'127.0.0.1');await once(api,'listening');t.after(async()=>{api.closeAllConnections();if(api.listening)await new Promise(r=>api.close(r));});return {api,base:`http://127.0.0.1:${api.address().port}`};}
const selection={shareId:id(11),vehicleId:id(12),periodId:id(13),scopeId:id(14)};
const events=Array.from({length:16},(_,i)=>({eventId:id(100+i),occurredAt:new Date(Date.UTC(2026,0,1,0,0,i*15)).toISOString(),latitude:15+i/100000,longitude:100,accuracyMeters:5}));
const batch={action:'batch-v1',...selection,events};
function post(base,auth,body=batch,path=gps){return fetch(base+path,{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(body)});}

test('real HTTP: web saturation and handset retry do not consume refused batches; same events accepted after capacity returns',async t=>{
 const webPending=[],phonePending=[],saved=new Set();
 const store=Object.assign(async(_device,_digest,action,_selection,payload)=>{if(action!=='batch-v1')return {status:'ready',sharingState:'stopped'};return await new Promise(resolve=>phonePending.push(()=>{const ids=payload.events.map(e=>e.eventId);let accepted=0;for(const i of ids){if(!saved.has(i)){saved.add(i);accepted++;}}resolve({status:'ready',eventIds:ids,accepted,replayed:ids.length-accepted});}));},{batchEnabled:true});
 const {base}=await boot(t,{personalGarage:async()=>new Promise(resolve=>webPending.push(()=>resolve({status:'ready',vehicles:[]}))),personalPhoneLocation:store});
 try{
  const controllers=Array.from({length:12},()=>new AbortController());
  const blocked=controllers.map(c=>fetch(base+'/api/garage',{headers:{Authorization:jwt(1)},signal:c.signal}).catch(()=>null));await until(()=>webPending.length===12);
  let r=await fetch(base+'/api/garage',{headers:{Authorization:jwt(1)}});assert.equal(r.status,503);assert.equal(r.headers.get('retry-after'),'2');assert.equal(webPending.length,12);
  controllers[0].abort();await blocked[0];r=await fetch(base+'/api/garage',{headers:{Authorization:jwt(1)}});assert.equal(r.status,503);assert.equal(webPending.length,12,'abandoned work still occupies a slot');
  const initial=Array.from({length:4},(_,i)=>({...batch,events:events.map((e,j)=>({...e,eventId:id(200+i*16+j)}))}));
  const pending=initial.map(b=>post(base,phone(1),b));await until(()=>phonePending.length===4);
  r=await post(base,phone(1));assert.equal(r.status,503);assert.equal(phonePending.length,4);assert.equal(saved.size,0);
  assert.equal((await fetch(base+'/api/health/live')).status,200);assert.equal((await fetch(base+ready)).status,200);
  phonePending.splice(0).forEach(f=>f());assert.ok((await Promise.all(pending)).every(x=>x.status===200));assert.equal(saved.size,64);
  const retry=post(base,phone(1));await until(()=>phonePending.length===1);phonePending.shift()();r=await retry;assert.equal(r.status,200);const result=await r.json();assert.deepEqual(result.eventIds,events.map(e=>e.eventId));assert.equal(result.accepted,16);
  const replay=post(base,phone(1));await until(()=>phonePending.length===1);phonePending.shift()();r=await replay;assert.equal(r.status,200);assert.equal((await r.json()).replayed,16);
  webPending.splice(0).forEach(f=>f());await Promise.all(blocked);assert.equal(saved.size,80);
 }finally{webPending.splice(0).forEach(f=>f());phonePending.splice(0).forEach(f=>f());}
});

test('real HTTP unexpected handler rejection fails closed and releases capacity; no details exposed',async t=>{
 let throws=true;const {base}=await boot(t,{personalGarage:async()=>{if(throws)throw new Error('private fixture text');return {status:'ready',vehicles:[]};}});
 const get=()=>fetch(base+'/api/garage',{headers:{Authorization:jwt(3)}});
 const bad=await get();assert.equal(bad.status,503);assert.deepEqual(await bad.json(),{status:'unavailable',error:'temporarily_unavailable'});throws=false;assert.equal((await get()).status,200);
});

// Deterministic arrival cadence only, not a hosted throughput claim. No SQL or sockets.
test('1000 normally spaced handsets can enter permit, minute batch and occasional reconnect burst',()=>{
 let ms=0;const g=createRequestAdmission(()=>ms);let admitted=0;
 for(let i=0;i<1000;i++){ms=i*60;const count=i%10===0?4:2;for(let j=0;j<count;j++){const a=take(g,'POST',gps,phone(i));assert.ok(a.release,`normal arrival ${i}:${j}`);a.release();admitted++;}}
 assert.equal(admitted,2200);
});

test('existing aggregate metrics identify overload without counting it twice or logging credentials',async t=>{
 t.mock.timers.enable({apis:['setInterval']});
 // Use a separate deterministic guard so the existing production defaults need not be weakened for tests.
 const {createServer}=await import('node:http');const g=createRequestAdmission(()=>0);const server=createServer((req,res)=>{const release=g.enter(req,res);if(!release)return;res.end('ok');release();});
 const lines=[],done=startRequestMetrics(server,l=>lines.push(JSON.parse(l)));server.listen(0,'127.0.0.1');await once(server,'listening');t.after(async()=>{done();server.closeAllConnections();await new Promise(r=>server.close(r));});
 const url=`http://127.0.0.1:${server.address().port}/private-fixture-path`;
 for(let i=0;i<40;i++)assert.equal((await fetch(url,{headers:{'x-forwarded-for':'private-fixture-address'}})).status,200);
 const refused=await fetch(url);assert.equal(refused.status,503);t.mock.timers.tick(60_000);assert.equal(lines.length,1);assert.equal(lines[0].total,41);assert.equal(lines[0].server5xx,1);assert.equal(lines[0].admissionLimited,1);assert.doesNotMatch(JSON.stringify(lines),/private-fixture/);
});

test('single-credential sequential flood is bounded while other phones and company NAT continue; idle budget restores',()=>{
 let ms=0;const g=createRequestAdmission(()=>ms);
 for(let i=0;i<12;i++){const a=take(g,'POST',gps,phone(1));assert.ok(a.release);a.release();}
 for(let i=0;i<100;i++)busy(take(g,'POST',gps,phone(1),{'x-forwarded-for':`untrusted-${i}`}));
 const other=take(g,'POST','/api/vehicles/company-phone-location',phone(2));assert.ok(other.release);other.release();
 ms=1000;const retry=take(g,'POST',gps,phone(1));assert.ok(retry.release);retry.release();busy(take(g,'POST',gps,phone(1)));
 // Churn more than capacity without retaining unlimited state. Lane rates are advanced deliberately.
 for(let i=0;i<2200;i++){ms+=100;const a=take(g,'POST',gps,phone(i+100));assert.ok(a.release);a.release();}
 ms+=300001;const resumed=take(g,'POST',gps,phone(1));assert.ok(resumed.release);resumed.release();
});
