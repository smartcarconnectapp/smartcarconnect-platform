import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync} from 'node:crypto';
import {createOwnerRoutePush,createRoutePushTransport,deliverOwnerRoutePush,handleOwnerRoutePush} from '../dist/owner-route-push.js';

const valid='https://fcm.googleapis.com/fcm/send/fixture-token';
const id='10000000-0000-0000-0000-000000000000';
const key=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({format:'pem',type:'pkcs8'});
const env={SCC_OWNER_ROUTE_WATCH_ENABLED:'true',SCC_OWNER_ROUTE_PUSH_ENABLED:'true',SCC_OWNER_ROUTE_PUSH_PRIVATE_KEY:key,SCC_OWNER_ROUTE_PUSH_SUBJECT:'mailto:fixture@example.com'};
test('route transport closed by default, empty payload, distinct topic, no redirect',async()=>{
 assert.equal(createRoutePushTransport({...env,SCC_OWNER_ROUTE_PUSH_ENABLED:'false'}),undefined);
 assert.equal(createRoutePushTransport({...env,SCC_OWNER_ROUTE_WATCH_ENABLED:'false'}),undefined);
 let calls=0;
 const transport=createRoutePushTransport(env,async(url,options)=>{
  calls++;assert.equal(url,valid);assert.equal(options.redirect,'error');assert.equal(options.body,undefined);
  assert.equal(options.headers.Topic,'scc-route');return new Response(null,{status:410});
 });
 assert.equal(await transport.send('https://evil.invalid/fcm/send/token'),'rejected');
 assert.equal(await transport.send(valid),'expired');
 assert.equal(calls,1);
});
test('worker rechecks and does not send after revoke; provider receipt is a result, not a device confirmation',async()=>{
 const outcomes=[];let allow=false;let calls=0;
 const store=createOwnerRoutePush(async(q,p)=>{
  if(q.includes('_claim'))return {rows:[{ticket:id},{ticket:'invalid'}]};
  if(q.includes('_recheck'))return {rows:[{endpoint:allow?valid:null}]};
  outcomes.push(p);return {rows:[]};
 });
 const service={store,transport:{send:async()=>{calls++;return 'accepted';}}};
 await deliverOwnerRoutePush(service);
 allow=true;await deliverOwnerRoutePush(service);
 assert.equal(calls,1);assert.deepEqual(outcomes,[[id,'rejected'],[id,'accepted']]);
});
test('route inbox rejects anonymous and invalid endpoints; response only contains approved fields',async()=>{
 let actions=[];
 const service={store:{owner:async(s,t,action)=>{
  actions.push([s,t,action]);return action==='inbox'?{status:'ready',events:[
   {id,kind:'PERSONAL',scopeId:id,vehicleId:id,periodId:id,openedAt:'2026-01-01T00:00:00Z',label:'Fixture',lat:15,lng:100,endpoint:valid},
   {id:'bad',lat:15}]}:{status:'ready',registered:true,endpoint:valid};
 }},transport:{publicKey:'test'}};
 async function run(body,kind='verified',use=service,method='POST'){
  let status,headers={},value;
  const req={url:'/api/vehicles/owner-route-alerts',method,headers:{authorization:'Bearer test'}};
  const res={setHeader:(k,v)=>{headers[k]=v;},writeHead:s=>status=s,end:s=>value=JSON.parse(s)};
  const handled=await handleOwnerRoutePush(req,res,{verify:async()=>({kind,subject:id,sessionId:id})},use,async()=>body);
  assert.equal(handled,true);assert.equal(headers['Cache-Control'],'private, no-store');return {status,value};
 }
 assert.equal((await run({action:'inbox'},'unauthorized')).status,401);
 assert.equal((await run({action:'inbox'},'verified',null)).status,404);
 assert.equal((await run({action:'register',endpoint:'https://127.0.0.1/fcm/send/foo'})).status,400);
 assert.equal(actions.length,0);
 const r=await run({action:'inbox'});assert.equal(r.status,200);assert.equal(r.value.events.length,1);
 assert.equal(r.value.events[0].lat,undefined);assert.equal(r.value.events[0].endpoint,undefined);
 const s=await run({action:'register',endpoint:valid});assert.equal(s.value.endpoint,undefined);
});
