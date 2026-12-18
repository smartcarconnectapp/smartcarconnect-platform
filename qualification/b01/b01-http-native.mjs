import assert from 'node:assert/strict';
import {randomUUID,randomBytes,createHash} from 'node:crypto';
import {once} from 'node:events';
import {createRequire} from 'node:module';
import {createApi} from '../../apps/api/dist/server.js';
import {createB01Store} from '../../apps/api/dist/b01-android.js';

const uri=new URL(process.env.SCC_B01_ISOLATED_URL??'about:blank');
assert.equal(uri.hostname,'127.0.0.1');
assert.equal(uri.pathname,'/scc');
assert.equal(uri.username,'scc');
const require=createRequire(new URL('../../apps/api/package.json',import.meta.url));
const {Pool}=require('pg');
const owner=new Pool({connectionString:uri.href,max:2});
const restricted=new Pool({connectionString:uri.href,max:4,options:'-c role=scc_app_login'});
const served=[];
async function listening(db,identity){
 const server=createApi({health:async()=>({status:'ready'}),...db},'isolated-b01',identity);
 server.listen(0,'127.0.0.1');await once(server,'listening');served.push(server);
 const url='http://127.0.0.1:'+server.address().port+'/api/b01/android/';
 return async (action,bearer,body)=>{
  const r=await fetch(url+action,{method:'POST',headers:{'Content-Type':'application/json',...(bearer?{Authorization:'Bearer '+bearer}:{})},body:JSON.stringify(body)});
  return {code:r.status,body:await r.json(),cache:r.headers.get('cache-control')};
 };
}
const members={owner:[randomUUID(),randomUUID(),randomUUID()],driver:[randomUUID(),randomUUID(),randomUUID()],outsider:[randomUUID(),randomUUID(),randomUUID()]};
const [, , o]=members.owner, [, , d]=members.driver, [, , alien]=members.outsider;
const [g,g2,v,period,member,assignment,policy]=Array.from({length:7},randomUUID);
const probe=await owner.query("SELECT current_database() AS db,inet_server_addr()::text AS host, to_regprocedure('scc.b01_android_work(uuid,uuid,text,text,jsonb)') IS NOT NULL AS installed, (SELECT count(*) FROM scc.\"TelemetryObservation\")=0 AS clean");
assert.deepEqual(probe.rows[0],{db:'scc',host:'127.0.0.1/32',installed:true,clean:true});
try{
 for(const [sub,sid,user] of Object.values(members)){
  await owner.query('INSERT INTO auth.users(id) VALUES($1)',[sub]);
  await owner.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sid,sub]);
  await owner.query('INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES($1,$2,now())',[user,sub]);
 }
 await owner.query("INSERT INTO scc.\"Garage\"(id,kind,name,\"createdById\",\"updatedAt\") VALUES($1,'ORGANIZATION','test A',$2,now()),($3,'ORGANIZATION','test B',$4,now())",[g,o,g2,alien]);
 await owner.query("INSERT INTO scc.\"FleetOrganization\"(id,\"garageId\",\"displayName\",status,\"updatedAt\") VALUES(gen_random_uuid(),$1,'test A','ACTIVE',now()),(gen_random_uuid(),$2,'test B','ACTIVE',now())",[g,g2]);
 await owner.query('INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES($1,$2,now())',[v,g]);
 await owner.query("INSERT INTO scc.\"VehicleOwnershipPeriod\"(id,\"vehicleId\",\"garageId\",\"startedAt\",\"updatedAt\") VALUES($1,$2,$3,now()-interval '1 day',now())",[period,v,g]);
 await owner.query("INSERT INTO scc.\"FleetMembership\"(id,\"garageId\",\"userId\",role,\"joinedAt\",\"grantedById\",\"updatedAt\") VALUES(gen_random_uuid(),$1,$2,'OWNER',now(),$2,now()),(gen_random_uuid(),$3,$4,'OWNER',now(),$4,now()),($5,$1,$6,'DRIVER',now(),$2,now())",[g,o,g2,alien,member,d]);
 await owner.query("INSERT INTO scc.\"FleetDriverAssignment\"(id,\"membershipId\",\"garageId\",\"userId\",\"vehicleId\",\"periodId\",\"assignedById\",\"startsAt\",\"ownedPeriodGarageId\",\"updatedAt\") VALUES($1,$2,$3,$4,$5,$6,$7,now()-interval '1 day',$3,now())",[assignment,member,g,d,v,period,o]);
 await owner.query("INSERT INTO scc.\"TrackingPolicyRevision\"(id,\"garageId\",revision,\"timeZone\",\"retentionSeconds\",\"maxDelaySeconds\",\"movingIntervalSeconds\",\"stationaryIntervalSeconds\",\"effectiveFrom\",\"createdById\") VALUES($1,$2,1,'Asia/Bangkok',3600,60,300,300,now()-interval '1h',$3)",[policy,g,o]);
 const identity={verify:async(header)=>{
  const row=members[header?.replace(/^Bearer /,'')];
  return row?{kind:'verified',subject:row[0],sessionId:row[1],providers:['google']}:{kind:'unauthorized'};
 }};
 const store=createB01Store((sql,params)=>restricted.query(sql,params));
 const post=await listening({b01:store},identity),closed=await listening({},identity);
 assert.equal((await closed('issue','owner',{assignmentId:assignment})).code,404);
 assert.equal((await post('issue',null,{assignmentId:assignment})).code,401);
 assert.equal((await post('issue','outsider',{assignmentId:assignment})).code,403);
 const pair=await post('issue','owner',{assignmentId:assignment});assert.equal(pair.code,200);assert.equal(pair.cache,'no-store');
 const secret=randomBytes(32).toString('base64url'),source=pair.body.sourceId;
 const deviceDigest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',source,assignment,secret])).digest('hex');
 assert.equal((await post('redeem','outsider',{ticket:pair.body.enrollmentTicket,deviceDigest,acceptWorkLocationConsent:true})).code,403);
 const redeemed=await post('redeem','driver',{ticket:pair.body.enrollmentTicket,deviceDigest,acceptWorkLocationConsent:true});assert.equal(redeemed.code,200);
 assert.equal((await post('redeem','driver',{ticket:pair.body.enrollmentTicket,deviceDigest,acceptWorkLocationConsent:true})).code,403);
 assert.equal(redeemed.body.deviceCredential,undefined);
 const auth=['b01d',source,assignment,secret].join('.'),sid=randomUUID(),start={sessionId:sid,permission:true,consent:true,controlRevision:1};
 assert.equal((await post('verify',auth,{})).code,200);
 assert.equal((await post('list','outsider',{assignmentId:assignment})).code,403);
 assert.deepEqual((await post('list','owner',{assignmentId:assignment})).body.devices.map(x=>[x.sourceId,x.state]),[[source,'ENROLLED']]);
 assert.equal((await post('start',auth,start)).code,403);
 await owner.query("INSERT INTO scc.\"TrackingWorkWindow\"(id,\"policyId\",\"garageId\",\"driverAssignmentId\",\"vehicleId\",\"periodId\",\"userId\",\"startsAt\",\"endsAt\") VALUES(gen_random_uuid(),$1,$2,$3,$4,$5,$6,now()-interval '5min',now()+interval '5min')",[policy,g,assignment,v,period,d]);
 const ready=await post('start',auth,start);assert.equal(ready.code,200);assert.equal(ready.body.intervalSeconds,300);
 const permit=await post('permit',auth,{sessionId:sid});assert.equal(permit.code,200);
 const fresh=(id=randomUUID())=>({sessionId:sid,eventId:id,occurredAt:new Date().toISOString(),latitude:0.5,longitude:0.7,accuracyMeters:10});
 const body=fresh();
 assert.equal((await post('ingest',auth,{...body,garageId:g2})).code,400);
 const pairOfRetries=await Promise.all([post('ingest',auth,body),post('ingest',auth,body)]);
 assert.deepEqual(pairOfRetries.map(x=>x.code),[200,200]);
 assert.equal(pairOfRetries[0].body.receiptId,pairOfRetries[1].body.receiptId);
 assert.equal(pairOfRetries[0].body.eventId,body.eventId);
 assert.deepEqual(pairOfRetries.map(x=>x.body.replayed).sort(),[false,true]);
 const visible=await owner.query('SELECT count(*)::int AS n FROM scc."TelemetryObservation" WHERE id=$1 AND "producerEventId"=$2',[pairOfRetries[0].body.receiptId,body.eventId]);
 assert.equal(visible.rows[0].n,1,'receipt must follow observable native commit');
 assert.equal((await post('ingest',auth,{...body,latitude:0.6})).code,409);
 const second=fresh();
 const [parallelIngest,stopped]=await Promise.all([post('ingest',auth,second),post('stop',auth,{sessionId:sid,controlRevision:2})]);
 assert.equal(stopped.code,200);assert.ok([200,403].includes(parallelIngest.code));
 const raced=await owner.query('SELECT count(*)::int AS n FROM scc."TelemetryObservation" WHERE "producerEventId"=$1',[second.eventId]);
 assert.equal(raced.rows[0].n,parallelIngest.code===200?1:0);
 assert.equal((await post('permit',auth,{sessionId:sid})).code,403);
 assert.equal((await post('ingest',auth,fresh())).code,403);
 // Re-send a Stop whose ACK was lost. Delayed Start for the stopped revision cannot resurrect it.
 const stopRetry=await post('stop',auth,{sessionId:sid,controlRevision:2});
 assert.equal(stopRetry.body.controlRevision,2);
 assert.equal((await post('start',auth,start)).code,409);
 // Stop before an unavailable/lost Start reaches PostgreSQL: cancel even a session the server never saw.
 const pending=randomUUID();
 assert.equal((await post('stop',auth,{sessionId:pending,controlRevision:4})).code,200);
 assert.equal((await post('start',auth,{...start,sessionId:pending,controlRevision:3})).code,409);
 // Process death / lost Start ACK with no Stop sent; a new explicit Start replaces the earlier session.
 const sid2=randomUUID(),sid3=randomUUID();
 const lostStart={...start,sessionId:sid2,controlRevision:5};
 assert.equal((await post('start',auth,lostStart)).code,200);
 assert.equal((await post('start',auth,lostStart)).body.sessionId,sid2);
 assert.equal((await post('start',auth,{...start,sessionId:sid3,controlRevision:6})).code,200);
 assert.equal((await post('stop',auth,{sessionId:sid2,controlRevision:5})).code,409);
 assert.equal((await post('permit',auth,{sessionId:sid2})).code,403);
 assert.equal((await post('permit',auth,{sessionId:sid3})).code,200);
 assert.equal((await owner.query('SELECT count(*)::int AS n FROM scc."MobileTrackingSession" WHERE "revokedAt" IS NULL AND "sourceId"=$1',[source])).rows[0].n,1);
 // Model an expired key in the grace period: no permit or write. Device owns next key before rotation.
 await owner.query("UPDATE scc.\"TelemetryCredential\" SET \"validFrom\"=now()-interval '2 days',\"validUntil\"=now()-interval '1 second' WHERE \"sourceId\"=$1 AND \"revokedAt\" IS NULL",[source]);
 assert.equal((await post('verify',auth,{})).body.status,'expired');
 assert.equal((await post('ingest',auth,{...fresh(),sessionId:sid3})).body.status,'expired');
 const next=randomBytes(32).toString('base64url');
 const nextDigest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',source,assignment,next])).digest('hex');
 const futureAuth=['b01d',source,assignment,next].join('.');
 assert.equal((await post('verify',futureAuth,{})).code,403);
 const rotated=await post('rotate',auth,{nextDigest});
 assert.equal(rotated.code,200);assert.equal(rotated.body.deviceCredential,undefined);
 // Treat the response as lost: verify the staged candidate and do not provision a further key.
 assert.equal((await post('verify',futureAuth,{})).code,200);
 assert.equal((await post('rotate',auth,{nextDigest})).body.status,'revoked');
 // Driver withdrawal via endpoint, not by the fixture mutating Consent.
 const withdrawal={sessionId:sid3,controlRevision:7};
 assert.equal((await post('withdraw',futureAuth,withdrawal)).code,200);
 assert.equal((await post('withdraw',futureAuth,withdrawal)).body.controlRevision,7);
 assert.equal((await post('verify',futureAuth,{})).body.status,'consent_required');
 assert.equal((await post('start',futureAuth,{...start,sessionId:randomUUID(),controlRevision:8})).body.status,'consent_required');
 assert.equal((await post('ingest',futureAuth,{...fresh(),sessionId:sid3})).code,403);
 const consent=await owner.query('SELECT count(*)::int AS n FROM scc."Consent" WHERE "userId"=$1 AND purpose=$2 AND "revokedAt" IS NOT NULL',[d,'PHASE2_LOCATION_WORK_TIME']);
 assert.equal(consent.rows[0].n,1);
 // Only a new owner ticket, authenticated driver and explicit opt-in can create new consent.
 const renewed=await post('issue','owner',{assignmentId:assignment});
 assert.equal(renewed.code,200);
 const reSource=renewed.body.sourceId,reSecret=randomBytes(32).toString('base64url');
 const reDigest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',reSource,assignment,reSecret])).digest('hex');
 assert.equal((await post('redeem','driver',{ticket:renewed.body.enrollmentTicket,deviceDigest:reDigest,acceptWorkLocationConsent:false})).code,400);
 assert.equal((await post('redeem','driver',{ticket:renewed.body.enrollmentTicket,deviceDigest:reDigest,acceptWorkLocationConsent:true})).code,200);
 assert.equal((await post('verify',futureAuth,{})).body.status,'consent_required','new consent must not reactivate old handset credential');
 const revoked=await post('revoke','owner',{assignmentId:assignment,sourceId:source});
 assert.equal(revoked.code,200);
 assert.equal((await post('verify',futureAuth,{})).body.status,'revoked');
 assert.equal((await owner.query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"')).rows[0].n,1+raced.rows[0].n);
 await assert.rejects(restricted.query('SELECT "latitude" FROM scc."TelemetryObservation"'),{code:'42501'});
 console.log('PASS B01 PostgreSQL HTTP lifecycle: lost ACK and process-death restart, stale fence, old-session denial, expiry and interrupted rotation, withdrawal and explicit re-consent, no rejected GPS persistence');
} finally {
 await Promise.all(served.map(s=>new Promise(resolve=>s.close(resolve))));
 await restricted.end();await owner.end();
}
