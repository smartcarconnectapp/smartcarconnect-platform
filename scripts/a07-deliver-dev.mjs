import {checkSource} from './a07-github-read.mjs';
import {spawnSync} from 'node:child_process';
import {randomBytes,createHash,createHmac,pbkdf2Sync,X509Certificate} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted',ref='dlgqnjsyseshrsetdvte';
const candidate='5ea2697d44cdd138af7eb5d6923004792b1bb18b',priorMain='2044cc67119dccd5a4825fb1c2b3aae8680b1f6f';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics','20261210_m06_identity_access','20261210_m07_personal_garage','20261211_m08_personal_usage','20261211_m09_personal_expenses','20261211_m10_personal_services','20261211_m11_personal_maintenance','20261211_m12_personal_service_plan','20261211_m13_personal_notifications'];
const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join('prisma','migrations',n,'migration.sql'))).digest('hex'));
const temp=mkdtempSync(join(tmpdir(),'scc-a06-'));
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
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_app_login','scc_notification_worker') AND n.nspname IN ('scc','scc_migration','auth') AND c.relkind='r' AND (n.nspname<>'auth' OR r.rolname IN ('scc_app_login','scc_notification_worker')) AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')"),'0');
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
 assert.deepEqual(history(admin),expected.slice(0,12),'existing history not exact twelve');
 inventory();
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
 const protectedTables=['AppUser','UserPreference','Garage','GarageMembership','Vehicle','VehicleOwnershipPeriod','VehiclePrivateIdentifier','OdometerRecord','UsageEstimate','Expense','FuelRecord','ChargingRecord','ServiceExpenseLink','VehicleComplianceExpense','ExpenseCostBreakdown','ServiceRecord','ServiceLine','Warranty','ServiceTaskCompletion','MaintenanceTask','MaintenanceRule','MaintenanceRuleApplicability','EvidenceSource','VehicleMaintenanceSchedule','VehicleDocumentExpiry','VehicleTaxRecord','VehicleInsurancePolicy','VehicleInspectionRecord','NotificationPreference','Reminder','NotificationDelivery'];
 function snapshot(){return protectedTables.map(t=>scalar(admin,`SELECT md5(coalesce(string_agg(to_jsonb(x)::text,'' ORDER BY id),'')) FROM scc."${t}" x`));}
 function categorySnapshot(){return scalar(admin,`SELECT md5(coalesce(string_agg(to_jsonb(c)::text,'' ORDER BY id),'')) FROM scc."ExpenseCategory" c`);}
 function maintenanceBaseline(){
  const facts={VehicleDocumentExpiry:1,VehicleComplianceExpense:hosted?0:1,VehicleMaintenanceSchedule:hosted?12:6,MaintenanceRule:0,MaintenanceRuleApplicability:0,EvidenceSource:0,VehicleTaxRecord:1,VehicleInsurancePolicy:0,VehicleInspectionRecord:0,MaintenanceTask:6};
  for(const [t,n] of Object.entries(facts))assert.equal(scalar(admin,'SELECT count(*) FROM scc."'+t+'"'),String(n),'existing maintenance data requires reconciliation: '+t);
 }
 maintenanceBaseline();
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"ServiceRecord\""),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"Expense\""),hosted?'2':'4');
 assert.equal(scalar(admin,"SELECT sum(amount) FROM scc.\"Expense\""),hosted?'1500.00':'1850.50');
 if(hosted)assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"ServiceTaskCompletion\""),'0');
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."VehicleMaintenanceSchedule" WHERE "personalPlanRevision">0'),'2','preserve accepted personal plans');
 for(const t of ['NotificationPreference','Reminder','NotificationDelivery'])assert.equal(scalar(admin,'SELECT count(*) FROM scc."'+t+'"'),'0','unexpected notification baseline');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname='scc_notification_worker'"),'0','worker role already exists; reconcile instead of replay');
 assert.equal(scalar(admin,"SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND table_name='NotificationPreference' AND column_name='pushEndpoint'"),'0','M13 already applied; reconcile');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_services' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 const preserved=snapshot(),priorCategories=categorySnapshot();
 const identities=hosted?scalar(admin,'SELECT count(*) FROM auth.identities'):null;
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."ExpenseCategory"'),'16','existing category inventory requires reconciliation');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_usage' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND pg_get_userbyid(c.relowner)='scc_migration_login' AND c.relname IN ('ServiceRecord','ServiceLine','ServiceExpenseLink','Warranty','MaintenanceTask','ServiceTaskCompletion')"),'6');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname='personal_expenses' AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'1');
 console.log('Exact twelve-migration baseline and protected expense/usage/service/personal plan snapshot verified');
 if(hosted)await checkSource();
 stage='pre-provision scoped worker NOLOGIN';
 query(admin,readFileSync('scripts/a07-worker-role.sql','utf8'));
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname='scc_notification_worker' AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls OR rolreplication)"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.member WHERE r.rolname='scc_notification_worker'"),'0');
 inventory();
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
 stage='post-migration verification';assert.deepEqual(history(m),expected,'thirteen exact Prisma history rows required');inventory();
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
 maintenanceBaseline();
 assert.equal(scalar(admin,'SELECT count(*) FROM scc."VehicleMaintenanceSchedule" WHERE "personalPlanRevision">0'),'2');
 for(const t of ['NotificationPreference','Reminder','NotificationDelivery'])assert.equal(scalar(admin,'SELECT count(*) FROM scc."'+t+'"'),'0');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname='scc_notification_worker' AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls OR rolreplication)"),'1');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('personal_notifications','a07_push_next','a07_push_authorize','a07_push_finish') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'4');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND has_function_privilege('scc_notification_worker',p.oid,'EXECUTE')"),'3','worker execution surface must be exact');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND (has_function_privilege(r.oid,'scc.a07_push_next()','EXECUTE') OR has_function_privilege(r.oid,'scc.a07_push_authorize(uuid)','EXECUTE') OR has_function_privilege(r.oid,'scc.a07_push_finish(uuid,int)','EXECUTE'))"),'0');
 assert.equal(scalar(admin,"SELECT scc.personal_notifications('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000000','{\"action\":\"list\"}')->>'status'"),'denied');
 console.log('PASS 118 private RLS tables, thirteen exact checksums, protected plans/service/compliance/expense unchanged, no consent defaults, exact three-function NOLOGIN worker and missing-session denial');
 if(!hosted){
  const subject='00000000-0000-4000-8000-000000000071',session='10000000-0000-4000-8000-000000000071',vehicle='20000000-0000-4000-8000-000000000071';
  function call(name,payload){return JSON.parse(scalar(admin,"SET ROLE scc_app_login; SELECT scc."+name+"('"+subject+"','"+session+"','"+vehicle+"','"+JSON.stringify(payload)+"'::jsonb);"));}
  const initial=call('personal_notifications',{action:'list'});assert.equal(initial.status,'ready');assert.equal(initial.preferences.length,14);assert(initial.preferences.every(p=>!p.enabled));assert.equal(initial.reminders.length,0);assert.equal(initial.pushDevice.enabled,false);
  const today=new Date(initial.asOf+'T00:00:00Z');today.setUTCDate(today.getUTCDate()+3);
  const plan=call('personal_maintenance',{action:'setPlan',requestId:'30000000-0000-4000-8000-000000000128',taskCode:'AIR_FILTER',expectedRevision:'0',nextDate:today.toISOString().slice(0,10)});assert.equal(plan.status,'ready');
  const pref=call('personal_notifications',{action:'setPreference',category:'MAINTENANCE',channel:'WEB_PUSH',enabled:true,daysBefore:[7,1,0],quietStart:null,quietEnd:null,expectedRevision:0});assert.equal(pref.status,'ready');assert(pref.pushReminders.some(r=>r.dueDate===today.toISOString().slice(0,10)));
  const device=call('personal_notifications',{action:'setPush',endpoint:'https://fcm.googleapis.com/fcm/send/isolated-fixture',expectedRevision:0});assert.equal(device.status,'ready');assert(device.pushDevice.enabled);assert(!JSON.stringify(device).includes('fcm.googleapis.com'));
  const claim=JSON.parse(scalar(admin,"SET ROLE scc_notification_worker; SELECT scc.a07_push_next();"));assert.equal(claim.status,'claimed');
  const result=scalar(admin,"BEGIN; SET LOCAL ROLE scc_notification_worker; SELECT scc.a07_push_authorize('"+claim.deliveryId+"')->>'status'; SELECT scc.a07_push_finish('"+claim.deliveryId+"',201)->>'outcome'; COMMIT;");
  assert.deepEqual(result.split('\n'),['ready','PROVIDER_ACCEPTED']);
  assert.equal(scalar(admin,"SELECT count(*) FROM scc.\"NotificationDelivery\" WHERE channel='WEB_PUSH' AND status='SENT' AND outcome='PROVIDER_ACCEPTED'"),'1');
  assert.equal(scalar(admin,'SELECT sum(amount) FROM scc."Expense"'),'1850.50');
  console.log('PASS restricted-owner isolated notification opt-in, fresh source, scoped claim and simulated provider response, canonical expense unchanged; no provider call');
 }

}finally{
 try{
  if(changed){stage='migration credential cleanup';query(admin,"ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL VALID UNTIL '1970-01-01 00:00:00+00';");assert.equal(scalar(admin,"SELECT (rolvaliduntil <= now())::int FROM pg_roles WHERE rolname='scc_migration_login'"),'1');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_migration_login'"),'0');assert.equal(scalar(admin,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');console.log('Migration credential invalidated; active application login preserved');}
 }finally{rmSync(temp,{recursive:true,force:true});}
}
