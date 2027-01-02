import {createHash} from 'node:crypto';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile,readdir} from 'node:fs/promises';
import {Client} from 'pg';
import {createApi} from '../dist/server.js';
import {createAccountRightsService} from '../dist/account-rights-route.js';
import {createAccountRequestStatus,createAccountRequestCancel,handleAccountRequestStatus,handleAccountRequestCancel} from '../dist/account-request-status.js';
import {createAccountRightsPreparation,createAccountVehicleRightsPreparation,handleAccountRightsPreparation} from '../dist/account-rights-preparation.js';

// Existing app CI already owns a disposable PostgreSQL service. Never connect to hosted
// DEV, a user-configured database, or a local workstation. No workflow/secret change.
test('A19 restricted native owner, two-account rights fixtures and actual driver boundary', {skip:process.env.GITHUB_ACTIONS!=='true',timeout:120000},async()=>{
 const expected='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc';
 if(process.env.TEST_DATABASE_URL!==expected||process.env.DATABASE_URL!==expected)throw Error('A19 isolated CI database required');
 const root=new URL('../../../',import.meta.url);
 const read=path=>readFile(new URL(path,root),'utf8');
 const client=new Client({connectionString:expected});
 await client.connect();
 try{
  const q=await client.query("SELECT current_database()='scc' AS db, current_user='scc' AS role, current_setting('server_version_num')::int BETWEEN 170000 AND 179999 AS version, to_regnamespace('auth') IS NULL AND to_regnamespace('scc') IS NULL AS clean, (SELECT rolsuper FROM pg_roles WHERE rolname=current_user) AS super");
  assert.deepEqual(q.rows[0],{db:true,role:true,version:true,clean:true,super:true});
  await client.query('CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS; CREATE ROLE scc_runtime NOLOGIN NOBYPASSRLS;');
  await client.query(await read('prisma/tests/identity-provider-fixture.sql'));
  await client.query(await read('scripts/a01-auth-provider-boundary.sql'));
  const dirs=(await readdir(new URL('prisma/migrations/',root),{withFileTypes:true})).filter(e=>e.isDirectory()).map(e=>e.name).sort();
  const m33='20261214_m33_a19_account_rights';
  const m34='20261215_m34_a11_affiliate_link_reports';
  const m35='20261215_m35_c01_central_affiliate_queue';
  const m36='20261215_m36_c01_queue_valid_identities';
  const m37='20261215_m37_c01_unlinked_saved_inventory';
  const m38='20261215_m38_c01_owner_saved_url_queue';
  const m39='20261216_m39_c01_saved_url_link_drafts';
  const m40='20261216_m40_c01_verified_short_alias';
  const m41='20261216_m41_a12_analytics_reporting';
  const scc138='20261218_zz_scc138_saved_links_only';
  // This is a historical fixture: validate the entire pinned prefix, not the size
  // of the current repository. A later migration must never enter M33's baseline.
  const baseline=dirs.slice(0,dirs.indexOf(scc138)+1);
  assert.equal(baseline.length,44);
  assert.equal(baseline.indexOf(m33),34);
  assert.equal(createHash('sha256').update(baseline.join('\n')).digest('hex'),
   '3ce210f560d5b6ee4fee530eb58b842ba0c91b8c94ccc49b04e0b3ea2215768a');
  assert.deepEqual(baseline.slice(-13),[
   '20261214_m30b_pa03_partner_support',
   '20261214_m31_ux02_activity_recording',
   '20261214_m32_ux04_saved_link_replacement',
   m33,
   m34,
   m35,
   m36,
   m37,
   m38,
   m39,
   m40,
   m41,
   scc138,
  ]);
  // Rehearse A19's M33 against its exact 34-migration predecessor baseline.
  // The exact pre-M33 inventory is 130 RLS tables; downstream Commerce migrations are tested in the full isolated replay.
  for(const dir of dirs.slice(0,dirs.indexOf(m33)))await client.query(await read('prisma/migrations/'+dir+'/migration.sql'));
  // Same restricted catalog ownership as the existing isolated PA02 rehearsal.
  await client.query(`ALTER SCHEMA scc OWNER TO scc_migration_login;
  DO $parity$ DECLARE q record; BEGIN
   FOR q IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',q.relname); END LOOP;
   FOR q IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' LOOP EXECUTE format('ALTER TYPE scc.%I OWNER TO scc_migration_login',q.typname); END LOOP;
   FOR q IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f' LOOP EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',q.signature); END LOOP;
   IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>130 THEN RAISE EXCEPTION 'restricted RLS baseline'; END IF;
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected migration role privilege'; END IF;
  END $parity$;`);
  await client.query('SET ROLE scc_migration_login');
  const registered=await read('prisma/migrations/'+m33+'/migration.sql');
  const stagedStatus=await read('prisma/a19-candidate/account-request-status.sql');
  const stagedPrepare=await read('prisma/a19-candidate/account-rights-preparation.sql');
  const marker='-- Additional internal export scope, never bypasses A15 owner/period admission.';
  const stagedBody=s=>s.slice(s.indexOf('BEGIN;\n')+7);
  // Compose the previously qualified fragments with an explicit SQL statement boundary.
  // The staged status file may have no final newline before COMMIT, so fixed-width slicing
  // can accidentally concatenate the final GRANT with the next CREATE FUNCTION.
  const statusBody=stagedBody(stagedStatus).replace(/COMMIT;\s*$/,'').trimEnd();
  const preparationBody=stagedBody(stagedPrepare.split(marker)[0]).trimStart();
  const expectedBody=statusBody+'\n'+preparationBody+'COMMIT;\n';
  assert.equal(stagedBody(registered),expectedBody,'registered SQL equals previously qualified active function bodies');
  await client.query(registered);
  await client.query('RESET ROLE');
  const native=await client.query("SELECT count(*)::int AS n FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('a19_account_request_status','a19_account_request_cancel','a19_account_rights_prepare') AND p.prosecdef AND p.proowner='scc_migration_login'::regrole AND NOT has_function_privilege('anon',p.oid,'EXECUTE') AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE') AND NOT has_function_privilege('service_role',p.oid,'EXECUTE') AND has_function_privilege('scc_app_login',p.oid,'EXECUTE')");
  assert.equal(native.rows[0].n,3);
  const dormantAbsent=async()=>assert.equal((await client.query("SELECT to_regprocedure('scc.a19_account_vehicle_rights_prepare(uuid,uuid,uuid,uuid)') IS NULL AS absent")).rows[0].absent,true);
  await dormantAbsent();
  await client.query(await read('prisma/a19-candidate/account-request-status.test.sql'));
  // Keep the earlier dormant export fixture intact, but never register this
  // extra function in the migration or expose it in the active HTTP test.
  await client.query('SET ROLE scc_migration_login');
  await client.query('BEGIN;\n'+marker+stagedPrepare.split(marker)[1]);
  await client.query('RESET ROLE');
  await client.query(await read('prisma/a19-candidate/account-rights-preparation.test.sql'));
  await client.query('SET ROLE scc_migration_login');
  await client.query('DROP FUNCTION scc.a19_account_vehicle_rights_prepare(uuid,uuid,uuid,uuid)');
  await client.query('RESET ROLE');
  await dormantAbsent();
  // Real pg driver through the actual A19 adapters and handlers with verified-identity fixtures.
  // This is not a claim of shared server route mount or live OAuth.
  const a='00000000-0000-4000-8000-000000000195',b='00000000-0000-4000-8000-000000000196';
  const sa='10000000-0000-4000-8000-000000000195',sb='10000000-0000-4000-8000-000000000196';
  await client.query('BEGIN');
  await client.query('INSERT INTO auth.users(id) VALUES($1),($2)',[a,b]);
  await client.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2),($3,$4)',[sa,a,sb,b]);
  await client.query('SET LOCAL ROLE scc_app_login');
  for(const [subject,session] of [[a,sa],[b,sb]]){
   assert.equal((await client.query('SELECT scc.identity_admit($1,$2) AS r',[subject,session])).rows[0].r.status,'active');
  }
  const enqueue=async(subject,session,kind)=>(await client.query('SELECT scc.identity_account_request($1,$2,$3) AS r',[subject,session,kind])).rows[0].r.requestId;
  const e=await enqueue(a,sa,'export'),d=await enqueue(a,sa,'delete'),other=await enqueue(b,sb,'export');
  const verify=async h=>h==='Bearer a'?{kind:'verified',subject:a,sessionId:sa,providers:['google']}:h==='Bearer b'?{kind:'verified',subject:b,sessionId:sb,providers:['google']}:{kind:'unauthorized'};
  // Production pool queries are autocommitted. Inside this rollback-only fixture,
  // isolate the actual missing post-M33 routine so the legacy read can run.
  const pooled={query:async(sql,params)=>{
   if(!sql.includes('scc.a19_account_rights_prepare_review_v1('))return client.query(sql,params);
   await client.query('SAVEPOINT a19_optional_review');
   try{return await client.query(sql,params);}
   catch(error){
    await client.query('ROLLBACK TO SAVEPOINT a19_optional_review');
    assert.equal(error.code,'42883');throw error;
   }finally{await client.query('RELEASE SAVEPOINT a19_optional_review');}
  }};
  const status=createAccountRequestStatus(client),cancel=createAccountRequestCancel(client),prepare=createAccountRightsPreparation(pooled),vehicle=createAccountVehicleRightsPreparation(client);
  const own=await handleAccountRequestStatus('GET','Bearer a',{verify,read:status});
  assert.equal(own.code,200);assert.deepEqual(own.body.exports.map(x=>x.id),[e]);assert.deepEqual(own.body.deletions.map(x=>x.id),[d]);
  assert.equal((await handleAccountRequestStatus('GET',undefined,{verify,read:status})).code,401);
  const request=async(kind,requestId,token='Bearer a')=>handleAccountRightsPreparation('POST',token,{verify,prepare,readBody:async()=>({kind,requestId})});
  const summary=await request('export',e);assert.equal(summary.code,200);assert.equal(summary.body.completeness,'PARTIAL');assert.equal(summary.body.released,false);assert.equal('data' in summary.body,false);
  assert.equal((await request('export',other)).code,403);assert.equal((await request('export',e,'Bearer b')).code,403);
  const deletion=await request('delete',d);assert.equal(deletion.code,200);assert.equal(deletion.body.executionAllowed,false);assert.equal(deletion.body.completed,false);
  // The intentionally absent function raises 42883 and aborts the current PG transaction.
  // Isolate that expected failure without weakening the unavailable assertion.
  await client.query('SAVEPOINT a19_dormant_probe');
  try{
   assert.equal((await vehicle(a,sa,e,null)).status,'unavailable');
  }finally{
   await client.query('ROLLBACK TO SAVEPOINT a19_dormant_probe');
   await client.query('RELEASE SAVEPOINT a19_dormant_probe');
  }
  const withdraw=async(requestId)=>handleAccountRequestCancel('POST','Bearer a',{verify,cancel,readBody:async()=>({kind:'delete',requestId})});
  assert.equal((await withdraw(d)).code,200);assert.equal((await withdraw(d)).code,200);assert.equal((await request('delete',d)).code,409);
  assert.equal((await status(b,sb)).exports[0].id,other);assert.equal((await status(a,sa)).exports[0].state,'PENDING');
  // Actual shared application router and its own bounded JSON reader, using the
  // same restricted fixture connection and existing account-request writer.
  const service=createAccountRightsService(pooled);
  const server=createApi({
   health:async()=>({status:'ready'}),
   accountRights:service,
   requestAccountControl:async(subject,session,kind)=>(await client.query('SELECT scc.identity_account_request($1,$2,$3) AS r',[subject,session,kind])).rows[0].r
  },'a19-isolated-fixture',{verify,config:()=>null});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const url='http://127.0.0.1:'+server.address().port+'/api/identity/requests/';
  const send=async(path,kind,requestId,token='Bearer a')=>fetch(url+path,{method:'POST',headers:{Authorization:token,'Content-Type':'application/json'},body:JSON.stringify({kind,requestId})});
  try{
   const list=await fetch(url+'status',{headers:{Authorization:'Bearer a'}});
   assert.equal(list.status,200);assert.equal(list.headers.get('cache-control'),'no-store');assert.deepEqual((await list.json()).exports.map(x=>x.id),[e]);
   assert.equal((await fetch(url+'status')).status,401);
   assert.equal((await fetch(url+'prepare',{headers:{Authorization:'Bearer a'}})).status,405);
   assert.equal((await send('prepare','export',other)).status,403);
   const prepared=await send('prepare','export',e);assert.equal(prepared.status,200);assert.equal(prepared.headers.get('cache-control'),'no-store');const result=await prepared.json();assert.equal(result.completeness,'PARTIAL');assert.equal('data' in result,false);
   assert.equal((await send('cancel','delete',d)).status,200);
   assert.equal((await send('prepare','delete',d)).status,409);
   assert.equal((await fetch(url+'internal-history')).status,404);
   const original=await fetch(url+'export',{method:'POST',headers:{Authorization:'Bearer a'}});assert.equal(original.status,202);assert.equal((await original.json()).requestId,e);
   assert.equal((await fetch(url+'export',{method:'POST',headers:{Authorization:'Bearer a','Content-Type':'application/json'},body:'{}'})).status,400);
   assert.equal((await fetch(url+'cancel',{method:'POST',headers:{Authorization:'Bearer a','Content-Type':'application/json'},body:'{'})).status,400);
  }finally{await new Promise(resolve=>server.close(resolve));}
  await client.query('ROLLBACK');
  const empty=await client.query('SELECT (SELECT count(*) FROM auth.users)::int AS users,(SELECT count(*) FROM scc."ExportRequest")::int AS exports,(SELECT count(*) FROM scc."DeletionRequest")::int AS deletions');
  assert.deepEqual(empty.rows[0],{users:0,exports:0,deletions:0});
  console.log('A19 registered M33 + restricted PostgreSQL + shared createApi HTTP boundary: PASS; dormant function absent; fixture rows rolled back');
 }finally{
  // The existing CI service is discarded by GitHub after the job. No persistent resource.
  try{await client.query('ROLLBACK');await client.query('RESET ROLE');}finally{await client.end();}
 }
});