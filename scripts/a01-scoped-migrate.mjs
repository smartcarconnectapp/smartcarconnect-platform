import {spawnSync} from 'node:child_process';
import {randomBytes,createHash,createHmac,pbkdf2Sync,X509Certificate} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted',ref='dlgqnjsyseshrsetdvte';
const candidate='544c7d3306c9006f297961e7aed3963f647b9957',priorMain='8e62b388e38faf2c2fe03cf57c95047476c47007';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics','20261210_m06_identity_access'];
const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join('prisma','migrations',n,'migration.sql'))).digest('hex'));
const temp=mkdtempSync(join(tmpdir(),'scc-a01-'));

const clean={...process.env};for(const k of ['SCC_DEV_ADMIN_URL','SCC_DEV_MIGRATION_URL','SCC_DEV_CA_PEM','GH_TOKEN','MIGRATION_DATABASE_URL','DATABASE_URL'])delete clean[k];
let ca;
function classifyFailure(cmd,stderr){
 const s=String(stderr??'');
 if(/password authentication failed|invalid password|SCRAM.*(?:failed|error)/i.test(s))return 'AUTHENTICATION_REJECTED';
 if(/tenant or user not found|user not found|role .* does not exist/i.test(s))return 'POOLER_IDENTITY_NOT_FOUND';
 if(/not permitted to log in|not allowed to log in|password.*expired/i.test(s))return 'LOGIN_NOT_PERMITTED';
 if(/certificate|SSL error|TLS error|server does not support SSL/i.test(s))return 'TLS_VERIFICATION_FAILED';
 if(/timeout expired|timed out|timeout|connection refused|network is unreachable|no route to host/i.test(s))return 'CONNECTION_UNAVAILABLE';
 if(/could not translate host|name or service not known/i.test(s))return 'DNS_UNAVAILABLE';
 if(/permission denied|insufficient privilege/i.test(s))return 'DATABASE_PERMISSION_DENIED';
 if(/P1000/.test(s))return 'AUTHENTICATION_REJECTED';
 if(/P1001|P1002/.test(s))return 'CONNECTION_UNAVAILABLE';
 if(/P1011/.test(s))return 'TLS_VERIFICATION_FAILED';
 return cmd==='psql'?'UNCLASSIFIED_PSQL_FAILURE':'UNCLASSIFIED_TOOL_FAILURE';
}
// Synthetic diagnostic cases contain no credentials. Never emit raw hosted stderr.
for(const [sample,category] of [['FATAL: password authentication failed','AUTHENTICATION_REJECTED'],['FATAL: Tenant or user not found','POOLER_IDENTITY_NOT_FOUND'],['certificate verify failed','TLS_VERIFICATION_FAILED'],['connection timed out','CONNECTION_UNAVAILABLE'],['permission denied','DATABASE_PERMISSION_DENIED'],['unexpected text','UNCLASSIFIED_PSQL_FAILURE']])assert.equal(classifyFailure('psql',sample),category);
function run(cmd,args,env=clean,input='',allow=false){
 const p=spawnSync(cmd,args,{env,input,encoding:'utf8',maxBuffer:4*1024*1024});
 if(p.error)throw Error(cmd+' could not execute');
 if(p.status!==0&&!allow){console.error(cmd+' exited '+p.status);if(!hosted)console.error(p.stderr);else console.error('SCC_SAFE_DIAGNOSTIC='+classifyFailure(cmd,p.stderr));throw Error(cmd+' failed');}return p;
}
function pgEnv(u){return {...clean,PGHOST:u.hostname,PGPORT:u.port||'5432',PGDATABASE:u.pathname.slice(1),PGUSER:decodeURIComponent(u.username),PGPASSWORD:decodeURIComponent(u.password),PGCONNECT_TIMEOUT:'10',PGSSLMODE:hosted?'verify-full':'disable',...(hosted?{PGSSLROOTCERT:ca}:{})};}
function query(u,sql,allow=false){return run('psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-v','VERBOSITY=terse'],pgEnv(u),sql,allow);}
function scalar(u,sql){return query(u,sql).stdout.trim();}
function history(u){return scalar(u,"SELECT migration_name||'|'||checksum FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL ORDER BY migration_name;").split('\n');}
async function checkSource(){
 const headers={Authorization:'Bearer '+process.env.GH_TOKEN,Accept:'application/vnd.github+json'};
 const root='https://api.github.com/repos/smartcarconnectapp/smartcarconnect-platform';
 const [main,pr]=await Promise.all([fetch(root+'/branches/main',{headers}),fetch(root+'/pulls/3',{headers})]);
 assert(main.ok&&pr.ok,'source readback unavailable');
 assert.equal((await main.json()).commit.sha,priorMain,'main moved; reconcile before effect');
 const p=await pr.json();assert.equal(p.state,'open');assert.equal(p.base.sha,priorMain);assert.equal(p.head.sha,candidate);assert.equal(p.head.repo.id,1490773785);
 const runs=await fetch(root+'/actions/runs?head_sha='+candidate+'&event=pull_request&per_page=100',{headers});assert(runs.ok);
 const ids=[48511245955,48511245946];const all=(await runs.json()).workflow_runs;
 assert(ids.every(id=>all.some(r=>r.id===id&&r.head_sha===candidate&&r.status==='completed'&&r.conclusion==='success')),'qualified candidate checks missing');
}
function prisma(u,args){const v=new URL(u);v.searchParams.set('schema','scc_migration');v.searchParams.set('sslmode',hosted?'require':'disable');if(hosted){v.searchParams.set('sslaccept','strict');v.searchParams.set('sslcert',ca);}const url=v.toString();console.log('::add-mask::'+url);const p=run('npx',['--no-install','prisma',...args],{...clean,MIGRATION_DATABASE_URL:url});if(!hosted)console.log(p.stdout);else console.log('Prisma '+args.join(' ')+' successful');}
function verify(u,complete){
 assert.equal(scalar(u,"SELECT count(*) FROM pg_tables WHERE schemaname='scc'"),'118');
 assert.equal(scalar(u,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity"),'118');
 assert.equal(scalar(u,"SELECT count(*) FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_app_login') AND n.nspname IN ('scc','scc_migration','auth') AND c.relkind='r' AND (n.nspname<>'auth' OR r.rolname='scc_app_login') AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')"),'0');
 assert.equal(scalar(u,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login') AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls OR rolreplication)"),'2');
 assert.equal(scalar(u,"SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL"),'0');
 assert.equal(scalar(u,"SELECT (NOT has_database_privilege(current_user,current_database(),'CREATE'))::int"),'1');
 assert.equal(scalar(u,"SELECT (NOT has_schema_privilege(current_user,'auth','USAGE'))::int"),'1');
 assert.equal(scalar(u,"SELECT (has_function_privilege(current_user,'scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
 assert.equal(scalar(u,"SELECT scc_auth_private.is_live_session('00000000-0000-4000-8000-000000000000','00000000-0000-4000-8000-000000000000')::int"),'0');
 assert.equal(scalar(u,"SELECT rolcanlogin::int FROM pg_roles WHERE rolname='scc_app_login'"),'1');
 if(complete){
  assert.equal(scalar(u,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request') AND p.prosecdef AND pg_get_userbyid(p.proowner)='scc_migration_login'"),'2');
  assert.equal(scalar(u,"SELECT (has_function_privilege('scc_app_login','scc.identity_admit(uuid,uuid)','EXECUTE') AND has_function_privilege('scc_app_login','scc.identity_account_request(uuid,uuid,text)','EXECUTE') AND NOT has_function_privilege('scc_app_login','scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))::int"),'1');
  assert.equal(scalar(u,"SELECT count(*) FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role') AND (has_function_privilege(r.oid,'scc.identity_admit(uuid,uuid)','EXECUTE') OR has_function_privilege(r.oid,'scc.identity_account_request(uuid,uuid,text)','EXECUTE') OR has_function_privilege(r.oid,'scc_auth_private.is_live_session(uuid,uuid)','EXECUTE'))"),'0');
  assert.equal(scalar(u,"SELECT scc.identity_admit('00000000-0000-4000-8000-000000000000','00000000-0000-4000-8000-000000000000')->>'status'"),'denied');
 }
}
try{
 assert.equal(run('git',['rev-parse','HEAD']).stdout.trim(),candidate,'exact candidate mismatch');
 assert.deepEqual(readdirSync('prisma/migrations').filter(n=>n!=='migration_lock.toml').sort(),names);
 let m;
 if(hosted){
  await checkSource();assert(!process.env.SCC_DEV_ADMIN_URL,'admin credential must not be provided');
  assert(process.env.SCC_DEV_MIGRATION_URL&&process.env.SCC_DEV_CA_PEM,'scoped delivery secrets required');
  try{m=new URL(process.env.SCC_DEV_MIGRATION_URL);}catch{throw Error('SCC_SAFE_DIAGNOSTIC=INVALID_MIGRATION_URL');}
  assert(['postgres:','postgresql:'].includes(m.protocol)&&m.hostname==='aws-0-ap-southeast-2.pooler.supabase.com'&&m.port==='5432'&&m.pathname==='/postgres'&&decodeURIComponent(m.username)==='scc_migration_login.'+ref&&m.password&&!m.search&&!m.hash,'wrong DEV migration endpoint');
  console.log('::add-mask::'+decodeURIComponent(m.password));
  ca=join(temp,'ca.pem');new X509Certificate(process.env.SCC_DEV_CA_PEM);writeFileSync(ca,process.env.SCC_DEV_CA_PEM,{mode:0o600});
 }else{m=new URL('postgresql://scc_migration_login:isolated-a01-migration-only@127.0.0.1:5432/scc');}
 assert.equal(scalar(m,'SELECT current_user'),'scc_migration_login');
 assert.equal(scalar(m,'SELECT session_user'),'scc_migration_login');
 assert.equal(scalar(m,"SELECT (rolcanlogin AND rolvaliduntil>now() AND rolvaliduntil<=now()+interval '20 minutes')::int FROM pg_roles WHERE rolname=current_user"),'1','missing bounded login window');
 const h=history(m);
 if(h.length===6){
  assert.deepEqual(h,expected);verify(m,true);prisma(m,['migrate','status']);
  console.log('Already applied exact six migrations; no replay'); 
 }else{
  assert.deepEqual(h,expected.slice(0,5),'existing history not exact five');
  verify(m,false);
  assert.equal(scalar(m,"SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proname IN ('identity_admit','identity_account_request')"),'0');
  if(hosted)await checkSource();
  prisma(m,['migrate','deploy']);prisma(m,['migrate','status']);
  assert.deepEqual(history(m),expected);verify(m,true);
  console.log('PASS native Prisma m06, six exact checksums, 118 RLS tables, narrow function grants, missing-session denial');
 }
 console.log('Scoped migration runner complete; controller must verify and close login window independently');
}finally{rmSync(temp,{recursive:true,force:true});}
