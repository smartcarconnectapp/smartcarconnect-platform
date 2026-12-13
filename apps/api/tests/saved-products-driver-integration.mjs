import assert from 'node:assert/strict';
import pg from 'pg';
import {readFile} from 'node:fs/promises';
import {createDatabase} from '../dist/database.js';
import {createApi} from '../dist/server.js';
const url=process.env.SCC_ISOLATED_EXPENSE_URL;assert.equal(url,'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc');
const subject='00000000-0000-4000-8000-000000000004',sessionId='10000000-0000-4000-8000-000000000004';
const other='00000000-0000-4000-8000-000000000003',otherSession='10000000-0000-4000-8000-000000000003';
const db=createDatabase({DATABASE_URL:url}),api=createApi(db,'isolated-a10',{verify:async h=>h==='Bearer own'?{kind:'verified',subject,sessionId,providers:['google']}:h==='Bearer other'?{kind:'verified',subject:other,sessionId:otherSession,providers:['google']}:{kind:'unauthorized'},config:()=>null});
try{
 await new Promise(r=>api.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+api.address().port;
 const post=(path,p,token='own')=>fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(p)});
 const saved='/api/saved-products',offers='/api/catalog/offers';
 const id='a1000000-0000-4000-8000-000000000051',p={action:'save',requestId:id,url:'https://shopee.co.th/product/321/654'};
 assert.equal((await post(saved,p,'invalid')).status,401);
 const responses=await Promise.all(Array.from({length:4},()=>post(saved,p)));for(const r of responses){assert.equal(r.status,200);assert.equal((await r.json()).items.filter(i=>i.id===id).length,1);}
 const hidden=await post(saved,{action:'export'},'other');assert.equal(hidden.status,200);assert.equal((await hidden.json()).items.some(i=>i.id===id),false);
 assert.equal((await post(saved,{action:'edit',id,expectedRevision:1,title:'foreign',category:'',scope:'VEHICLE'},'other')).status,403);
 const click={action:'click',id,requestId:'a1000000-0000-4000-8000-000000000052'};
 for(const r of await Promise.all([post(saved,click),post(saved,click)])){assert.equal(r.status,200);const row=(await r.json()).items.find(i=>i.id===id);assert.equal(row.clickCount,1);assert.equal(row.purchaseCount,0);}
 const exported=await post(saved,{action:'export'});assert.equal(exported.status,200);assert.equal((await exported.json()).items.find(i=>i.id===id).events.length,1);
 assert.equal((await post(offers,{action:'list'})).status,403);
 assert.equal((await post('/api/admin/affiliate',{action:'list'},'invalid')).status,401);
 assert.equal((await post('/api/admin/affiliate',{action:'list'})).status,403);
 const deferred=await post('/api/admin/affiliate',{action:'recordObservation',requestId:'a1100000-0000-4000-8000-000000000011',accountId:'00000000-0000-4000-8000-000000000099',reportRef:'fixture-report',orderKey:'fixture-order',lineKey:'fixture-line',eventKey:'fixture-event',orderStatus:'pending',commissionStatus:'PENDING',amount:'12.34',occurredAt:'2026-01-01T00:00:00Z',confirmed:true});
 assert.equal(deferred.status,400);assert.deepEqual(await deferred.json(),{error:'invalid_affiliate'});
 assert.equal((await post('/api/admin/affiliate',{action:'draftAccount',requestId:'a1100000-0000-4000-8000-000000000010',externalAccountRef:'denied-fixture'},'other')).status,403);
 const pull=await post(offers,{action:'pull',vehicleId:'20000000-0000-4000-8000-000000000004',category:'ENGINE_OIL'});assert.equal(pull.status,200);const result=await pull.json();assert.equal(result.releaseReady,false);assert.deepEqual(result.items,[]);
 assert.equal((await post(offers,{action:'pull',vehicleId:'20000000-0000-4000-8000-000000000099',category:'ENGINE_OIL'})).status,403);
 const removed=await post(saved,{action:'remove',id,expectedRevision:1});assert.equal(removed.status,200);assert.equal((await removed.json()).items.some(i=>i.id===id),false);
 console.log('A10 real HTTP/PostgreSQL saved product, retry, isolation, export, remove and pull boundary PASS');
}finally{await new Promise(r=>api.close(r));await db.close();}

 // Exercise the actual staged category migration on the existing disposable PostgreSQL.
 // Do not change the shared migration ledger or any later test's schema while M25 is pending.
 // Same restricted owner as DEV, one rollback-only transaction. No hosted credentials.
 assert.equal(process.env.MIGRATION_DATABASE_URL,'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public');
 const isolated=new pg.Client({connectionString:'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc'});
 const migration=await readFile(new URL('../../../prisma/commerce/saved-product-categories.sql',import.meta.url),'utf8');
 const acceptance=await readFile(new URL('../../../prisma/commerce/saved-product-categories-test.sql',import.meta.url),'utf8');
 function transactionBody(source,end){
  assert.equal((source.match(/^BEGIN;$/gm)||[]).length,1);
  assert.equal((source.match(new RegExp('^'+end+';$','gm'))||[]).length,1);
  return source.replace(/^BEGIN;$/m,'').replace(new RegExp('^'+end+';$','m'),'');
 }
 await isolated.connect();
 try {
  await isolated.query('BEGIN');
  const legacy='00000000-0000-4000-8000-000000000153',legacySession='10000000-0000-4000-8000-000000000153';
  await isolated.query('INSERT INTO auth.users(id) VALUES($1)',[legacy]);
  await isolated.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[legacySession,legacy]);
  await isolated.query('SET LOCAL ROLE scc_app_login');
  const native=async (payload)=>(await isolated.query('SELECT scc.a11_saved_products($1,$2,$3::jsonb) r',[legacy,legacySession,JSON.stringify(payload)])).rows[0].r;
  assert.equal((await isolated.query('SELECT scc.identity_admit($1,$2) r',[legacy,legacySession])).rows[0].r.status,'active');
  const rows=[
   {id:'c5500000-0000-4000-8000-000000000011',url:'https://shopee.co.th/product/123/456',category:'Oil',scope:'VEHICLE'},
   {id:'c5500000-0000-4000-8000-000000000012',url:'https://shopee.co.th/product/123/457',category:'oil',scope:'PERSONAL'}
  ];
  for(const row of rows){
   assert.equal((await native({action:'save',requestId:row.id,url:row.url,scope:row.scope})).status,'ready');
   assert.equal((await native({action:'edit',id:row.id,expectedRevision:1,title:'Legacy '+row.category,category:row.category,scope:row.scope})).status,'ready');
  }
  assert.equal((await native({action:'click',id:rows[0].id,requestId:'c5500000-0000-4000-8000-000000000013'})).status,'ready');
  await isolated.query('RESET ROLE');
  const snapshot=async()=> (await isolated.query(`SELECT to_jsonb(p)-'category'-'categoryId' AS row,
    (SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.id),'[]'::jsonb) FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id) AS events
    FROM scc."SavedProduct" p WHERE p.id=ANY($1::uuid[]) ORDER BY p.id`,[rows.map(r=>r.id)])).rows;
  const before=await snapshot();
  // Existing ownership fixture covers tables; make the actual M18 helpers consistent in this transaction.
  const funcs=(await isolated.query(`SELECT format('ALTER FUNCTION %s OWNER TO scc_migration_login',p.oid::regprocedure) ddl FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND left(p.proname,4)='a11_'`)).rows;
  assert.ok(funcs.length>0);
  for(const row of funcs)await isolated.query(row.ddl);
  await isolated.query('SET LOCAL ROLE scc_migration_login');
  assert.equal((await isolated.query('SELECT current_user u')).rows[0].u,'scc_migration_login');
  await isolated.query(transactionBody(migration,'COMMIT'));
  await isolated.query('RESET ROLE');
  assert.deepEqual(await snapshot(),before,'legacy IDs, scope, original URLs, timestamps, title, revision and events preserved');
  await isolated.query('SET LOCAL ROLE scc_app_login');
  const after=await native({action:'list'});
  assert.equal(after.status,'ready');assert.equal(after.categories.length,1);assert.equal(after.items.length,2);
  assert.ok(after.items.every(i=>i.categoryId===after.categories[0].id));
  const edit={action:'edit',id:rows[0].id,expectedRevision:2,title:'Legacy Oil',category:' OIL ',scope:'VEHICLE'};
  assert.equal((await native(edit)).status,'ready');assert.equal((await native(edit)).status,'ready');
  await isolated.query('RESET ROLE');
  await isolated.query(transactionBody(acceptance,'ROLLBACK'));
  await isolated.query('ROLLBACK');
  assert.equal((await isolated.query(`SELECT to_regclass('scc."SavedProductCategory"') IS NULL absent`)).rows[0].absent,true);
  console.log('Commerce staged restricted-owner category upgrade, legacy preservation, native lifecycle and rollback PASS');
 }finally{await isolated.query('ROLLBACK').catch(()=>{});await isolated.end();}
