import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
const {PGlite}=await import(process.env.B09_PGLITE_ENTRY?pathToFileURL(process.env.B09_PGLITE_ENTRY):'@electric-sql/pglite');
const pg=new PGlite();
const id=(s)=>'f345abc0-1111-4abc-9021-'+String(s).padStart(12,'0');
const [owner,viewer,scope,car,period,trial,phone,work,session,otherWork]=Array.from({length:10},(_,i)=>id(i+1));
try {
 await pg.exec(`
 CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scc_app_login; CREATE ROLE scc_migration_login NOLOGIN;
 CREATE SCHEMA scc; CREATE SCHEMA scc_auth_private;
 CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid,status text);
 CREATE TABLE scc."Garage"(id uuid PRIMARY KEY,name text);
 CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,nickname text,"enteredMake" text,"enteredModel" text);
 CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid,"vehicleId" uuid,"garageId" uuid,unique(id,"vehicleId","garageId"));
 CREATE TABLE scc."FleetOrganization"(id uuid,"garageId" uuid,status text);
 CREATE FUNCTION scc_auth_private.is_live_session(p uuid,s uuid) RETURNS boolean LANGUAGE sql AS $$select s='${session}'::uuid$$;
 CREATE FUNCTION scc.b09_vehicle_drive_admission(p uuid,v uuid,g uuid)
 RETURNS TABLE(period_id uuid,scope_kind text,fleet_use_id uuid,access_basis text) LANGUAGE sql AS
 $$select '${period}'::uuid,'PERSONAL',null::uuid,'VEHICLE_OWNER' where p='${owner}'::uuid and v='${car}'::uuid and g='${scope}'::uuid$$;
 GRANT USAGE ON SCHEMA scc,scc_auth_private TO scc_migration_login,scc_app_login;
 GRANT SELECT ON ALL TABLES IN SCHEMA scc TO scc_migration_login;
 INSERT INTO scc."AppUser" VALUES ('${owner}','${owner}','ACTIVE'),('${viewer}','${viewer}','ACTIVE');
 INSERT INTO scc."Garage" VALUES ('${scope}','Synthetic');
 INSERT INTO scc."Vehicle" VALUES ('${car}','Fixture',null,null);
 INSERT INTO scc."VehicleOwnershipPeriod" VALUES ('${period}','${car}','${scope}');
 `);
 await pg.exec(await readFile(new URL('./owner-attended-trial-candidate.sql',import.meta.url),'utf8'));
 await pg.exec(`
 INSERT INTO scc.b09_owner_trial(id,user_id,vehicle_id,period_id,ownership_id,scope_id,opens_at,closes_at)
 VALUES ('${trial}','${owner}','${car}','${period}','${scope}','${scope}',clock_timestamp()-interval '20 m',clock_timestamp()+interval '12 m');
 INSERT INTO scc.b09_owner_phone(id,trial_id,subject_id,browser_session,grant_hash,verifier_hash,grant_end,device_hash,work_id)
 VALUES ('${phone}','${trial}','${owner}','${session}',repeat('a',64),repeat('b',64),clock_timestamp()+interval '1 minute',repeat('c',64),'${work}');`);
 async function latest(actor=owner){
  await pg.exec('SET ROLE scc_app_login');
  try {return (await pg.query("select scc.b09_trial_account('latest',$1,$2,$3,null,null,null,null) x",[actor,session,trial])).rows[0].x;}
  finally {await pg.exec('RESET ROLE');}
 }
 const health=async()=> (await latest()).deliveryHealth.state;
 const start= (seconds)=>pg.query('update scc.b09_owner_phone set started_at=clock_timestamp()-make_interval(secs=>$1),stopped_at=null where id=$2',[seconds,phone]);
 async function sample(event,age,lag,sessionWork=work) {
  await pg.query(`with now_at as(select clock_timestamp() t)
    insert into scc.b09_owner_sample
    select $1,$2,$3,t-make_interval(secs=>$4),t-make_interval(secs=>$4-$5),1,2,30 from now_at`,
   [phone,sessionWork,id(event),age,lag]);
 }
 assert.equal(await health(),'off','linked phone is not running');
 await start(299); assert.equal(await health(),'waiting','before the first 5 minute deadline');
 await start(300); assert.equal(await health(),'stale','5 minute deadline');
 assert.equal((await latest(viewer)).status,'denied','other signed-in user cannot read');
 await start(650);
 await sample(21,30,1,otherWork);
 assert.equal(await health(),'stale','receipt for prior work never counts');
 await sample(22,310,20);
 assert.equal(await health(),'stale','late historical sample cannot extend the window');
 assert.equal((await latest()).deliveryHealth.lastFreshAt!==null,true,'last good capture is preserved as evidence');
 await sample(23,75,70);
 assert.equal(await health(),'stale','queue dump does not mask outage');
 await sample(24,4,1);
 assert.equal(await health(),'receiving','fresh receipt recovers delivery');
 assert.equal(await health(),'receiving','polls do not create a new incident');
 await pg.exec(`update scc.b09_owner_phone set stopped_at=clock_timestamp() where id='${phone}'`);
 assert.deepEqual((await latest()).deliveryHealth,{state:'off',lastFreshAt:null},'stopped does not warn');
 await pg.exec(`update scc.b09_owner_trial set cancelled_at=clock_timestamp() where id='${trial}'`);
 assert.equal((await latest()).status,'denied','closed scope cannot warn');
 console.log('B09_DELIVERY_HEALTH_DB_PASS 12 checks');
 // Reset the same synthetic fixture without changing the tested SQL.
 await pg.exec(`update scc.b09_owner_trial set cancelled_at=null where id='${trial}';
 update scc.b09_owner_phone set started_at=null,stopped_at=null,work_id=null,control_rev=0 where id='${phone}';
 delete from scc.b09_owner_sample;`);
 const [requestOn,requestOff,ghost,attempt1,attempt2,r2]=[31,32,33,34,35,36].map(id);
 async function browser(action,request,actor=owner,webSession=session){
  return (await pg.query("select scc.b09_trial_account($1,$2,$3,$4,$5,null,null,null) x",[action,actor,webSession,trial,request])).rows[0].x.status;
 }
 async function device(action,payload,digest='c'.repeat(64)){
  return (await pg.query("select scc.b09_trial_work($1,$2,$3,$4,$5) x",[phone,trial,digest,action,JSON.stringify(payload)])).rows[0].x.status;
 }
 const begin=(sessionId,requestId,controlRevision=1)=>({sessionId,requestId,controlRevision,permission:true,consent:true});
 assert.equal(await device('switch_check',{requestId:ghost,enabled:true}),'denied','a link alone authorizes nothing');
 assert.equal(await device('start',begin(attempt1,ghost)),'denied');
 assert.equal(await browser('switch_on',requestOn,viewer),'denied','signed-in but not owner');
 assert.equal(await browser('switch_on',requestOn,owner,id(40)),'denied','another browser session cannot issue');
 assert.equal(await browser('switch_on',requestOn),'ready','authenticated owner ON');
 assert.equal(await device('switch_check',{requestId:requestOn,enabled:true},'d'.repeat(64)),'denied','wrong phone');
 assert.equal(await device('switch_check',{requestId:requestOn,enabled:false}),'denied','direction cannot be changed by link');
 assert.equal(await device('switch_check',{requestId:requestOn,enabled:true}),'ready');
 assert.equal(await device('start',begin(attempt1,requestOn)),'ready');
 assert.equal(await device('start',begin(attempt1,requestOn)),'ready','same lost ACK replay idempotent');
 assert.equal(await device('start',begin(attempt2,requestOn,2)),'denied','cannot reuse for another session');
 assert.equal(await browser('switch_off',requestOff),'ready','authenticated owner OFF');
 assert.equal((await latest()).switchOffPending,true,'do not claim handset already stopped');
 assert.equal(await device('permit',{sessionId:attempt1}),'denied','server fences GPS before handset acknowledgement');
 assert.equal(await device('start',begin(attempt1,requestOn)),'denied','OFF supersedes earlier ON');
 assert.equal(await browser('switch_on',requestOn),'ready','HTTP duplicate is acknowledged without re-issuing');
 assert.equal(await device('start',begin(attempt2,requestOn,2)),'denied','duplicate browser POST never overrides OFF');
 assert.equal(await device('switch_check',{requestId:requestOff,enabled:false}),'ready');
 assert.equal(await device('stop',{sessionId:attempt1,controlRevision:2}),'ready');
 assert.equal(await health(),'off');
 assert.equal((await latest()).switchOffPending,false);
 assert.equal(await browser('switch_on',r2),'ready');
 await pg.query("update scc.b09_owner_switch_command set created_at=clock_timestamp()-interval '30 seconds',expires_at=clock_timestamp()-interval '11 seconds' where request_id=$1",[r2]);
 assert.equal(await device('switch_check',{requestId:r2,enabled:true}),'denied','expired command cannot be checked');
 assert.equal(await device('start',begin(attempt2,r2,3)),'denied','expired command cannot start');
 await pg.query("select scc.b09_trial_purge($1)",[trial]);
 assert.equal((await pg.query('select count(*)::int n from scc.b09_owner_switch_command')).rows[0].n,0,'pilot purge purges auth intents');
 console.log('B09_SWITCH_DB_PASS 25 checks');
}finally {await pg.close();}
