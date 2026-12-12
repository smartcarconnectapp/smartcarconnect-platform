import {checkSource} from './a11-m18-github-read.mjs';
import {spawnSync} from 'node:child_process';
import {randomBytes,createHash,createHmac,pbkdf2Sync,X509Certificate} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted',ref='dlgqnjsyseshrsetdvte';
const candidate='a439552276052f3869701f8685f93680f4da272e',priorMain='a33b1cbbae6acc6d2b0fd99a591b2fef4f43fd28';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics','20261210_m06_identity_access','20261210_m07_personal_garage','20261211_m08_personal_usage','20261211_m09_personal_expenses','20261211_m10_personal_services','20261211_m11_personal_maintenance','20261211_m12_personal_service_plan','20261211_m13_a08_parts_catalog','20261211_m14_a09_curated_drafts','20261211_m15_a09_backoffice','20261212_m16_a10_saved_products','20261212_m17_a11_affiliate_admin','20261212_m18_a11_central_matching'];
const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join('prisma','migrations',n,'migration.sql'))).digest('hex'));
const temp=mkdtempSync(join(tmpdir(),'scc-a11-'));
const pw=randomBytes(32).toString('hex');console.log('::add-mask::'+pw);
const clean={...process.env};for(const k of ['SCC_DEV_ADMIN_URL','SCC_DEV_CA_PEM','GH_TOKEN','MIGRATION_DATABASE_URL','DATABASE_URL'])delete clean[k];
let admin,ca,changed=false,stage='preflight';
function failureClass(stderr){const s=String(stderr||'').toLowerCase();return /password authentication failed|password has expired|invalid password/.test(s)?'AUTHENTICATION':/tenant or user not found|role .* does not exist/.test(s)?'POOLER_OR_ROLE':/certificate|ssl error|tls error/.test(s)?'TLS':/timeout|timed out|connection refused|could not translate host|network is unreachable/.test(s)?'NETWORK':/permission denied|insufficient privilege/.test(s)?'PRIVILEGE':'OTHER';}
assert.equal(failureClass('password authentication failed'),'AUTHENTICATION');assert.equal(failureClass('certificate verify failed'),'TLS');
function run(cmd,args,env=clean,input='',allow=false){
 const p=spawnSync(cmd,args,{env,input,encoding:'utf8',maxBuffer:4*1024*1024});
 if(p.error)throw Error(cmd+' could not execute');
 if(p.status!==0&&!allow){console.error(stage+': '+cmd+' exited '+p.status+' class='+failureClass(p.stderr));if(!hosted)console.error(p.stderr);throw Error(cmd+' failed');}return p;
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
function inventory(count){
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='scc'"),String(count));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity"),String(count));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_app_login') AND n.nspname IN ('scc','scc_migration','auth') AND c.relkind='r' AND (n.nspname<>'auth' OR r.rolname='scc_app_login') AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login') AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls OR rolreplication)"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL"),'0');
}
try{
 assert.equal(run('git',['rev-parse','HEAD']).stdout.trim(),candidate,'exact candidate mismatch');
 assert.deepEqual(readdirSync('prisma/migrations').filter(n=>n!=='migration_lock.toml').sort(),names);
 if(hosted){
  await checkSource();
  assert(process.env.SCC_DEV_ADMIN_URL&&process.env.SCC_DEV_CA_PEM,'delivery secrets required');
  admin=new URL(process.env.SCC_DEV_ADMIN_URL);
  assert(['postgres:','postgresql:'].includes(admin.protocol)&&/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(admin.hostname)&&admin.port==='5432'&&admin.pathname==='/postgres'&&decodeURIComponent(admin.username)==='postgres.'+ref&&admin.password,'wrong DEV endpoint');
  console.log('::add-mask::'+decodeURIComponent(admin.password));admin.search='';admin.hash='';
  ca=join(temp,'ca.pem');new X509Certificate(process.env.SCC_DEV_CA_PEM);writeFileSync(ca,process.env.SCC_DEV_CA_PEM,{mode:0o600});
 }else admin=new URL('postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc');
 assert.equal(scalar(admin,'SELECT current_user'),hosted?'postgres':'scc');
 assert.deepEqual(history(admin),expected.slice(0,17),'existing history not exact seventeen');
 inventory(120);
 assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1','preserve active runtime login');
 assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_migration_login'"),'0','migration role already active');
 assert.equal(scalar(admin,"SELECT has_database_privilege('scc_migration_login',current_database(),'CREATE')::int"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_namespace WHERE nspname='scc_auth_private'"),'1','A01 provider boundary missing');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('personal_garage','personal_vehicle_identifiers') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_maintenance' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1','accepted maintenance writer missing');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND pg_get_userbyid(c.relowner)='scc_migration_login' AND c.relname IN ('OdometerRecord','UsageEstimate','ExpenseCategory','Expense','FuelRecord','ChargingRecord','ServiceExpenseLink','VehicleComplianceExpense')"),'8');
 assert.equal(scalar(admin,"SELECT (has_function_privilege('scc_migration_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_stat_activity WHERE usename='scc_migration_login'"),'0');
 // Every existing SCC business table is preserved. Product is empty before M14.
 const protectedTables=scalar(admin,"SELECT tablename FROM pg_tables WHERE schemaname='scc' ORDER BY tablename").split('\n');
 assert.equal(protectedTables.length,120);assert(protectedTables.every(t=>/^[A-Za-z][A-Za-z0-9_]*$/.test(t)));
 // Compare the pre-existing fields only; verify all new fields null separately.
 const added={SavedProduct:['matchMarketplace','matchSellerId','matchItemId','matchVariantId','matchPolicyVersion','matchProofDigest','matchExpiresAt'],AffiliateAccount:['channelRef','authorizationPolicyVersion','authorizationEvidenceId','authorizationExpiresAt'],AffiliateLink:['channelRef','linkPolicyVersion','linkEvidenceId','linkExpiresAt']};
 function snapshot(){return protectedTables.map(t=>{const j=added[t]?'(to_jsonb(x)-ARRAY['+added[t].map(k=>"'"+k+"'").join(',')+']::text[])':'to_jsonb(x)';return scalar(admin,"SELECT md5(coalesce(string_agg("+j+"::text,'' ORDER BY "+j+"::text),'')) FROM scc.\""+t+"\" x");});}
 function categorySnapshot(){return scalar(admin,'SELECT md5(coalesce(string_agg(to_jsonb(c)::text,'+"''"+' ORDER BY id),'+"''"+')) FROM scc."ExpenseCategory" c');}
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."PartCategory"'),'12','existing taxonomy requires reconciliation');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='scc' AND tablename IN ('SavedProduct','SavedProductEvent')"),'2','accepted M16 required');
 assert.equal(scalar(admin,"SELECT (to_regprocedure('scc.a11_affiliate_admin(uuid,uuid,jsonb)') IS NOT NULL AND to_regprocedure('scc.a11_saved_products(uuid,uuid,jsonb)') IS NULL)::int"),'1','exact M17 baseline required; M18 absent');
 for(const t of ['AffiliateLink','AffiliateOrder','AffiliateOrderLine','CommissionEvent','AffiliatePayout','PayoutAllocation','ClickEvent','FeatureRelease']){
  assert.equal(scalar(admin,'SELECT count(*) FROM scc."'+t+'"'),'0','unexpected commercial state: '+t);
 }
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"PlatformRoleAssignment\" WHERE state='ACTIVE'"),'0','unexpected delegated role');
 if(!hosted){
  query(admin,`SET ROLE scc_app_login; DO $t$ DECLARE r jsonb; BEGIN r:=scc.a11_affiliate_admin('00000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','{"action":"draftAccount","requestId":"a1100000-0000-4000-8000-000000000097","externalAccountRef":"isolated-m18-baseline"}'); IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'draft account baseline';END IF; END $t$;`);
 }
 assert.equal(scalar(admin,`SELECT count(*) FROM scc."AffiliateAccount"`),'1','preserve exact one existing draft account');
 assert.equal(scalar(admin,`SELECT count(*) FROM scc."AffiliateAccount" WHERE status='DRAFT' AND "channelAuthorizationStatus"='UNVERIFIED'`),'1','no channel eligibility');
 if(hosted)assert.equal(scalar(admin,`SELECT count(*) FROM scc."SavedProduct"`),'6','saved baseline changed; reconcile before effect');

 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"PlatformOperator\" WHERE status='ACTIVE'"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"PlatformOperator\" WHERE \"authorityKind\"='OWNER' AND status='ACTIVE' AND \"revokedAt\" IS NULL"),'1');
 if(hosted)assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"PlatformOperator\" WHERE id='249eef85-1a65-4da4-84ef-05a487d393d7' AND \"userId\"='60ce4a72-8ce0-4ccf-8e2f-954e501cbe70' AND \"authorityKind\"='OWNER' AND status='ACTIVE' AND \"revokedAt\" IS NULL"),'1','exact existing owner required');
 const preserved=snapshot(),priorCategories=categorySnapshot();
 const identities=hosted?scalar(admin,'SELECT count(*) FROM auth.identities'):null;
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."ExpenseCategory"'),'16','existing category inventory requires reconciliation');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_usage' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND pg_get_userbyid(c.relowner)='scc_migration_login' AND c.relname IN ('ServiceRecord','ServiceLine','ServiceExpenseLink','Warranty','MaintenanceTask','ServiceTaskCompletion')"),'6');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_expenses' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 console.log('Exact seventeen-migration baseline and existing owner verified');
 if(hosted)await checkSource();
 if(!hosted){query(admin,"ALTER ROLE scc_migration_login VALID UNTIL '1970-01-01 00:00:00+00';");assert.equal(scalar(admin,"SELECT (rolvaliduntil <= now())::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');}
 stage='bounded migration login';
 const verifier=scram(pw);console.log('::add-mask::'+verifier);
 // Never rotate, disable, or use the live application credential.
 const deadline=scalar(admin,"SELECT to_char((clock_timestamp()+interval '15 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD HH24:MI:SS')||'+00'");assert(/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\+00$/.test(deadline));
 changed=true;query(admin,"ALTER ROLE scc_migration_login LOGIN PASSWORD '"+verifier+"' VALID UNTIL '"+deadline+"';");
 assert.equal(scalar(admin,"SELECT (rolcanlogin AND rolvaliduntil > now() AND rolvaliduntil <= now()+interval '15 minutes')::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');console.log('Bounded migration login validity verified');stage='migration-role connection';
 const m=new URL(admin);m.username='scc_migration_login'+(hosted?'.'+ref:'');m.password=pw;m.search='';
 if(!hosted)await testMigrationLogin();
 await verifyMigrationLogin(()=>query(m,'SELECT current_user',true),()=>{
  assert.equal(scalar(admin,"SELECT (rolcanlogin AND rolvaliduntil > now()+interval '10 minutes' AND rolvaliduntil <= now()+interval '15 minutes')::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1','bounded migration window insufficient');
 },ms=>new Promise(resolve=>setTimeout(resolve,ms)),hosted);
 console.log('Restricted migration login authenticated');
 if(hosted)await checkSource();
 stage='native Prisma migration';prisma(m,['migrate','deploy']);prisma(m,['migrate','status']);
 stage='post-migration verification';assert.deepEqual(history(m),expected,'eighteen exact Prisma history rows required');inventory(120);
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request','personal_garage','personal_vehicle_identifiers') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'4');
 assert.equal(scalar(admin,"SELECT (has_function_privilege('scc_app_login','scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') AND has_function_privilege('scc_app_login','scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb)','EXECUTE') AND has_function_privilege('scc_app_login','scc.identity_admit(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND (has_function_privilege(r.oid,'scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') OR has_function_privilege(r.oid,'scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb)','EXECUTE'))"),'0');
 assert.deepEqual(snapshot(),preserved,'protected records changed; reconcile');
 if(hosted)assert.equal(scalar(admin,'SELECT count(*) FROM auth.identities'),identities,'identity count changed; reconcile');
 assert.equal(categorySnapshot(),priorCategories,'original expense categories changed');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"ExpenseCategory\" WHERE code IN ('FUEL','CHARGING') AND status='ACTIVE'"),'2');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."ExpenseCategory"'),'16');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_maintenance' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.personal_maintenance(uuid,uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc.personal_maintenance(uuid,uuid,uuid,jsonb)','EXECUTE')"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND table_name='VehicleDocumentExpiry' AND column_name='requestDigest'"),'1');
 assert.equal(scalar(m,"SELECT scc.personal_maintenance('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_product_matches' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']"),'1','restricted owner and fixed search path required');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.personal_product_matches(uuid,uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc.personal_product_matches(uuid,uuid,uuid,jsonb)','EXECUTE')"),'0');
 const expectedCats=['AIR_FILTER','BATTERY','BRAKE_PAD','CABIN_FILTER','COOLANT','DIFFERENTIAL_FLUID','DRAIN_WASHER','ENGINE_OIL','FUEL_FILTER','OIL_FILTER','TRANSMISSION_FLUID','WIPER'];
 assert.deepEqual(scalar(admin,'SELECT code FROM scc."PartCategory" ORDER BY code').split('\n'),expectedCats);
 assert.equal(scalar(m,"SELECT scc.personal_product_matches('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"category\":\"OIL_FILTER\"}')->>'status'"),'denied');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='curated_products' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']"),'1','restricted catalog owner and fixed search path required');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.curated_products(uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc.curated_products(uuid,uuid,jsonb)','EXECUTE')"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND table_name='Product' AND column_name IN ('curationCategoryCode','curationListingUrl','curationListingVariant','curationImageUrl','curationFitmentNote','curationEvidenceId','curationRevision')"),'7');
 assert.equal(scalar(m,"SELECT scc.curated_products('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('a09_backoffice','curated_products') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']"),'2');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.a09_backoffice(uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.a09_operator_role(uuid)','EXECUTE')::int"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND (has_function_privilege(r.oid,'scc.a09_backoffice(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege(r.oid,'scc.a09_operator_role(uuid)','EXECUTE'))"),'0');
 assert.equal(scalar(admin,"SELECT (has_schema_privilege('scc_migration_login','auth','USAGE') OR has_table_privilege('scc_migration_login','auth.sessions','SELECT'))::int"),'0');
 assert.equal(scalar(m,"SELECT scc.a09_backoffice('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"access\"}')->>'status'"),'denied');

 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='scc' AND tableowner='scc_migration_login'"),'120');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('personal_saved_products','a10_catalog_offers') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']"),'2');
 for(const fn of ['personal_saved_products','a10_catalog_offers']){
  assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc."+fn+"(uuid,uuid,jsonb)','EXECUTE')::int"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc."+fn+"(uuid,uuid,jsonb)','EXECUTE')"),'0');
  assert.equal(scalar(m,"SELECT scc."+fn+"('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 }
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.a10_offer_digest(uuid,int,uuid,text,text,text,timestamptz)','EXECUTE')::int"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='a11_affiliate_admin' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']"),'1');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.a11_affiliate_admin(uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc.a11_affiliate_admin(uuid,uuid,jsonb)','EXECUTE')"),'0');
 assert.equal(scalar(m,"SELECT scc.a11_affiliate_admin('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 assert.deepEqual(snapshot(),preserved,'all 120 existing table snapshots must match');
 // Verify new nullable fields are null in all existing rows; no data enrollment/activation.
 for(const [t,fields] of Object.entries(added)){
  assert.equal(scalar(admin,"SELECT count(*) FROM scc.\""+t+"\" WHERE "+fields.map(k=>'"'+k+'" IS NOT NULL').join(' OR ')),'0','unexpected new matching proof');
 }
 assert.equal(scalar(admin,`SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('a11_saved_products','a11_central_admin') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login' AND p.proconfig @> ARRAY['search_path=pg_catalog']`),'2');
 for(const fn of ['a11_saved_products','a11_central_admin']){
  assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc."+fn+"(uuid,uuid,jsonb)','EXECUTE')::int"),'1');
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc."+fn+"(uuid,uuid,jsonb)','EXECUTE')"),'0');
  assert.equal(scalar(m,"SELECT scc."+fn+"('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 }
 for(const fn of ['a11_release_current(text)','a11_policy_account()','a11_bind_saved_identity(uuid,uuid,uuid,integer,text,text,text,text,text,text,timestamptz)','a11_offer_reviewed(uuid)','a11_eligible_links()','a11_effective_saved(uuid)','a11_tasks()']){
  assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND has_function_privilege(r.oid,'scc."+fn+"','EXECUTE')"),'0','private helper grant');
 }
 assert.equal(scalar(m,'SELECT count(*) FROM scc.a11_policy_account()'),'0');
 assert.equal(scalar(m,'SELECT count(*) FROM scc.a11_tasks()'),'0');
 assert.equal(scalar(m,'SELECT count(*) FROM scc.a11_eligible_links()'),'0');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."FeatureRelease"'),'0');
 if(!hosted){
  query(admin,`BEGIN; SET LOCAL ROLE scc_app_login; DO $t$ DECLARE r jsonb;BEGIN
   r:=scc.a11_central_admin('00000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','{"action":"list"}');
   IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'queueEnabled' IS DISTINCT FROM 'false' OR r->>'missingCount' IS DISTINCT FROM '0' OR r->'tasks' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'M18 closed owner list';END IF;
   r:=scc.a11_saved_products('00000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','{"action":"click","id":"a1100000-0000-4000-8000-000000000099","requestId":"a1100000-0000-4000-8000-000000000096"}');
   IF r->>'status' IS DISTINCT FROM 'ready' OR r->'reorder'->>'source' IS DISTINCT FROM 'ORIGINAL' OR r->'reorder'->>'effectiveUrl' IS DISTINCT FROM 'https://shopee.co.th/product/123/987' THEN RAISE EXCEPTION 'M18 closed original fallback';END IF;
  END $t$; ROLLBACK;`);
 }
 assert.deepEqual(snapshot(),preserved,'all 120 pre-existing data snapshots must match');
 console.log('PASS exact eighteen checksums, 120 restricted-owner RLS tables, original data preserved, all matching fields null and private/affiliate gates closed');

}finally{
 try{
  if(changed){stage='migration credential cleanup';query(admin,"ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL VALID UNTIL '1970-01-01 00:00:00+00';");assert.equal(scalar(admin,"SELECT (rolvaliduntil <= now())::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_migration_login'"),'0');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');console.log('Migration credential invalidated; active application login preserved');}
 }finally{rmSync(temp,{recursive:true,force:true});}
}
