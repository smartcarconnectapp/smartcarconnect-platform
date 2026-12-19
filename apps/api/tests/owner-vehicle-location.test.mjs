import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {handleOwnerVehicleLocation} from '../dist/owner-vehicle-location.js';
const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const base={vehicleId:uuid(1),periodId:uuid(2),scopeId:uuid(3)};
const ids=[uuid(4),uuid(5)];
const identity={verify:async h=>h==='Bearer local-fixture'?{kind:'verified',subject:ids[0],sessionId:ids[1],providers:[]}:{kind:'unauthorized'}};
async function withApi(store,run){
 const listener=createServer((req,res)=>{void handleOwnerVehicleLocation(req,res,identity,store,async req=>{let s=''; for await(const chunk of req)s+=chunk;return JSON.parse(s);}).then(ok=>{if(!ok){res.writeHead(404);res.end();}});});
 await new Promise(resolve=>listener.listen(0,'127.0.0.1',resolve));
 const call=(body=base,headers={Authorization:'Bearer local-fixture'},query='')=>fetch('http://127.0.0.1:'+listener.address().port+'/api/vehicles/owner-location'+query,{method:'POST',headers,body:JSON.stringify(body)});
 try {await run(call);}finally{await new Promise(resolve=>listener.close(resolve));}
}
test('owner endpoint closed when not wired',async()=>withApi(undefined,async call=>assert.equal((await call()).status,404)));
test('anonymous and client overrides do not reach lookup; database denial hides coordinates',async()=>{
 let calls=0;await withApi(async(s,t,x)=>{calls++;assert.deepEqual([s,t,x],[...ids,base]);return {status:'denied',latest:{latitude:12}};},async call=>{
  assert.equal((await call(base,{})).status,401);
  assert.equal((await call({...base,subject:uuid(6)})).status,400);
  assert.equal((await call(base,undefined,'?debug=1')).status,404);
  const denied=await call(); assert.equal(denied.status,403);assert.equal(denied.headers.get('cache-control'),'private, no-store');assert.deepEqual(await denied.json(),{status:'denied'});
 });assert.equal(calls,1);
});
test('exact scope, closed state strips data, malformed scope is not returned',async()=>{
 const inactive={status:'ready',view:'owner',scope:{kind:'PERSONAL',...base},sharingState:'stopped',latest:{latitude:12}};
 await withApi(async()=>inactive,async call=>assert.deepEqual(await (await call()).json(),{...inactive,latest:null}));
 await withApi(async()=>({...inactive,scope:{...inactive.scope,periodId:uuid(9)}}),async call=>assert.equal((await call()).status,503));
});

test('active company snapshot returns only public owner-map fields and personal uses the same safe fields',async()=>{
 const t='2026-01-01T12:00:00.000Z', end='2026-01-01T12:10:00.000Z';
 const latest={occurredAt:t,receivedAt:t,latitude:15,longitude:100,accuracyMeters:10,privateReceipt:uuid(9)};
 const raw={status:'ready',view:'owner',scope:{kind:'COMPANY',...base,garageId:uuid(7)},sharingState:'sharing',startedAt:t,endsAt:end,latest,sourceId:uuid(8)};
 await withApi(async()=>raw,async call=>{
  const result=await call(); assert.equal(result.status,200);
  assert.deepEqual(await result.json(),{status:'ready',view:'owner',scope:{kind:'COMPANY',...base},sharingState:'sharing',startedAt:t,endsAt:end,
    latest:{occurredAt:t,receivedAt:t,latitude:15,longitude:100,accuracyMeters:10}});
 });
 await withApi(async()=>({...raw,scope:{kind:'PERSONAL',...base}}),async call=>assert.equal((await (await call()).json()).scope.kind,'PERSONAL'));
});
