import { spawnSync } from 'node:child_process';
import { randomBytes, createHash, createHmac, pbkdf2Sync, X509Certificate } from 'node:crypto';
import { readFileSync, writeFileSync, mkdtempSync, rmSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import assert from 'node:assert/strict';
const mode=process.argv[2];
assert(['isolated','hosted'].includes(mode),'explicit mode required');
const hosted=mode==='hosted';
const ref='dlgqnjsyseshrsetdvte', main='4d2cfb9ccc7aa17166c073323d37184bb959dc28';
const names=['20261210_initial','20261210_m02_insurance_commerce','20261210_m03_fleet_access','20261210_m04_private_baseline','20261210_m05_lifecycle_analytics'];
const source=process.cwd();
const temp=mkdtempSync(join(tmpdir(),'scc-db-'));
const migrationRole='scc_migration_login', appRole='scc_app_login';
const pw=randomBytes(32).toString('hex'), appPw=randomBytes(32).toString('hex');
console.log('::add-mask::'+pw); console.log('::add-mask::'+appPw);
const ident=s=>'"'+s.replaceAll('"','""')+'"';
function scram(p){ const salt=randomBytes(16), salted=pbkdf2Sync(p,salt,4096,32,'sha256'); const client=createHmac('sha256',salted).update('Client Key').digest(); const stored=createHash('sha256').update(client).digest('base64'); const server=createHmac('sha256',salted).update('Server Key').digest('base64');return 'SCRAM-SHA-256$4096:'+salt.toString('base64')+'$'+stored+':'+server;}
let admin,ca,changed=false;
const cleanEnv={...process.env}; delete cleanEnv.SCC_DEV_ADMIN_URL; delete cleanEnv.SCC_DEV_CA_PEM; delete cleanEnv.GH_TOKEN;
function safeRun(cmd,args,env,input='',allowFailure=false){
 const p=spawnSync(cmd,args,{env,input,encoding:'utf8',maxBuffer:4*1024*1024});
 if(p.error)throw Error(cmd+' could not execute');
 if(p.status!==0&&!allowFailure){ console.error(cmd+' exited '+p.status); if(!hosted)console.error(p.stderr); throw Error(cmd+' failed'); }
 return p;
}
function pgEnv(u){return {...cleanEnv,PGHOST:u.hostname,PGPORT:u.port||'5432',PGDATABASE:u.pathname.slice(1),PGUSER:decodeURIComponent(u.username),PGPASSWORD:decodeURIComponent(u.password),PGSSLMODE:hosted?'verify-full':'disable',...(hosted?{PGSSLROOTCERT:ca}:{})};}
function query(u,sql,allowFailure=false){return safeRun('psql',['-X','-qAt','-v','ON_ERROR_STOP=1','-v','VERBOSITY=terse'],pgEnv(u),sql,allowFailure);}
function scalar(u,sql){return query(u,sql).stdout.trim();}
function roleUrl(role,password){const u=new URL(admin);u.username=role+(hosted?'.'+ref:'');u.password=password;u.search='';return u;}
function prismaUrl(u){const v=new URL(u);v.searchParams.set('schema','scc_migration');v.searchParams.set('sslmode',hosted?'require':'disable');if(hosted){v.searchParams.set('sslaccept','strict');v.searchParams.set('sslcert',ca);}return v.toString();}
function prisma(u,args){const url=prismaUrl(u);console.log('::add-mask::'+url);const p=safeRun('npx',['--no-install','prisma',...args],{...cleanEnv,MIGRATION_DATABASE_URL:url});if(!hosted)console.log(p.stdout);else console.log('Prisma '+args.join(' ')+' successful');}
async function checkMain(){
 const r=await fetch('https://api.github.com/repos/smartcarconnectapp/smartcarconnect-platform/branches/main',{headers:{Authorization:'Bearer '+process.env.GH_TOKEN,Accept:'application/vnd.github+json'}});
 assert(r.ok,'cannot verify current main');const j=await r.json();assert.equal(j.commit.sha,main,'main moved: stop before effect');
}
try{
 const rev=safeRun('git',['rev-parse','HEAD'],cleanEnv).stdout.trim();assert.equal(rev,main,'exact source mismatch');
 assert.deepEqual(readdirSync(join(source,'prisma','migrations')).filter(n=>n!=='migration_lock.toml').sort(),names,'migration set mismatch');
 if(hosted){
  await checkMain();
  assert(process.env.SCC_DEV_ADMIN_URL&&process.env.SCC_DEV_CA_PEM,'both delivery secrets required');
  admin=new URL(process.env.SCC_DEV_ADMIN_URL);
  assert(['postgres:','postgresql:'].includes(admin.protocol)&&/^aws-\d+-ap-southeast-2\.pooler\.supabase\.com$/.test(admin.hostname)&&admin.port==='5432'&&admin.pathname==='/postgres'&&decodeURIComponent(admin.username)==='postgres.'+ref&&admin.password,'wrong DEV session endpoint');
  console.log('::add-mask::'+decodeURIComponent(admin.password));admin.search='';admin.hash='';
  ca=join(temp,'supabase-ca.pem');new X509Certificate(process.env.SCC_DEV_CA_PEM);writeFileSync(ca,process.env.SCC_DEV_CA_PEM,{mode:0o600});
 }else{admin=new URL('postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc');}
 const db=admin.pathname.slice(1),adminName=hosted?'postgres':'scc';
 assert.equal(scalar(admin,'SELECT current_user'),adminName,'unexpected admin identity');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_namespace WHERE nspname IN ('scc','scc_migration')"),'0','unexpected schema: reconcile, never reset');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login')"),'0','unexpected role: reconcile, never reset');
 assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE tablename='_prisma_migrations'"),'0','existing migration history: reconcile');
 if(hosted)assert.equal(scalar(admin,"SELECT count(*) FROM pg_tables WHERE schemaname='public'"),'0','unexpected public tables');
 console.log('Exact source and empty target verified; '+(hosted?'admin TLS verify-full connection succeeded':'isolated rehearsal'));
 const verifier=scram(pw),appVerifier=scram(appPw);
 console.log('::add-mask::'+verifier);console.log('::add-mask::'+appVerifier);
 const fixtures=hosted?'':"CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS; CREATE ROLE scc_runtime NOLOGIN;";
 query(admin,`BEGIN;
 ${fixtures}
 CREATE SCHEMA IF NOT EXISTS extensions;
 CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;
 CREATE ROLE ${migrationRole} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS PASSWORD '${verifier}';
 CREATE ROLE ${appRole} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS PASSWORD '${appVerifier}';
 GRANT ${migrationRole} TO ${ident(adminName)};
 CREATE SCHEMA scc AUTHORIZATION ${migrationRole};
 CREATE SCHEMA scc_migration AUTHORIZATION ${migrationRole};
 REVOKE ALL ON SCHEMA scc,scc_migration FROM PUBLIC;
 GRANT USAGE ON SCHEMA extensions TO ${migrationRole};
 GRANT CONNECT,CREATE ON DATABASE ${ident(db)} TO ${migrationRole};
 GRANT CONNECT ON DATABASE ${ident(db)} TO ${appRole};
 COMMIT;`);
 changed=true;
 const m=roleUrl(migrationRole,pw),a=roleUrl(appRole,appPw);
 assert.equal(scalar(m,'SELECT current_user'),migrationRole,'migration login failed');
 assert.equal(scalar(a,'SELECT current_user'),appRole,'runtime login failed');
 assert.equal(scalar(a,'SELECT 1'),'1');
 console.log('Separate non-superuser migration and application logins connected'+(hosted?' via verify-full TLS':''));
 if(hosted)await checkMain();
 prisma(m,['migrate','deploy']);prisma(m,['migrate','status']);prisma(m,['migrate','deploy']);
 const history=scalar(m,`SELECT migration_name||'|'||checksum FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL ORDER BY migration_name;`).split('\n');
 const expected=names.map(n=>n+'|'+createHash('sha256').update(readFileSync(join(source,'prisma','migrations',n,'migration.sql'))).digest('hex'));
 assert.deepEqual(history,expected,'Prisma history/checksum mismatch');
 assert.equal(scalar(m,"SELECT count(*) FROM pg_tables WHERE schemaname='scc'"),'118');
 assert.equal(scalar(m,"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity"),'118');
 assert.equal(scalar(m,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login') AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolbypassrls)"),'2');
 assert.equal(scalar(a,"SELECT has_schema_privilege(current_user,'scc','USAGE')::int"),'0');
 const denied=query(a,'SELECT 1 FROM scc."Expense" LIMIT 1;',true);
 assert(denied.status!==0&&/permission denied/i.test(denied.stderr),'application direct data access not denied');
 assert.equal(scalar(m,`SELECT count(*) FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_app_login') AND n.nspname IN ('scc','scc_migration') AND c.relkind='r' AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')`),'0','unexpected data grants');
 query(m,'ALTER TABLE scc_migration._prisma_migrations ENABLE ROW LEVEL SECURITY; REVOKE ALL ON ALL TABLES IN SCHEMA scc_migration FROM PUBLIC;');
 console.log('PASS 118 private tables, 5 exact checksums, no pending migrations, application health and negative access');
}finally{
 try{
  if(changed){query(admin,`BEGIN; REVOKE CREATE ON DATABASE ${ident(admin.pathname.slice(1))} FROM ${migrationRole}; ALTER ROLE ${migrationRole} NOLOGIN PASSWORD NULL; ALTER ROLE ${appRole} NOLOGIN PASSWORD NULL; COMMIT;`);assert.equal(scalar(admin,"SELECT count(*) FROM pg_roles WHERE rolname IN ('scc_migration_login','scc_app_login') AND NOT rolcanlogin"),'2');console.log('Temporary credentials invalidated; both roles NOLOGIN, migration database CREATE revoked.');}
 }finally{rmSync(temp,{recursive:true,force:true});}
}
