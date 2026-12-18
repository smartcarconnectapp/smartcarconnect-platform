import assert from 'node:assert/strict';
import {randomUUID,randomBytes,createHash} from 'node:crypto';
import {once} from 'node:events';
import {createRequire} from 'node:module';
import {createApi} from '../../apps/api/dist/server.js';
import {createB01Store} from '../../apps/api/dist/b01-android.js';
import {createB02Store} from '../../apps/api/dist/b02-visibility.js';
import {createB03Store} from '../../apps/api/dist/b03-history-route.js';
import {createB09AccountStore} from '../../apps/api/dist/b09-account-phone.js';

const uri=new URL(process.env.SCC_B09_ISOLATED_URL??'about:blank');
assert.deepEqual([uri.protocol,uri.hostname,uri.pathname,uri.username],['postgresql:','127.0.0.1','/scc','scc']);
const {Pool}=createRequire(new URL('../../apps/api/package.json',import.meta.url))('pg');
const admin=new Pool({connectionString:uri.href}),app=new Pool({connectionString:uri.href,options:'-c role=scc_app_login'});
const sql=app.query.bind(app),db=admin.query.bind(admin), identities=new Map(),servers=[];
const id=()=>randomUUID();
const hash=s=>createHash('sha256').update(s).digest('hex');
const proof=()=>randomBytes(32).toString('base64url');
const path=s=>'/api/b09/account-phone/'+s,b01=s=>'/api/b01/android/'+s;
async function person(key){
 const subject=id(),sessionId=id(),account=id();
 await db('INSERT INTO auth.users(id) VALUES($1)',[subject]);
 await db('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
 await db('INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES($1,$2,now())',[account,subject]);
 identities.set(key,{kind:'verified',subject,sessionId,providers:['google']});return account;
}
async function fleet(owner,driver,name){
 const garage=id(),org=id(),vehicle=id(),period=id(),member=id();
 await db('INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES($1,\'ORGANIZATION\',$2,$3,now())',[garage,name,owner]);
 await db('INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES($3,$1,$2,\'ACTIVE\',now())',[garage,name,org]);
 await db('INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),$1,$2,\'OWNER\',now(),$2,now()),($3,$1,$4,\'DRIVER\',now(),$2,now())',[garage,owner,member,driver]);
 await db('INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES($1,$2,$3,now())',[vehicle,garage,name+' car']);
 await db('INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES($1,$2,$3,now()-interval \'1 day\',now())',[period,vehicle,garage]);
 return {garage,org,vehicle,period,member,assignment:id(),policy:id()};
}
async function serve(stores){
 const server=createApi({health:async()=>({status:'ready'}),...stores},'isolated-b09-account',{verify:async h=>identities.get(h?.replace(/^Bearer /,''))??{kind:'unauthorized'}});
 server.listen(0,'127.0.0.1');await once(server,'listening');servers.push(server);
 return async (p,token,data={})=>{
  const r=await fetch('http://127.0.0.1:'+server.address().port+p,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(data),signal:AbortSignal.timeout(10000)});
  return {code:r.status,json:await r.json()};
 };
}
function expect(x,code,tag){assert.equal(x.code,code,tag+': '+String(x.json?.status));return x.json;}
try{
 const initial=(await db("SELECT inet_server_addr()::text AS addr, current_database() AS name, (SELECT count(*) FROM scc.\"TelemetryObservation\")::int AS points")).rows[0];
 assert.deepEqual(initial,{addr:'127.0.0.1/32',name:'scc',points:0});
 const [owner,driver,otherOwner,otherDriver]=await Promise.all(['owner','driver','other-owner','other-driver'].map(person));
 const one=await fleet(owner,driver,'Account proof'),other=await fleet(otherOwner,otherDriver,'Other tenant');
 const post=await serve({b09AccountPhone:createB09AccountStore(sql),b01:createB01Store(sql),b02:createB02Store(sql),b03:createB03Store(sql),
  fleet:async(subject,session,payload)=>(await sql('SELECT scc.a17_fleet($1::uuid,$2::uuid,$3::jsonb) AS result',[subject,session,JSON.stringify(payload)])).rows[0].result});
 const closed=await serve({});
 expect(await closed(path('assignments'),'driver'),404,'closed flag');
 expect(await post(path('assignments'),null),401,'no account');
 expect(await post(b01('issue'),'owner',{assignmentId:one.assignment}),404,'manual issue disabled for integrated runtime');
 expect(await post(b01('redeem'),'driver'),404,'manual redemption disabled for integrated runtime');
 for(const [f,o] of [[one,'owner'],[other,'other-owner']]){
  expect(await post('/api/fleet/workspace',o,{organizationId:f.org,action:'assign',membershipId:f.member,vehicleId:f.vehicle,assignmentId:f.assignment,endsAt:null}),200,'phase1 assigns existing vehicle');
 }
 const visible=expect(await post(path('assignments'),'driver'),200,'driver vehicles');
 assert.deepEqual(visible.assignments.map(a=>[a.assignmentId,a.vehicleId]),[[one.assignment,one.vehicle]]);
 const ownerView=expect(await post(path('assignments'),'owner'),200,'owner is not the driver');assert.deepEqual(ownerView.assignments,[]);
 const verifier=proof(), input={assignmentId:one.assignment,deviceChallenge:hash(verifier),acceptWorkLocationConsent:true};
 expect(await post(path('authorize'),'other-driver',input),403,'cross-tenant authorize');
 expect(await post(path('authorize'),'owner',input),403,'owner cannot enroll as driver');
 expect(await post(path('authorize'),'driver',{...input,acceptWorkLocationConsent:false}),400,'no consent');
 const grant=expect(await post(path('authorize'),'driver',input),200,'account authorize').grant;
 const [,source,ass]=grant.split('.');assert.equal(ass,one.assignment);
 const secret=proof(),device='b01d.'+[source,ass,secret].join('.');
 const digest=hash(JSON.stringify(['scc-b01-v1','device',source,ass,secret]));
 const payload={grant,verifier,deviceDigest:digest};
 assert.equal((await db('SELECT count(*)::int AS n FROM scc."TelemetrySource"')).rows[0].n,0);
 expect(await post(path('redeem'),null,{...payload,verifier:proof()}),403,'stolen grant without verifier');
 expect(await post(path('redeem'),null,payload),200,'verified same-device grant');
 expect(await post(path('redeem'),null,payload),200,'lost ACK same device only');
 expect(await post(path('redeem'),null,{...payload,deviceDigest:hash(proof())}),403,'grant cannot rebind another device');
 const different=expect(await post(path('authorize'),'driver',{...input,deviceChallenge:hash('b'.repeat(43))}),200,'second approved request').grant;
 expect(await post(path('redeem'),null,{grant:different,verifier:'b'.repeat(43),deviceDigest:hash(proof())}),409,'cannot silently replace sole active phone');
 assert.equal((await db('SELECT count(*)::int AS n FROM scc."TelemetrySource"')).rows[0].n,1);
 const listed=expect(await post(b01('list'),'owner',{assignmentId:one.assignment}),200,'phase1 owner can see enrolled phone');
 assert.equal(listed.devices[0].sourceId,source);
 expect(await post(b01('list'),'other-owner',{assignmentId:one.assignment}),403,'other owner cannot see phone');
 const sessionId=id(),fix={sessionId,eventId:id(),occurredAt:new Date().toISOString(),latitude:0.5,longitude:0.7,accuracyMeters:8};
 expect(await post(b01('ingest'),device,fix),403,'no capture before work');
 expect(await post(b01('start'),device,{sessionId,permission:true,consent:true,controlRevision:1}),403,'no allowed window');
 await db("INSERT INTO scc.\"TrackingPolicyRevision\"(id,\"garageId\",revision,\"timeZone\",\"retentionSeconds\",\"maxDelaySeconds\",\"movingIntervalSeconds\",\"stationaryIntervalSeconds\",\"effectiveFrom\",\"createdById\") VALUES($1,$2,1,'Asia/Bangkok',3600,60,300,300,now()-interval '1 hour',$3)",[one.policy,one.garage,owner]);
 const schedule={assignmentId:one.assignment,windowId:id(),startsAt:new Date().toISOString(),endsAt:new Date(Date.now()+1800000).toISOString()};
 expect(await post(path('schedule'),'other-owner',schedule),403,'other tenant cannot set work window');
 expect(await post(path('schedule'),'driver',schedule),403,'driver cannot set an owner window');
 expect(await post(path('schedule'),'owner',schedule),200,'owner sets bounded work window using API');
 expect(await post(path('schedule'),'owner',schedule),200,'repeat save does not duplicate');
 expect(await post(path('schedule'),'owner',{...schedule,windowId:id()}),409,'overlapping windows blocked');
 const start=expect(await post(b01('start'),device,{sessionId,permission:true,consent:true,controlRevision:1}),200,'start work');assert.equal(start.intervalSeconds,300);
 fix.occurredAt=new Date().toISOString();
 assert.equal(expect(await post(b01('ingest'),device,fix),200,'store synthetic fix').replayed,false);
 assert.equal(expect(await post(b01('ingest'),device,fix),200,'retry fix').replayed,true);
 const history={assignmentId:one.assignment,from:new Date(Date.now()-120000).toISOString(),to:new Date(Date.now()+1000).toISOString()};
 const inOwner=expect(await post('/api/b03/android/history','owner',history),200,'existing owner history sees own car');
 assert.equal(inOwner.points.length,1);
 expect(await post('/api/b03/android/history','other-owner',history),403,'other tenant history access denied');
 expect(await post(b01('stop'),device,{sessionId,controlRevision:2}),200,'stop work');
 expect(await post(b01('ingest'),device,{...fix,eventId:id()}),403,'blocked after stop');
 expect(await post(b01('withdraw'),device,{sessionId,controlRevision:3}),200,'withdraw consent');
 assert.equal(expect(await post('/api/b03/android/history','owner',history),200,'history masked by withdrawal').points.length,0);
 assert.equal((await db('SELECT count(*)::int AS n FROM scc."TelemetryObservation"')).rows[0].n,1);
 const direct=await sql("SELECT has_table_privilege(current_user,'scc.b09_phone_enrollment_grant','SELECT') AS exposed");
 assert.equal(direct.rows[0].exposed,false);
 console.log('B09_ACCOUNT_FLEET_PG_PASS phase1_assign existing_driver no_manual_code one_phone verifier_required visibility_isolation stop_withdraw');
} finally {
 for(const s of servers){const done=once(s,'close');s.close();s.closeAllConnections();await done;}
 await Promise.all([admin.end(),app.end()]);
}
