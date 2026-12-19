import {PGlite} from '@electric-sql/pglite';
import {stripTypeScriptTypes} from 'node:module';
import fs from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {once} from 'node:events';
import {createServer} from 'node:http';
import {createHash} from 'node:crypto';
import assert from 'node:assert/strict';
const db=new PGlite();
const fixture=`
CREATE ROLE scc_migration_login; CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scc_app_login;
CREATE SCHEMA scc; CREATE SCHEMA scc_auth_private; GRANT USAGE ON SCHEMA scc,scc_auth_private TO scc_migration_login;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY, "authSubject" uuid,status text);
CREATE TABLE scc."Garage"(id uuid PRIMARY KEY,name text);
CREATE TABLE scc."Vehicle"(id uuid PRIMARY KEY,nickname text,"enteredMake" text,"enteredModel" text);
CREATE TABLE scc."VehicleOwnershipPeriod"(id uuid,"vehicleId" uuid,"garageId" uuid,PRIMARY KEY(id,"vehicleId","garageId"));
CREATE TABLE scc."FleetOrganization"(id uuid PRIMARY KEY,"garageId" uuid,status text);
CREATE TABLE scc.admission ("user" uuid,vehicle uuid,scope uuid,period uuid,kind text,basis text,fleet_use uuid);
GRANT SELECT ON ALL TABLES IN SCHEMA scc TO scc_migration_login;
CREATE FUNCTION scc_auth_private.is_live_session(u uuid,s uuid) RETURNS boolean LANGUAGE sql IMMUTABLE AS
'SELECT substring(u::text,1,35)=substring(s::text,1,35) AND u::text LIKE ''%1'' AND s::text LIKE ''%2''';
CREATE FUNCTION scc.b09_vehicle_drive_admission(u uuid,v uuid,g uuid) RETURNS TABLE(scope_kind text,scope_id uuid,vehicle_id uuid,period_id uuid,fleet_use_id uuid,access_basis text)
LANGUAGE sql AS 'SELECT kind,scope,vehicle,period,fleet_use,basis FROM scc.admission WHERE "user"=u AND vehicle=v AND scope=g';
`;
await db.exec(fixture);
await db.exec(await fs.readFile(new URL('./owner-attended-trial-candidate.sql',import.meta.url),'utf8'));
const uuid=i=>'10000000-0000-4000-8000-'+String(i).padStart(12,'0');
const [subject,session,user,vehicle,period,garage,company,org,use,trial,phone,work,event,other]=[1,2,3,4,5,6,7,8,9,10,11,12,13,14].map(uuid);
const u=x=>"'"+x+"'";
await db.exec(`
INSERT INTO scc."AppUser" VALUES (${u(user)},${u(subject)},'ACTIVE');
INSERT INTO scc."Garage" VALUES (${u(garage)},'personal'),(${u(company)},'test company');
INSERT INTO scc."Vehicle" VALUES (${u(vehicle)},'test vehicle',NULL,NULL);
INSERT INTO scc."VehicleOwnershipPeriod" VALUES (${u(period)},${u(vehicle)},${u(garage)});
INSERT INTO scc."FleetOrganization" VALUES (${u(org)},${u(company)},'ACTIVE');
INSERT INTO scc.admission VALUES (${u(user)},${u(vehicle)},${u(company)},${u(period)},'COMPANY','COMPANY_OWNER',${u(use)}),
 (${u(user)},${u(vehicle)},${u(garage)},${u(period)},'PERSONAL','VEHICLE_OWNER',NULL);
INSERT INTO scc.b09_owner_trial VALUES (${u(trial)},${u(user)},${u(vehicle)},${u(period)},${u(garage)},${u(company)},clock_timestamp()-interval '1 minute',clock_timestamp()+interval '30 minutes',NULL);
`);
const account=async (action,sid=session)=>(await db.query("SELECT scc.b09_trial_account($1,$2,$3,$4,NULL,NULL,NULL,NULL) AS result",[action,subject,sid,trial])).rows[0].result;
const cars=await account('vehicles');
assert.equal(cars.vehicles.length,1);
assert.deepEqual(Object.fromEntries(['vehicleId','scopeId','periodId','organizationId','fleetUseId'].map(k=>[k,cars.vehicles[0][k]])),{vehicleId:vehicle,scopeId:company,periodId:period,organizationId:org,fleetUseId:use});
assert.deepEqual(await account('latest'),{status:'ready',phoneLinked:false,viewerRole:'OWNER',canControl:true,sharingState:'not_started',deliveryHealth:{state:'off',lastFreshAt:null},switchOffPending:false,latest:null});
assert.deepEqual(await account('latest',other),{status:'denied'});
const existing=uuid(21),first=uuid(22),second=uuid(23),third=uuid(24);
const oneTap=(action,attempt,verifier,digest=null,withSession=true)=>
  db.query('SELECT scc.b09_trial_account($1,$2,$3,$4,$5,$6,$7,$8) AS result',
   [action,withSession?subject:null,withSession?session:null,trial,attempt,
    action==='claim'?null:'a'.repeat(64),verifier,digest]).then(r=>r.rows[0].result.status);
