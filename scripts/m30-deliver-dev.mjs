import {checkSource} from './m30-github-read.mjs';
import {spawnSync} from 'node:child_process';
import {randomBytes,createHash,createHmac,pbkdf2Sync,X509Certificate} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted',ref='dlgqnjsyseshrsetdvte';
const candidate='58611c3b61d82b62134d133d4059d2523d97b99e',priorMain='478bc945be7ee8dae975fd532365dc94a4d2e378';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics','20261210_m06_identity_access','20261210_m07_personal_garage','20261211_m08_personal_usage','20261211_m09_personal_expenses','20261211_m10_personal_services','20261211_m11_personal_maintenance','20261211_m12_personal_service_plan','20261211_m13_a08_parts_catalog','20261211_m14_a09_curated_drafts','20261211_m15_a09_backoffice','20261212_m16_a10_saved_products','20261212_m17_a11_affiliate_admin','20261212_m18_a11_central_matching','20261213_a13_family_sharing','20261213_a14_temporary_evidence','20261213_a14_verification_retention','20261213_a14_z_capture_first','20261213_a15_personal_history','20261213_z_platform_member_overview','20261213_zz_a16_provider_relationship','20261213_zzz_commerce_categories','20261213_zzz_fleet_workspace','20261214_m28_commerce_category_icons','20261214_m29_a17_mixed_use','20261214_m30_pa02_public_queue'];
const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join('prisma','migrations',n,'migration.sql'))).digest('hex'));
const temp=mkdtempSync(join(tmpdir(),'scc-m30-'));
const pw=randomBytes(32).toString('hex');console.log('::add-mask::'+pw);
const clean={...process.env};for(const k of ['SCC_DEV_ADMIN_URL','SCC_DEV_CA_PEM','GH_TOKEN','MIGRATION_DATABASE_URL','DATABASE_URL'])delete clean[k];
let admin,ca,changed=false,stage='preflight';
function failureClass(stderr){const s=String(stderr||'').toLowerCase();return /password authentication failed|password has expired|invalid password/.test(s)?'AUTHENTICATION':/tenant or user not found|role .* does not exist/.test(s)?'POOLER_OR_ROLE':/certificate|ssl error|tls error/.test(s)?'TLS':/timeout|timed out|connection refused|could not translate host|network is unreachable/.test(s)?'NETWORK':/permission denied|insufficient privilege/.test(s)?'PRIVILEGE':'OTHER';}
assert.equal(failureClass('password authentication failed'),'AUTHENTICATION');assert.equal(failureClass('certificate verify failed'),'TLS');
function run(cmd,args,env=clean,input='',allow=false){
 const p=spawnSync(cmd,args,{env,input,encoding:'utf8',maxBuffer:4*1024*1024});
 if(p.error)throw Error(cmd+' could not execute');
 if(p.status!==0&&!allow){console.error(stage+': '+cmd+' exited '+p.status+' class='+failureClass(p.stderr));if(!hosted)console.error(p.stderr);else if(cmd==='npx'){const code=String(p.stderr||'').match(/\bP\d{4}\b/);if(code)console.error('Prisma error code: '+code[0]);}throw Error(cmd+' failed');}return p;
}
function pgEnv(u){return {...clean,PGHOST:u.hostname,PGPORT:u.port||'5432',PGDATABASE:u.pathname.slice(1),PGUSER:decodeURIComponent(u.username),PGPASSWORD:decodeURIComponent(u.password),PGCONNECT_TIMEOUT:'10',PGSSLMODE:hosted?'verify-full':'disable',...(hosted?{PGSSLROOTCERT:ca}:{})};}
function query(u,sql,allow=false){return run('psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-v','VERBOSITY=terse'],pgEnv(u),sql,allow);}
function scalar(u,sql){return query(u,sql).stdout.trim();}
function history(u){return scalar(u,"SELECT migration_name||'|'||checksum FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL ORDER BY migration_name;").split('\n');}
function scram(p){const salt=randomBytes(16),salted=pbkdf2Sync(p,salt,4096,32,'sha256');const client=createHmac('sha256',salted).update('Client Key').digest();const stored=createHash('sha256').update(client).digest('base64');const server=createHmac('sha256',salted).update('Server Key').digest('base64');return 'SCRAM-SHA-256$4096:'+salt.toString('base64')+'$'+stored+':'+server;}
function prisma(u,args){const v=new URL(u);v.searchParams.set('schema','scc_migration');v.searchParams.set('sslmode',hosted?'require':'disable');if(hosted){v.searchParams.set('sslaccept','strict');v.searchParams.set('sslcert',ca);}const url=v.toString();console.log('::add-mask::'+url);const p=run('npx',['--no-install','prisma',...args],{...clean,MIGRATION_DATABASE_URL:url});if(!hosted)console.log(p.stdout);else console.log('Prisma '+args.join(' ')+' successful');}
async function verifyMigrationLogin(probe,checkWindow,delay,allowRefresh){
 const first=probe();
 if(first.status===0){assert.equal(first.stdout.trim(),'scc_migration_login');return;}
 if(!allowRefresh||first.status!==2||failureClass(first.stderr)!=='AUTHENTICATION')throw Error('Migration login rejected: '+failureClass(first.stderr));
 // Supavisor may reject the first connection after a password rotation. Do not rotate again or retry rapidly.
 console.log('Fresh migration credential authentication rejected; one delayed cache-refresh retry');
 await delay(90000);
 checkWindow();
 const second=probe();
 if(second.status!==0)throw Error('Migration login still rejected after one delayed retry: '+failureClass(second.stderr));
 assert.equal(second.stdout.trim(),'scc_migration_login');
}
async function testMigrationLogin(){
 let calls=0,waits=0,checks=0;
 const ok={status:0,stdout:'scc_migration_login'},bad={status:2,stderr:'password authentication failed'};
 await verifyMigrationLogin(()=>++calls===1?bad:ok,()=>{checks++;},async ms=>{assert.equal(ms,90000);waits++;},true);
 assert.deepEqual([calls,waits,checks],[2,1,1]);
 calls=0;await assert.rejects(verifyMigrationLogin(()=>{calls++;return bad;},()=>{},async()=>{},true),/still rejected/);assert.equal(calls,2);
 calls=0;await assert.rejects(verifyMigrationLogin(()=>{calls++;return {status:2,stderr:'certificate verify failed'};},()=>{},async()=>{},true),/TLS/);assert.equal(calls,1);
 calls=0;await assert.rejects(verifyMigrationLogin(()=>{calls++;return bad;},()=>{throw Error('window insufficient');},async()=>{},true),/window insufficient/);assert.equal(calls,1);
 console.log('PASS bounded migration authentication refresh, permanent TLS failure and validity fence');
}

