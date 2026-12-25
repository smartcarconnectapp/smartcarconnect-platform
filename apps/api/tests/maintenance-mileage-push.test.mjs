import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync} from 'node:crypto';
import {createMaintenanceMileagePush,createMaintenanceMileageStore,handleMaintenanceMileagePush} from '../dist/maintenance-mileage-push.js';
const id='10000000-0000-0000-0000-000000000000',url='https://fcm.googleapis.com/fcm/send/m101-fixture',key='A'.repeat(87),time='2026-12-25T05:00:00Z';
test('maintenance reused VAPID transport sends only generic empty scoped push; closed without existing configuration',async()=>{
 const secret=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({format:'pem',type:'pkcs8'});
 const env={SCC_RENEWAL_PUSH_ENABLED:'true',SCC_RENEWAL_PUSH_PRIVATE_KEY:secret,SCC_RENEWAL_PUSH_SUBJECT:'mailto:fixture@example.com'};
 assert.equal(createMaintenanceMileagePush({...env,SCC_RENEWAL_PUSH_ENABLED:'false'},async()=>({rows:[]})),undefined);
 let calls=0;
 const svc=createMaintenanceMileagePush(env,async(q)=>q.includes('_claim')?{rows:[{ticket:id}]}:q.includes('_recheck')?{rows:[{endpoint:url}]}:{rows:[]},async(u,opt)=>{calls++;assert.equal(u,url);assert.equal(opt.redirect,'error');assert.equal(opt.body,undefined);assert.equal(opt.headers.Topic,'scc-maintenance');return new Response(null,{status:201});});
 await svc.tick();assert.equal(calls,1);
});
test('scan bounded and concurrent ticks not duplicated; stale ticket rejected, no fake event',async()=>{
 const queries=[],finishes=[];let allow=false,calls=0;
 const svc=createMaintenanceMileageStore(async(q,args)=>{
  queries.push(q);
  if(q.includes('_scan_batch')){assert.deepEqual(args,[8]);return {rows:[]};}
  if(q.includes('_claim'))return {rows:[{ticket:id},{ticket:'invalid'}]};
  if(q.includes('_recheck'))return {rows:[{endpoint:allow?url:null}]};
  if(q.includes('_finish'))finishes.push(args);
  return {rows:[]};
 },{publicKey:key,send:async()=>{calls++;return 'accepted';}});
 await Promise.all([svc.tick(),svc.tick()]);assert.equal(queries.filter(x=>x.includes('_scan')).length,1);assert.equal(calls,0);
 allow=true;await svc.tick();assert.equal(calls,1);assert.deepEqual(finishes,[[id,'rejected'],[id,'accepted']]);
});
test('maintenance API authenticates, rejects invalid endpoint, strips unexpected private fields and does not ack on read',async()=>{
 let actions=[];
 const service={publicKey:key,owner:async(_s,_t,action)=>{
  actions.push(action);
  if(action==='inbox')return {status:'ready',events:[{id,vehicleName:'Fixture',workName:'Oil',dueKm:110000,currentKm:109123,approximate:true,observedAt:time,acknowledgedAt:null,resolvedAt:null,endpoint:url,lat:15},{id:'bad',lat:15}]};
  if(action==='ack')return {status:'ready',id,acknowledgedAt:time};
  return {status:'ready',registered:true,endpoint:url};
 }};
 async function run(body,kind='verified',use=service,method='POST'){
  let status,value,headers={};const req={url:'/api/vehicles/maintenance-mileage-push',method,headers:{authorization:'Bearer fixture'}};
  const res={setHeader:(k,v)=>{headers[k]=v;},writeHead:s=>status=s,end:s=>value=JSON.parse(s)};
  assert.equal(await handleMaintenanceMileagePush(req,res,{verify:async()=>({kind,subject:id,sessionId:id})},use,async()=>body),true);
  assert.equal(headers['Cache-Control'],'private, no-store');return {status,value};
 }
 assert.equal((await run({action:'inbox'},'unauthorized')).status,401);
 assert.equal((await run({action:'inbox'},'verified',null)).status,404);
 assert.equal((await run({action:'register',endpoint:'https://127.0.0.1/x'})).status,400);
 assert.equal((await run({action:'ack',id:'bad'})).status,400);assert.equal(actions.length,0);
 const r=await run({action:'inbox'});assert.equal(r.status,200);assert.equal(r.value.events.length,1);assert.equal(r.value.events[0].endpoint,undefined);assert.equal(r.value.events[0].lat,undefined);assert.deepEqual(actions,['inbox']);
 const a=await run({action:'ack',id});assert.equal(a.status,200);assert.deepEqual(actions,['inbox','ack']);
});

test('defer background work while database request lanes are busy',async()=>{
 let canRun=false,calls=0;
 const svc=createMaintenanceMileageStore(async()=>{calls++;return {rows:[]};},{publicKey:key,send:async()=>{throw Error('no ticket');}},()=>canRun);
 await svc.tick();assert.equal(calls,0);
 canRun=true;await svc.tick();assert.equal(calls,2);
});