const p1='b'.repeat(64),p2='c'.repeat(64),device='d'.repeat(64);
assert.equal(await oneTap('issue',existing,p1),'ready');
assert.equal(await oneTap('claim',existing,p1,device,false),'denied','legacy grant cannot be claimed without legacy secret');
assert.equal(await oneTap('issue_one_tap',first,p1),'ready','replaces same-session pending grant immediately');
assert.equal(await oneTap('issue_one_tap',first,p1),'ready','safe HTTP retry');
assert.equal(await oneTap('issue_one_tap',first,p2),'conflict','same ID cannot switch its phone proof');
assert.equal(await oneTap('issue_one_tap',second,p2),'ready');
assert.equal(await oneTap('claim',first,p1,device,false),'denied','superseded request cannot link');
assert.equal(await oneTap('claim',second,p1,device,false),'denied','wrong proof cannot link');
assert.equal(await oneTap('redeem',second,p2,device,false),'denied','one-tap cannot be redeemed via legacy API');
assert.equal(await oneTap('claim',second,p2,device,false),'ready');
assert.equal(await oneTap('claim',second,p2,device,false),'ready','lost claim reply can retry with same phone key');
assert.equal(await oneTap('claim',second,p2,'e'.repeat(64),false),'denied','linked proof cannot rotate phone key');
assert.equal(await oneTap('issue_one_tap',third,p1),'conflict','new attempt must not unlink an already linked phone');
assert.deepEqual(await account('latest'),{status:'ready',phoneLinked:true,viewerRole:'OWNER',canControl:true,sharingState:'not_started',deliveryHealth:{state:'off',lastFreshAt:null},switchOffPending:false,latest:null});
assert.equal((await db.query('SELECT count(*)::int n FROM scc.b09_owner_sample')).rows[0].n,0);
await db.exec('DELETE FROM scc.b09_owner_phone');
console.log('B09_ONE_TAP_DB_PASS 15 checks');
await db.exec(`INSERT INTO scc.b09_owner_phone(id,trial_id,subject_id,browser_session,grant_hash,verifier_hash,grant_end,device_hash,work_id,started_at) VALUES (${u(phone)},${u(trial)},${u(subject)},${u(session)},repeat('a',64),repeat('b',64),clock_timestamp(),repeat('c',64),${u(work)},clock_timestamp());
INSERT INTO scc.b09_owner_sample VALUES(${u(phone)},${u(work)},${u(event)},clock_timestamp(),clock_timestamp(),1,2,5);`);
let verifier=await db.query("SELECT scc.b09_trial_work($1,$2,$3,'verify','{}') result",[phone,trial,'c'.repeat(64)]);
assert.equal(verifier.rows[0].result.vehicleLabel,'test vehicle');
verifier=await db.query("SELECT scc.b09_trial_work($1,$2,$3,'verify','{}') result",[phone,trial,'d'.repeat(64)]);
assert.deepEqual(verifier.rows[0].result,{status:'denied'});
let latest=await account('latest');assert.equal(latest.sharingState,'sharing');assert.equal(latest.phoneLinked,true);assert.equal(latest.latest.latitude,1);
await db.exec('UPDATE scc.b09_owner_phone SET stopped_at=clock_timestamp()');
latest=await account('latest');assert.equal(latest.sharingState,'stopped');assert.equal(latest.latest.latitude,1);
await db.exec('UPDATE scc.b09_owner_phone SET withdrawn_at=clock_timestamp()');
assert.equal((await account('latest')).latest,null);
// The existing assigned-driver role can operate only its own GPS session; owners
// can view the same scoped vehicle but cannot control the driver's phone.
const [driverSubject,driverSession,driverUser,strangerSubject,strangerSession,strangerUser,dPhone,dWork,dEvent,onRequest]=
 [31,32,33,41,42,43,44,45,46,47].map(uuid);
