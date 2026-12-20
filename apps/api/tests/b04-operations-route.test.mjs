import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createB04Store,handleB04} from '../dist/b04-operations-route.js';
const id='00000000-0000-0000-0000-000000000001';
const distinct='00000000-0000-0000-0000-000000000002';
test('B04 route derives evidence and owner scope server-side, never accepts public record', async()=>{
 const now=Date.now(),scopes=[],actions=[];
 const profile={id,mode:'routine',effectiveFromMs:now-400000,effectiveToMs:now+400000,routes:[{id:'r1',toleranceMeters:120,coordinates:[{latitude:13,longitude:100},{latitude:13,longitude:100.01}]}]};
 const fixture={latitude:14,longitude:100,accuracyMeters:6,sourceId:'local-phone',sessionId:'local-work'};
 const store=createB04Store(async(_sql,arg)=>{
  scopes.push(arg.slice(0,3));actions.push(arg[3]);
  if(arg[3]==='inputs')return {rows:[{result:{status:'ready',profile,serverNow:new Date(now).toISOString(),exceptions:[],
   points:[{...fixture,id,occurredAtMs:now-300000},{...fixture,id:distinct,occurredAtMs:now}]}}]};
  assert.equal(arg[3],'record');assert.deepEqual(JSON.parse(arg[4]),{profileId:id,finding:'review',firstId:id,secondId:distinct});
  return {rows:[{result:{status:'ready',finding:'review'}}]};
 });
 let enabled=false;const actor={kind:'verified',subject:distinct,sessionId:id};
 const server=createServer((req,res)=>{void handleB04(req,res,{verify:async h=>h?actor:{kind:'unauthorized'}},
   enabled?store:undefined,async request=>{const chunks=[];for await (const x of request)chunks.push(x);return JSON.parse(Buffer.concat(chunks).toString());});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try {
  const url='http://127.0.0.1:'+server.address().port+'/api/b04/routes';
  const post=(data,headers={Authorization:'Bearer synthetic'})=>fetch(url,{method:'POST',body:JSON.stringify({assignmentId:id,...data}),headers});
  assert.equal((await post({action:'evaluate'})).status,404);enabled=true;
  assert.equal((await post({action:'evaluate'},{})).status,401);
  assert.equal((await post({action:'record',finding:'review',firstId:id,secondId:distinct})).status,400);
  assert.equal((await post({action:'evaluate',garageId:distinct})).status,400);
  const result=await post({action:'evaluate'});
  assert.equal(result.status,200);assert.equal(result.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(await result.json(),{status:'ready',finding:'review'});
  assert.deepEqual(actions,['inputs','record']);assert.deepEqual(scopes,[[distinct,id,id],[distinct,id,id]]);
 }finally{server.close();await once(server,'close');}
});