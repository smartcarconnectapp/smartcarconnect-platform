import {checkSource} from './a03-github-read.mjs';
import {spawnSync} from 'node:child_process';
import {randomBytes,createHash,createHmac,pbkdf2Sync,X509Certificate} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted',ref='dlgqnjsyseshrsetdvte';
const candidate='084fc1dd32f58833479f439b1e1ab22e460b2c92',priorMain='c67888138e51c3bc85c94e0560029213121ba7d3';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics','20261210_m06_identity_access','20261210_m07_personal_garage','20261211_m08_personal_usage'];
const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join('prisma','migrations',n,'migration.sql'))).digest('hex'));
const temp=mkdtempSync(join(tmpdir(),'scc-a03-'));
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
function inventory(){
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='scc'"),'118');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity"),'118');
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
 assert.deepEqual(history(admin),expected.slice(0,7),'existing history not exact seven');
 inventory();
 assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1','preserve active runtime login');
 assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_migration_login'"),'0','migration role already active');
 assert.equal(scalar(admin,"SELECT has_database_privilege('scc_migration_login',current_database(),'CREATE')::int"),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_namespace WHERE nspname='scc_auth_private'"),'1','A01 provider boundary missing');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('personal_garage','personal_vehicle_identifiers') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_usage'"),'0','prior A03 effect; reconcile');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND pg_get_userbyid(c.relowner)='scc_migration_login' AND c.relname IN ('OdometerRecord','UsageEstimate','ExpenseCategory','Expense','FuelRecord','ChargingRecord','ServiceExpenseLink','VehicleComplianceExpense')"),'8');
 assert.equal(scalar(admin,"SELECT (has_function_privilege('scc_migration_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_stat_activity WHERE usename='scc_migration_login'"),'0');
 const protectedTables=['AppUser','UserPreference','Garage','GarageMembership','Vehicle','VehicleOwnershipPeriod','VehiclePrivateIdentifier'];
 // Compare digests inside the isolated process; never emit row contents or digests.
 function snapshot(){return protectedTables.map(t=>scalar(admin,'SELECT md5(coalesce(string_agg(to_jsonb(x)::text,\'\' ORDER BY id),\'\')) FROM scc."'+t+'" x'));}
 if(!hosted){
  const subject='00000000-0000-4000-8000-000000000071',session='10000000-0000-4000-8000-000000000071',vehicle='20000000-0000-4000-8000-000000000071';
  query(admin,"INSERT INTO auth.users(id) VALUES('"+subject+"'); INSERT INTO auth.sessions(id,user_id) VALUES('"+session+"','"+subject+"');");
  assert.equal(scalar(admin,"SET ROLE scc_app_login; SELECT scc.identity_admit('"+subject+"','"+session+"')->>'status';"),'active');
  assert.equal(scalar(admin,"SET ROLE scc_app_login; SELECT scc.personal_garage('"+subject+"','"+session+"','create','"+vehicle+"',jsonb_build_object('nickname','migration-preservation fixture'))->>'status';"),'ready');
  assert.equal(scalar(admin,"SET ROLE scc_app_login; SELECT scc.personal_vehicle_identifiers('"+subject+"','"+session+"','"+vehicle+"','write',jsonb_build_object('registrationCiphertext','v1.AAAAAAAAAAAAAAAA.AAAAAAAAAAAAAAAAAAAAAA.AAAA','vinCiphertext',NULL,'keyVersion','v1'))->>'status';"),'ready');
  assert.equal(scalar(admin,'SELECT count(*) FROM scc."VehiclePrivateIdentifier"'),'1');
 }
 const preserved=snapshot();
 const identities=hosted?scalar(admin,'SELECT count(*) FROM auth.identities'):null;
 function usageCount(){return scalar(admin,'SELECT (SELECT count(*) FROM scc."OdometerRecord")+(SELECT count(*) FROM scc."UsageEstimate")+(SELECT count(*) FROM scc."Expense")+(SELECT count(*) FROM scc."FuelRecord")+(SELECT count(*) FROM scc."ChargingRecord")');}
 assert.equal(usageCount(),'0','existing energy data requires reconciliation');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."ExpenseCategory"'),'0','existing categories require reconciliation');
 console.log('Exact seven-migration baseline, protected record snapshot and restricted owner verified');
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
 stage='post-migration verification';assert.deepEqual(history(m),expected,'eight exact Prisma history rows required');inventory();
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request','personal_garage','personal_vehicle_identifiers') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'4');
 assert.equal(scalar(admin,"SELECT (has_function_privilege('scc_app_login','scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') AND has_function_privilege('scc_app_login','scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb)','EXECUTE') AND has_function_privilege('scc_app_login','scc.identity_admit(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND (has_function_privilege(r.oid,'scc.personal_garage(uuid,uuid,text,uuid,jsonb)','EXECUTE') OR has_function_privilege(r.oid,'scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb)','EXECUTE'))"),'0');
 assert.deepEqual(snapshot(),preserved,'protected records changed; reconcile');
 if(hosted)assert.equal(scalar(admin,'SELECT count(*) FROM auth.identities'),identities,'identity count changed; reconcile');
 assert.equal(usageCount(),'0','unexpected usage mutation');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"ExpenseCategory\" WHERE code IN ('FUEL','CHARGING') AND status='ACTIVE'"),'2');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."ExpenseCategory"'),'2');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_usage' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 assert.equal(scalar(admin,"SELECT has_function_privilege('scc_app_login','scc.personal_usage(uuid,uuid,uuid,jsonb)','EXECUTE')::int"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,'scc.personal_usage(uuid,uuid,uuid,jsonb)','EXECUTE')"),'0');
 assert.equal(scalar(m,"SELECT scc.personal_usage('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 console.log('PASS 118 private RLS tables, eight exact checksums, protected records unchanged, two categories, narrow usage grants and missing-session denial');
 if(!hosted){query(admin,readFileSync('prisma/tests/personal-usage.sql','utf8'));console.log('PASS isolated A03 usage, canonical expense and scope');}

}finally{
 try{
  if(changed){stage='migration credential cleanup';query(admin,"ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL VALID UNTIL '1970-01-01 00:00:00+00';");assert.equal(scalar(admin,"SELECT (rolvaliduntil <= now())::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_migration_login'"),'0');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');console.log('Migration credential invalidated; active application login preserved');}
 }finally{rmSync(temp,{recursive:true,force:true});}
}