await db.exec(`
 INSERT INTO scc."AppUser" VALUES (${u(driverUser)},${u(driverSubject)},'ACTIVE'),(${u(strangerUser)},${u(strangerSubject)},'ACTIVE');
 INSERT INTO scc.admission VALUES
  (${u(driverUser)},${u(vehicle)},${u(company)},${u(period)},'COMPANY','ASSIGNED_DRIVER',${u(use)}),
  (${u(strangerUser)},${u(vehicle)},${u(company)},${u(period)},'COMPANY','ASSIGNED_DRIVER',${u(use)});
 UPDATE scc.b09_owner_trial SET user_id=${u(driverUser)} WHERE id=${u(trial)};
`);
const dAccount=(action,s=driverSubject,sessionId=driverSession,id=null,grant=null,proof=null,digest=null)=>db.query(
 'SELECT scc.b09_trial_account($1,$2,$3,$4,$5,$6,$7,$8) AS result',[action,s,sessionId,trial,id,grant,proof,digest]).then(r=>r.rows[0].result);
const dWorkCall=(a,body)=>db.query('SELECT scc.b09_trial_work($1,$2,$3,$4,$5::jsonb) AS result',
 [dPhone,trial,device,a,JSON.stringify(body)]).then(r=>r.rows[0].result);
