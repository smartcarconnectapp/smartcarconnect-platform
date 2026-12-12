import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
const subject='00000000-0000-4000-8000-000000000101',sessionId='10000000-0000-4000-8000-000000000101';
test('saved product authenticated API routing and error boundary',async()=>{
 let calls=0,status='ready';
 const api=createApi({health:async()=>({status:'ready'}),savedProducts:async(s,ss,p)=>{calls++;assert.equal(s,subject);assert.equal(ss,sessionId);assert.equal(p.action,'list');return status==='ready'?{status,items:[]}:{status};}},'fixture',{verify:async(h)=>h==='Bearer fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port,headers={Authorization:'Bearer fixture','Content-Type':'application/json'};
 const post=(body)=>fetch(base+'/api/saved-products',{method:'POST',headers,body:JSON.stringify(body)});
 try{
 assert.equal((await fetch(base+'/api/saved-products',{method:'POST'})).status,401);assert.equal(calls,0);
 assert.equal((await fetch(base+'/api/saved-products')).status,405);
 assert.equal((await post([])).status,400);assert.equal(calls,0);
 assert.deepEqual(await (await post({action:'list'})).json(),{status:'ready',items:[]});
 for(const [state,code] of [['invalid',400],['denied',403],['conflict',409],['limit',409],['unavailable',503]]){status=state;assert.equal((await post({action:'list'})).status,code);}
 }finally{await new Promise(r=>api.close(r));}
});
