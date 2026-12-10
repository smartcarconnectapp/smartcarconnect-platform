import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
const subject='00000000-0000-4000-8000-000000000041',sessionId='10000000-0000-4000-8000-000000000041',vehicleId='20000000-0000-4000-8000-000000000041';
test('service API identity, path, scope and status boundary',async()=>{
 let calls=0,status='ready';
 const api=createApi({health:async()=>({status:'ready'}),personalServices:async(s,ss,v,d)=>{calls++;assert.equal(s,subject);assert.equal(ss,sessionId);assert.equal(v,vehicleId);return {status,vehicleId,entries:[],eligible:[],tasks:[]};}},'fixture',{verify:async(h)=>h==='Bearer fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port,headers={Authorization:'Bearer fixture','Content-Type':'application/json'};
 const post=(path,details,extra={})=>fetch(base+path,{method:'POST',headers,body:JSON.stringify({vehicleId,details,...extra})});
 try{
 assert.equal((await fetch(base+'/api/services/list',{method:'POST'})).status,401);assert.equal(calls,0);
 assert.equal((await post('/api/services/list',{action:'record'})).status,400);assert.equal(calls,0);
 assert.equal((await post('/api/services/list',{action:'list'},{accountId:'foreign'})).status,400);assert.equal(calls,0);
 assert.equal((await post('/api/services/list',{action:'list',period:'2025',scope:'all'})).status,200);
 assert.equal((await post('/api/services/record',{action:'record'})).status,200);
 status='denied';assert.equal((await post('/api/services/list',{action:'list'})).status,403);
 status='unavailable';assert.equal((await post('/api/services/list',{action:'list'})).status,503);
 }finally{await new Promise(r=>api.close(r));}
});