assert.equal((await dAccount('vehicles')).vehicles[0].viewerRole,'DRIVER');
assert.deepEqual((await dAccount('vehicles',strangerSubject,strangerSession)).vehicles,[]);
assert.equal((await dAccount('status',strangerSubject,strangerSession)).status,'denied');
assert.equal((await dAccount('latest')).status,'denied');
assert.equal((await dAccount('issue_one_tap',subject,session,dPhone,p1,p2)).status,'denied');
assert.equal((await dAccount('issue_one_tap',driverSubject,driverSession,dPhone,p1,p2)).status,'ready');
assert.equal((await dAccount('claim',null,null,dPhone,null,p2,device)).status,'ready');
assert.equal((await dAccount('status')).canControl,true);
assert.equal((await dAccount('switch_on',subject,session,onRequest)).status,'denied');
const startBody={sessionId:dWork,requestId:onRequest,controlRevision:1,permission:true,consent:true};
assert.equal((await dWorkCall('start',startBody)).status,'denied');
assert.equal((await dAccount('switch_on',driverSubject,driverSession,onRequest)).status,'ready');
assert.equal((await dWorkCall('start',{...startBody,consent:false})).status,'consent_required');
assert.equal((await dWorkCall('start',startBody)).status,'ready');
const t0=(await db.query('SELECT clock_timestamp() t')).rows[0].t;
assert.equal((await dWorkCall('ingest',{sessionId:dWork,controlRevision:1,eventId:dEvent,occurredAt:t0.toISOString(),latitude:3,longitude:4,accuracyMeters:6})).status,'ready');
assert.equal((await dAccount('status')).latest,null);
assert.equal((await dAccount('latest')).status,'denied');
const readOwner=await dAccount('latest',subject,session);
assert.equal(readOwner.canControl,false);
assert.equal(readOwner.latest.latitude,3);
await db.exec(`DELETE FROM scc.admission WHERE "user"=${u(user)} AND scope=${u(garage)}`);
const restrictedCompany=await dAccount('latest',subject,session);
assert.equal(restrictedCompany.status,'ready');
assert.equal(restrictedCompany.locationRestricted,true);
assert.equal(restrictedCompany.latest,null);
assert.equal(restrictedCompany.canControl,false);
await db.exec(`INSERT INTO scc.admission VALUES (${u(user)},${u(vehicle)},${u(garage)},${u(period)},'PERSONAL','VEHICLE_OWNER',NULL)`);
console.log('B09_PRIVATE_CAR_COMPANY_GPS_RESTRICTION_PASS');
assert.equal((await dAccount('status',subject,session)).latest,null);
await db.exec(`DELETE FROM scc.admission WHERE "user"=${u(driverUser)}`);
assert.equal((await dAccount('status')).status,'denied');
assert.equal((await dAccount('latest',subject,session)).status,'denied');
assert.equal((await dWorkCall('permit',{sessionId:dWork})).status,'denied');
assert.equal((await dWorkCall('stop',{sessionId:dWork,controlRevision:2})).status,'ready');
console.log('B09_DRIVER_SCOPE_DB_PASS (only current assigned driver controls phone, only owner sees coordinates, revoked driver can still stop)');
await db.exec('DELETE FROM scc.admission');
assert.deepEqual(await account('latest'),{status:'denied'});
assert.deepEqual(await account('vehicles'),{status:'ready',vehicles:[]});
await db.close();
console.log('LOCAL PGLITE: real candidate SQL, scoped fixture, joined Phase 1 identifiers, stop, withdraw, and lost access PASS');
const src=await fs.readFile(new URL('../../apps/api/src/b09-owner-trial.ts',import.meta.url),'utf8');
const temp=await fs.mkdtemp(join(tmpdir(),'scc-ux-check-'));
const route=join(temp,'route.mjs');
await fs.writeFile(route,stripTypeScriptTypes(src,{mode:'strip'}));
const {handleB09OwnerTrial,createB09OwnerTrial}=await import(pathToFileURL(route).href);
const path=join(temp,'test.apk');
const bytes=Buffer.from([0x50,0x4b,0x03,0x04,0x00,0x01,0x02,0x03]);
await fs.writeFile(path,bytes);
process.env.SCC_B09_OWNER_TRIAL_APK_PATH=path;
process.env.SCC_B09_OWNER_TRIAL_APK_SHA256=createHash('sha256').update(bytes).digest('hex');
let hasAuthority=true,flag=true,restrictLocation=false;
const svc=createB09OwnerTrial(async()=>({rows:[{result:hasAuthority?{status:'ready',latest:restrictLocation?{latitude:3,longitude:4}:null,locationRestricted:restrictLocation,sharingState:'not_started',phoneLinked:false,viewerRole:'OWNER',canControl:true}:{status:'denied'}}]}));
const identity={verify:async h=>h==='Bearer fixture'?{kind:'verified',subject,sessionId:session}:{kind:'unauthorized'}};
const server=createServer(async(req,res)=>{
 const handled=await handleB09OwnerTrial(req,res,identity,flag?svc:undefined,async(req)=>{let body='';for await (const chunk of req)body+=chunk;return JSON.parse(body);});
 if(!handled){res.statusCode=404;res.end();}
});
server.listen(0,'127.0.0.1');await once(server,'listening');
try{
 const origin='http://127.0.0.1:'+server.address().port;
 const post=(action,auth=true)=>fetch(origin+'/api/b09/owner-trial/'+action,{method:'POST',headers:{'Content-Type':'application/json',...(auth?{Authorization:'Bearer fixture'}:{})},body:JSON.stringify({trialId:trial})});
 assert.equal((await post('apk',false)).status,401);
 hasAuthority=false;assert.equal((await post('apk')).status,403);hasAuthority=true;
 const ready=await post('latest');assert.equal((await ready.json()).apkAvailable,true);
 restrictLocation=true;
 const masked=await (await post('latest')).json();
 assert.equal(masked.locationRestricted,true);
 assert.equal(masked.latest,null,'HTTP must suppress precise coordinates on a restricted result');
 restrictLocation=false;
 const apk=await post('apk');assert.equal(apk.status,200);assert.equal(apk.headers.get('cache-control'),'no-store');assert.deepEqual(Buffer.from(await apk.arrayBuffer()),bytes);
 assert.equal((await fetch(origin+'/api/b09/owner-trial/apk')).status,405);
 assert.equal((await fetch(origin+'/b09/owner-open')).status,200);
 flag=false;assert.equal((await fetch(origin+'/b09/owner-open')).status,404);assert.equal((await post('apk')).status,404);
 delete process.env.SCC_B09_OWNER_TRIAL_APK_SHA256;
 assert.equal(await createB09OwnerTrial(async()=>({rows:[]})).apk(),null);
 console.log('LOCAL HTTP: gated fallback, owner-scope APK, no public GET, and disabled gate PASS');
}finally{await new Promise(resolve=>server.close(resolve));await fs.rm(temp,{recursive:true,force:true});}
