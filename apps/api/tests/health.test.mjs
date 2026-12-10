import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createApi} from '../dist/server.js';
import {createDatabase} from '../dist/database.js';
test('health reports actual dependency state and does not expose data',async()=>{
 let ready=false;
 const api=createApi({health:async()=>({status:ready?'ready':'unavailable'})},'test-rev');
 await new Promise(r=>api.listen(0,'127.0.0.1',r));
 const base='http://127.0.0.1:'+api.address().port;
 try{
  const live=await fetch(base+'/api/health/live');assert.equal(live.status,200);assert.equal((await live.json()).revision,'test-rev');
  assert.equal((await fetch(base+'/api/health/ready')).status,503);
  ready=true;assert.equal((await fetch(base+'/api/health/ready')).status,200);
  assert.equal((await fetch(base+'/api/health/ready',{method:'POST'})).status,405);
  assert.equal((await fetch(base+'/api/vehicles')).status,404);
 }finally{await new Promise(r=>api.close(r));}
});
test('missing database config and invalid DEV endpoint fail closed',async()=>{
 assert.equal((await createDatabase({}).health()).status,'unconfigured');
 assert.throws(()=>createDatabase({SCC_ENV:'dev',DATABASE_URL:'postgresql://postgres:fixture@localhost:5432/postgres'}));
});
test('real isolated PostgreSQL connection', {skip:!process.env.TEST_DATABASE_URL}, async()=>{
 const db=createDatabase({DATABASE_URL:process.env.TEST_DATABASE_URL});
 try{assert.equal((await db.health()).status,'ready');}finally{await db.close();}
});