function inventory(count,enumCount=55,unfinished=0){
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='scc'"),String(count));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole"),String(count));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND n.nspname IN ('scc','scc_migration') AND c.relkind='r' AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login') AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls OR rolreplication)"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL"),String(unfinished));
 assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' AND t.typowner='scc_migration_login'::regrole"),String(enumCount));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner<>'scc_migration_login'::regrole"),'0');
 assert.equal(scalar(admin,"SELECT (has_function_privilege('scc_migration_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
}
function closed(){assert.equal(scalar(admin,"SELECT (NOT rolcanlogin)::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');assert.equal(scalar(admin,"SELECT count(*) FROM pg_stat_activity WHERE usename='scc_migration_login'"),'0');}
try{
 assert.equal(run('git',['rev-parse','HEAD']).stdout.trim(),candidate,'exact product candidate mismatch');
 assert.deepEqual(readdirSync('prisma/migrations').filter(n=>n!=='migration_lock.toml').sort(),names);
 if(hosted){
  assert.equal(process.env.GITHUB_REPOSITORY,'smartcarconnectapp/smartcarconnect-platform');
  assert.equal(process.env.GITHUB_REF,'refs/heads/pa02/m30-dev-delivery');
  assert.equal(process.env.GITHUB_EVENT_NAME,'workflow_dispatch');
  assert.equal(process.env.GITHUB_ACTOR,'smartcarconnectapp');
  assert.equal(process.env.GITHUB_RUN_ATTEMPT,'1');
  await checkSource();
  assert(process.env.SCC_DEV_ADMIN_URL&&process.env.SCC_DEV_CA_PEM,'approved DEV connection prerequisites missing');
  admin=new URL(process.env.SCC_DEV_ADMIN_URL);
  assert(['postgres:','postgresql:'].includes(admin.protocol)&&/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(admin.hostname)&&admin.port==='5432'&&admin.pathname==='/postgres'&&decodeURIComponent(admin.username)==='postgres.'+ref&&admin.password,'wrong DEV endpoint');
  console.log('::add-mask::'+decodeURIComponent(admin.password));admin.search='';admin.hash='';
  ca=join(temp,'ca.pem');new X509Certificate(process.env.SCC_DEV_CA_PEM);writeFileSync(ca,process.env.SCC_DEV_CA_PEM,{mode:0o600});
 }else admin=new URL('postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_pa02_rehearsal');
 assert.equal(scalar(admin,'SELECT current_user'),hosted?'postgres':'scc');
 assert.deepEqual(history(admin),expected.slice(0,29),'expected exact prior 29-migration ledger');
 inventory(126,57,1);closed();
 const failedName=names[29],failedChecksum='6864ba721437d93610d0e4df5b14fea9bffa6572c85f60c404f458ae5061bc02';
 assert.equal(scalar(admin,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='"+failedName+"' AND checksum='"+failedChecksum+"' AND finished_at IS NULL AND rolled_back_at IS NULL AND applied_steps_count=0"),'1','unexpected failed migration record');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='"+failedName+"'"),'1','unexpected additional M30 history');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname='scc_runtime'"),'0','legacy role parity changed');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relname IN ('CommerceListingSubmission','CommerceCentralCategory','CommerceOwnerPushSubscription','CommerceOwnerPushNotice')"),'0','partial M30 objects');
 assert.equal(scalar(admin,"SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND ((table_name='SavedProductEvent' AND column_name='privatePurchasePriceThb') OR (table_name='CommerceComparisonGroup' AND column_name='centralCategoryId'))"),'0','partial M30 columns');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('a11_pa02_public_missing','a11_pa02_owner_push')"),'0','partial M30 functions');
 if(hosted){
  assert.equal(scalar(admin,"SELECT (NOT scc.a11_release_current('A11_PRIVATE_MATCHING') AND NOT scc.a11_release_current('A11_AFFILIATE_HANDOFF'))::int"),'1','affiliate releases must remain disabled before any effect');
  assert.equal(scalar(admin,"SELECT count(*) FROM scc.a11_eligible_links()"),'0','live eligible links are outside approved scope');
 }
 if(hosted){
  assert.equal(scalar(admin,"SELECT count(*) FROM storage.buckets"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[] AND versioning_status='DISABLED' AND lifecycle_configuration IS NULL"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM storage.objects WHERE bucket_id<>'scc-temp-evidence'"),'0');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects'"),'3');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_read' AND qual LIKE '%object.get_authenticated_info%'"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname='scc_a14_cleanup_login' AND NOT rolcanlogin"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_stat_activity WHERE usename='scc_a14_cleanup_login'"),'0');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_namespace WHERE nspname='scc_evidence_access'"),'1');
 }
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc'"),'63');
 assert.equal(scalar(admin,"SELECT (to_regprocedure('scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)') IS NOT NULL)::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND table_name='Attachment' AND column_name IN ('odometerRecordId','evidenceState','evidenceReviewerId','evidenceReviewedAt','evidenceReviewedKm','evidenceClearedAt')"),'6');
 const tables=scalar(admin,"SELECT tablename FROM pg_tables WHERE schemaname='scc' ORDER BY tablename").split('\n');
 assert.equal(tables.length,126);assert(tables.every(t=>/^[A-Za-z][A-Za-z0-9_]*$/.test(t)));
 function snapshot(){
  const parts=tables.map(t=>{const j=t==='SavedProductEvent'?"(to_jsonb(x)-'privatePurchasePriceThb')":t==='CommerceComparisonGroup'?"(to_jsonb(x)-'centralCategoryId')":"to_jsonb(x)";return "SELECT '"+t+"' AS table_name,md5(coalesce(string_agg("+j+"::text,',' ORDER BY "+j+"::text),'')) AS digest FROM scc.\""+t+"\" x";});
  return scalar(admin,'SELECT table_name||\'|\'||digest FROM ('+parts.join(' UNION ALL ')+') q ORDER BY table_name');
 }
 function storageSnapshot(){return scalar(admin,"SELECT md5(coalesce(string_agg(to_jsonb(x)::text,',' ORDER BY x.id),'')) FROM storage.objects x")+'|'+scalar(admin,"SELECT md5(coalesce(string_agg(to_jsonb(x)::text,',' ORDER BY x.id),'')) FROM storage.buckets x")+'|'+scalar(admin,"SELECT md5(coalesce(string_agg(to_jsonb(x)::text,',' ORDER BY x.policyname),'')) FROM pg_policies x WHERE schemaname='storage' AND tablename='objects'");}
 const storagePredicateBefore=hosted?scalar(admin,"SELECT md5(pg_get_functiondef('scc_evidence_access.allowed(text,text)'::regprocedure))"):null;
 if(hosted)assert.equal(storagePredicateBefore,'9dd48a322da70541bb0efe24cab1bfa9','existing storage predicate changed');
 const before=snapshot(),identityCount=hosted?scalar(admin,'SELECT count(*) FROM auth.identities'):null,storageBefore=hosted?storageSnapshot():null;
 console.log('M30 exact baseline, restricted owner, closed migration login and record snapshots verified');
 if(hosted)await checkSource();
 if(!hosted)await testMigrationLogin();
 stage='bounded migration login';
 const verifier=scram(pw);console.log('::add-mask::'+verifier);
 const deadline=scalar(admin,"SELECT to_char((clock_timestamp()+interval '15 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS')||'+00'");assert(/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\+00$/.test(deadline));
 changed=true;query(admin,"ALTER ROLE scc_migration_login LOGIN PASSWORD '"+verifier+"' VALID UNTIL '"+deadline+"';");
 assert.equal(scalar(admin,"SELECT (rolcanlogin AND rolvaliduntil>now() AND rolvaliduntil<=now()+interval '15 minutes')::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');
 const m=new URL(admin);m.username='scc_migration_login'+(hosted?'.'+ref:'');m.password=pw;m.search='';
 stage='restricted login';
 await verifyMigrationLogin(()=>query(m,'SELECT current_user',true),()=>assert.equal(scalar(admin,"SELECT (rolcanlogin AND rolvaliduntil>now()+interval '10 minutes' AND rolvaliduntil<=now()+interval '15 minutes')::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1'),ms=>new Promise(resolve=>setTimeout(resolve,ms)),hosted);
 if(hosted)await checkSource();
 stage='native Prisma failed M30 history reconciliation';prisma(m,['migrate','resolve','--rolled-back',failedName]);
 assert.equal(scalar(m,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='"+failedName+"' AND checksum='"+failedChecksum+"' AND finished_at IS NULL AND rolled_back_at IS NOT NULL AND applied_steps_count=0"),'1','failed attempt not retained as rolled back');
 assert.deepEqual(history(m),expected.slice(0,29),'prior ledger changed by resolution');
 inventory(126,57);
 stage='native Prisma M30 migration';prisma(m,['migrate','deploy']);prisma(m,['migrate','status']);
 stage='post-migration verification';assert.deepEqual(history(m),expected,'exact 30-migration ledger');
 assert.equal(scalar(m,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='"+failedName+"' AND checksum='"+failedChecksum+"' AND rolled_back_at IS NOT NULL AND finished_at IS NULL"),'1','failed attempt evidence lost');
 inventory(130,57);assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc'"),'65');
 for(const table of ['CommerceListingSubmission','CommerceOwnerPushSubscription','CommerceOwnerPushNotice','CommerceCentralCategory'])assert.equal(scalar(admin,'SELECT count(*) FROM scc."'+table+'"'),'0');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."SavedProductEvent" WHERE "privatePurchasePriceThb" IS NOT NULL'),'0');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."CommerceComparisonGroup" WHERE "centralCategoryId" IS NOT NULL'),'0');
 assert.equal(snapshot(),before,'existing protected records changed; reconcile before merge');
 assert.equal(scalar(admin,"SELECT (position('7 days' in pg_get_functiondef('scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)'::regprocedure))=0 AND position('24 hours' in pg_get_functiondef('scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)'::regprocedure))>0)::int"),'1');
 if(hosted)assert.equal(scalar(admin,'SELECT count(*) FROM auth.identities'),identityCount,'identity count changed; reconcile');
 if(hosted)assert.equal(storageSnapshot(),storageBefore,'private storage metadata/policies changed; reconcile');
 const publicFns=['a17_mixed_vehicle_use(uuid,uuid,jsonb)','a17_fleet(uuid,uuid,jsonb)','a11_saved_products(uuid,uuid,jsonb)','a11_central_admin(uuid,uuid,jsonb)','a16_provider_link(uuid,uuid,jsonb)','a16_partner_workspace(uuid,uuid,jsonb)','a16_intake(uuid,uuid,jsonb)','a16_partner_write(uuid,uuid,jsonb)','platform_member_overview(uuid,uuid)','a15_transfer(uuid,uuid,jsonb)','a15_personal_history(uuid,uuid,uuid,boolean)','a14_pending_capture(uuid,uuid,uuid,jsonb)','a14_odometer_evidence(uuid,uuid,uuid,jsonb)','a13_family(uuid,uuid,jsonb)','personal_usage(uuid,uuid,uuid,jsonb)','personal_expenses(uuid,uuid,uuid,jsonb)','personal_services(uuid,uuid,uuid,jsonb)','personal_maintenance(uuid,uuid,uuid,jsonb)'];
 for(const f of publicFns){
  assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc."+f+"','EXECUTE')::int"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(oid,'scc."+f+"','EXECUTE')"),'0');
 }
 for(const f of ['a11_pa02_public_missing(text,text)','a11_pa02_owner_push(uuid,uuid,jsonb)','a17_use_current(uuid,uuid,uuid,uuid)','a17_mixed_record_scope(uuid,uuid,uuid)','a17_assignment_owned_context()','a17_record_scope(uuid,uuid)','a17_vehicle_owner_admission(uuid,uuid)','a17_capture_targets(uuid,uuid,uuid,uuid)','commerce_saved_products_m18(uuid,uuid,jsonb)','commerce_central_admin_m18(uuid,uuid,jsonb)','commerce_saved_category_sync()','commerce_offer_evidence(uuid,uuid)','commerce_comparison_digest(uuid)','commerce_comparison_members(uuid,uuid)','commerce_compare_options(uuid,uuid,uuid,uuid)','a16_services_core(uuid,uuid,uuid,jsonb,uuid)','a16_maintenance_core(uuid,uuid,uuid,jsonb,uuid)','a16_revoke_ended_period()','a16_revoke_archived_vehicle()','a15_transfer_snapshot(uuid,uuid,jsonb)','a14_capture_targets(uuid,uuid,uuid)','a13_shared_scope(uuid,uuid)','a13_archive_revoke()'])assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND has_function_privilege(oid,'scc."+f+"','EXECUTE')"),'0');
 assert.equal(scalar(m,"SELECT scc.a14_odometer_evidence('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.equal(scalar(m,"SELECT scc.a14_pending_capture('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.equal(scalar(m,"SELECT scc.a15_personal_history('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000',NULL,true)->>'status'"),'denied');
 assert.equal(scalar(m,"SELECT scc.a15_transfer('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.equal(scalar(m,"SELECT scc.platform_member_overview('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000')->>'status'"),'denied');
 assert.equal(scalar(admin,"SELECT (NOT has_table_privilege('scc_migration_login','auth.sessions','SELECT'))::int"),'1');
 if(hosted)assert.equal(scalar(admin,"SELECT (NOT has_table_privilege('scc_migration_login','auth.identities','SELECT'))::int"),'1');
 if(hosted){
  assert.equal(scalar(admin,"SELECT (NOT scc.a11_release_current('A11_PRIVATE_MATCHING') AND NOT scc.a11_release_current('A11_AFFILIATE_HANDOFF'))::int"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM scc.a11_eligible_links()"),'0');
 }
 for(const f of ['a11_saved_products','a11_central_admin','a17_fleet']) assert.equal(scalar(m,"SELECT scc."+f+"('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{}')->>'status'"),'denied');
 if(hosted){
  assert.equal(scalar(admin,"SELECT md5(pg_get_functiondef('scc_evidence_access.allowed(text,text)'::regprocedure))"),storagePredicateBefore);
  assert.equal(storageSnapshot(),storageBefore,'private storage metadata/policies changed; reconcile');
 }
 console.log('M30 native Prisma applied exactly once; prior ledger, all 126 normalized prior table snapshots, private evidence, RLS, ACL and denial boundary verified');
}finally{
 try{if(changed){stage='migration credential cleanup';query(admin,"ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;");for(let i=0;i<36&&scalar(admin,"SELECT count(*) FROM pg_stat_activity WHERE usename='scc_migration_login'")!=='0';i++)await new Promise(resolve=>setTimeout(resolve,5000));closed();assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');console.log('M30 migration login closed, no sessions, runtime login preserved');}}
 finally{rmSync(temp,{recursive:true,force:true});}
}
console.log('PASS exact M30 '+mode+' delivery qualification');
