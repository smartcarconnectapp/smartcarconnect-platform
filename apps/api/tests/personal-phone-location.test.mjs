import test from 'node:test';
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
import {handlePersonalPhoneLocation} from '../dist/personal-phone-location.js';
const u=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const credential='sccad1.'+u(1)+'.'+'X'.repeat(43);
const scope={shareId:u(2),vehicleId:u(3),periodId:u(4),scopeId:u(5)};
const start={...scope,action:'start',permission:true,consent:true};
async function fixture(store,fn){
 const s=createServer((req,res)=>{void handlePersonalPhoneLocation(req,res,store,async req=>{let b='';for await(const c of req)b+=c;return JSON.parse(b);}).then(ok=>{if(!ok){res.writeHead(404);res.end();}});});
 await new Promise(resolve=>s.listen(0,'127.0.0.1',resolve));
 try{await fn((body=start,bearer=credential,query='')=>fetch('http://127.0.0.1:'+s.address().port+'/api/vehicles/personal-phone-location'+query,
  {method:'POST',headers:{Authorization:'Bearer '+bearer},body:JSON.stringify(body)}));}
 finally{await new Promise(resolve=>s.close(resolve));}
}
test('closed adapter cannot be activated by URL or request body',async()=>fixture(undefined,async call=>assert.equal((await call()).status,404)));
test('requires device proof and exact consent without identity overrides',async()=>{
 let calls=0;await fixture(async()=>{calls++;return {status:'denied'}},async call=>{
  assert.equal((await call(start,'not-a-device')).status,401);
  assert.equal((await call({...start,consent:false})).status,403);
  assert.equal((await call({...start,ownerId:u(9)})).status,400);
  assert.equal((await call(start,credential,'?test=1')).status,404);
 });
 assert.equal(calls,0);
});
test('uses same qualified handset digest and safe receipt only; no location or token return',async()=>fixture(async (id,hash,action,x,payload)=>{
 assert.equal(id,u(1));assert.equal(hash,createHash('sha256').update(credential).digest('hex'));assert.deepEqual(x,scope);
 assert.notEqual(hash,credential);
 if(action==='start'){assert.deepEqual(payload,{consent:true,permission:true});return {status:'ready',endsAt:'2026-12-19T15:00:00.000Z',serverNow:'2026-12-19T14:00:00.000Z',credential};}
 if(action==='permit'){assert.deepEqual(payload,{});return {status:'ready',endsAt:'2026-12-19T15:00:00.000Z',serverNow:'2026-12-19T14:00:00.000Z'};}
 if(action==='stop')return {status:'ready',latitude:15};
 return {status:'ready',replayed:true,latitude:15};
},async call=>{
 const r=await call();assert.equal(r.headers.get('cache-control'),'private, no-store');assert.deepEqual(await r.json(),{status:'ready',sharingState:'sharing',endsAt:'2026-12-19T15:00:00.000Z',serverNow:'2026-12-19T14:00:00.000Z'});
 assert.equal((await call({...scope,action:'permit'})).status,200);
 const fix={...scope,action:'ingest',eventId:u(6),occurredAt:'2026-12-19T14:00:00.000Z',latitude:15,longitude:100,accuracyMeters:15};
 assert.deepEqual(await (await call(fix)).json(),{status:'ready',replayed:true});
 assert.deepEqual(await (await call({...scope,action:'stop'})).json(),{status:'ready',sharingState:'stopped'});
}));
