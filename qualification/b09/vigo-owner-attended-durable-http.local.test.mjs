import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
import {createVigoGpsPilot} from '../../apps/api/src/b09-vigo-gps-pilot.ts';
const u='11111111-1111-1111-1111-111111111111';
const d='22222222-2222-2222-2222-222222222222';
const sid='33333333-3333-3333-3333-333333333333';
const p='44444444-4444-4444-4444-444444444444';
const proof='sccad1.'+d+'.'+'a'.repeat(43), phone='Bearer '+proof, owner='Bearer fixture-web';
const calls=[];
const q=async (text,values)=>{calls.push({text,values});return {rows:[{result:{status:text.includes('owner_latest')?'waiting':'accepted'}}]};};
const identity={verify:async header=>header===owner?{kind:'verified',subject:u,sessionId:sid}:{kind:'denied'}};
const read=async req=>{let s=''; for await(const chunk of req)s+=chunk;return JSON.parse(s);};
async function withServer(config,doIt){
 const route=createVigoGpsPilot(q,config,identity,read);
 const server=createServer(async(req,res)=>{if(!await route(req,res)){res.writeHead(404).end();}});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const base='http://127.0.0.1:'+server.address().port+'/api/b09/vigo-gps/';
 try{ await doIt(async (part,auth,body)=>{
  const r=await fetch(base+part,{method:'POST',headers:{Authorization:auth,'Content-Type':'application/json'},body:JSON.stringify(body)});
  assert.equal(r.headers.get('cache-control'),'private, no-store');
  return r.status;
 });}finally{await new Promise(resolve=>server.close(resolve));}
}
for(const config of [{environment:'dev',enabled:'true',pilotId:p},{environment:'b09-staging',enabled:'false',pilotId:p},{environment:'b09-staging',enabled:'true',pilotId:'wrong'}]){
 await withServer(config,async get=>assert.equal(await get('phone',phone,{action:'start',consent:true}),404));
}
assert.equal(calls.length,0);
await withServer({environment:'b09-staging',enabled:'true',pilotId:p},async get=>{
 assert.equal(await get('latest',phone,{}),401);
 assert.equal(await get('phone',owner,{action:'stop'}),401);
 assert.equal(await get('phone',phone,{action:'start',consent:false}),400);
 assert.equal(await get('phone',phone,{action:'start',consent:true,pilotId:p}),400);
 assert.equal(await get('phone',phone,{action:'ingest',eventId:u,occurredAt:'bad',latitude:10,longitude:10,accuracyMeters:20}),400);
 assert.equal(calls.length,0);
 assert.equal(await get('phone',phone,{action:'ingest',eventId:u,occurredAt:'2026-12-19T13:00:00Z',latitude:13,longitude:100,accuracyMeters:20}),200);
 assert.deepEqual(calls[0].values.slice(0,4),[p,d,createHash('sha256').update(proof).digest('hex'),'ingest']);
 assert.equal(await get('latest',owner,{}),200);
 assert.deepEqual(calls[1].values,[u,sid,p]);
});
console.log('B09_VIGO_HTTP_GATED_SMOKE_PASS');
