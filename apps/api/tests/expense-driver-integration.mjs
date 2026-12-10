// Disposable CI PostgreSQL only. No provider tokens or hosted DEV credentials.
import assert from 'node:assert/strict';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;
assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const subject='00000000-0000-4000-8000-000000000004',sessionId='10000000-0000-4000-8000-000000000004',vehicleId='20000000-0000-4000-8000-000000000004';
const db=createDatabase({DATABASE_URL:url});
const api=createApi(db,'isolated-driver',{verify:async(h)=>h==='Bearer isolated-fixture'?{kind:'verified',subject,sessionId,providers:['google']}:{kind:'unauthorized'},config:()=>null});
try {
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 const base='http://127.0.0.1:'+api.address().port;
 const post=(path,details,vehicle=vehicleId,authorized=true)=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(authorized?{Authorization:'Bearer isolated-fixture'}:{})},body:JSON.stringify({vehicleId:vehicle,details})});
 const p={action:'list',period:'2025-04',scope:'vehicle'};
 const calls=await Promise.all([post('/api/expenses/list',p),post('/api/usage/list',{action:'list'})]);
 assert.equal(calls[0].status,200);assert.equal(calls[1].status,200);
 const list=await calls[0].json();assert.equal(list.status,'ready');assert.equal(list.vehicleId,vehicleId);assert.equal(list.count,2);assert.equal(list.totals[0].amount,'650.25');assert.equal(list.categories.length,14);
 assert.equal((await post('/api/expenses/list',p,vehicleId,false)).status,401);
 assert.equal((await post('/api/expenses/list',p,'20000000-0000-4000-8000-000000000099')).status,403);
 const all=await post('/api/expenses/list',{action:'list',period:'2025',scope:'all'});assert.equal(all.status,200);assert.equal((await all.json()).totals[0].amount,'650.25');
 console.log('PASS actual isolated PostgreSQL driver, API, concurrent A03/A04 reads, exact canonical sum and admission');
}finally{await new Promise(resolve=>api.close(resolve));await db.close();}
