import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {createB06Store,handleB06} from '../dist/b06-review-route.js';
const id=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
test('driver context resolves on server and disallows owner action over HTTP',async()=>{
 const calls=[];let enabled=false;
 const store=createB06Store(async(sql,args)=>{
  calls.push(args);
  return {rows:[{result:sql.includes('b06_driver_assignment')?id(7):{status:'ready',revision:1,caseState:'open'}}]};
 });
 const identity={verify:async authorization=>authorization?{kind:'verified',subject:id(1),sessionId:id(2)}:{kind:'unauthorized'}};
 const server=createServer((req,res)=>{void handleB06(req,res,identity,enabled?store:undefined,async req=>{
  const chunks=[];for await (const x of req)chunks.push(x);return JSON.parse(Buffer.concat(chunks).toString());});});
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try{
  const path='http://127.0.0.1:'+server.address().port+'/api/b06/review';
  const body={organizationId:id(3),vehicleId:id(4),periodId:id(5),caseId:id(6),action:'append',kind:'explanation',label:'other',expectedVersion:0,note:'road closed'};
  const post=(b=body,h={Authorization:'Bearer fixture'})=>fetch(path,{method:'POST',headers:h,body:JSON.stringify(b)});
  assert.equal((await post()).status,404);enabled=true;
  assert.equal((await post(body,{})).status,401);
  assert.equal((await post({...body,kind:'resolved'})).status,403);
  assert.equal((await post({...body,assignmentId:id(9)})).status,400);
  assert.equal(calls.length,0);
  const r=await post();assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(calls[0],[id(1),id(2),id(3),id(4),id(5)]);
  assert.deepEqual(calls[1].slice(0,5),[id(1),id(2),id(7),id(6),'append']);
 }finally{server.close();await once(server,'close');}
});