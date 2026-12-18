import assert from 'node:assert/strict';
import {randomUUID,randomBytes,createHash} from 'node:crypto';
import {performance} from 'node:perf_hooks';
import {once} from 'node:events';
import {createRequire} from 'node:module';
import {createApi} from '../../apps/api/dist/server.js';
import {createB01Store} from '../../apps/api/dist/b01-android.js';
import {createB02Store} from '../../apps/api/dist/b02-visibility.js';
import {createB03Store} from '../../apps/api/dist/b03-history-route.js';
import {createB07Store} from '../../apps/api/dist/b07-answer-route.js';

const uri=new URL(process.env.SCC_B09_ISOLATED_URL??'about:blank');
assert.equal(uri.protocol,'postgresql:');assert.equal(uri.hostname,'127.0.0.1');
assert.equal(uri.pathname,'/scc');assert.equal(uri.username,'scc');
const require=createRequire(new URL('../../apps/api/package.json',import.meta.url));
const {Pool}=require('pg');
const admin=new Pool({connectionString:uri.href,max:2});
const app=new Pool({connectionString:uri.href,max:8,options:'-c role=scc_app_login'});
const sql=(text,values)=>app.query(text,values);
const identities=new Map();const servers=[];
async function makeIdentity(label){
 const [subject,sessionId,user]=Array.from({length:3},randomUUID);
 await admin.query('INSERT INTO auth.users(id) VALUES($1)',[subject]);
 await admin.query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
 await admin.query('INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES($1,$2,now())',[user,subject]);
 identities.set(label,{kind:'verified',subject,sessionId,providers:['google']});
 return user;
}
async function serve(stores){
 const identity={verify:async h=>identities.get(h?.replace(/^Bearer /,''))??{kind:'unauthorized'}};
 const server=createApi({health:async()=>({status:'ready'}),...stores},'isolated-b09',identity);
 server.listen(0,'127.0.0.1');await once(server,'listening');servers.push(server);
 const base='http://127.0.0.1:'+server.address().port;
 return async (path,bearer,data)=>{
  const started=performance.now();
  const r=await fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',
   ...(bearer?{Authorization:'Bearer '+bearer}:{})},body:JSON.stringify(data),signal:AbortSignal.timeout(10000)});
  const body=await r.json();
  return {status:r.status,body,ms:performance.now()-started};
 };
}
function ok(result){assert.equal(result.status,200,JSON.stringify({status:result.status,kind:result.body.status}));return result.body;}
const android=x=>'/api/b01/android/'+x;
const visibility='/api/b02/android/visibility',history='/api/b03/android/history',answer='/api/b07/owner-answer';
async function organization(owner,name){
 const id=randomUUID();
 await admin.query("INSERT INTO scc.\"Garage\"(id,kind,name,\"createdById\",\"updatedAt\") VALUES($1,'ORGANIZATION',$2,$3,now())",[id,name,owner]);
 await admin.query("INSERT INTO scc.\"FleetOrganization\"(id,\"garageId\",\"displayName\",status,\"updatedAt\") VALUES(gen_random_uuid(),$1,$2,'ACTIVE',now())",[id,name]);
 await admin.query("INSERT INTO scc.\"FleetMembership\"(id,\"garageId\",\"userId\",role,\"joinedAt\",\"grantedById\",\"updatedAt\") VALUES(gen_random_uuid(),$1,$2,'OWNER',now(),$2,now())",[id,owner]);
 return id;
}
const evidence=[];
try {
 const db=await admin.query("SELECT current_database() db,inet_server_addr()::text addr,(SELECT count(*) FROM scc.\"TelemetryObservation\")::int n,current_setting('server_version') version");
 assert.deepEqual([db.rows[0].db,db.rows[0].addr,db.rows[0].n],['scc','127.0.0.1/32',0]);
 const owner=await makeIdentity('owner'), outsider=await makeIdentity('outsider');
 const garage=await organization(owner,'B09 isolated company');await organization(outsider,'B09 isolated other company');
 const policy=randomUUID();
 await admin.query("INSERT INTO scc.\"TrackingPolicyRevision\"(id,\"garageId\",revision,\"timeZone\",\"retentionSeconds\",\"maxDelaySeconds\",\"movingIntervalSeconds\",\"stationaryIntervalSeconds\",\"effectiveFrom\",\"createdById\") VALUES($1,$2,1,'Asia/Bangkok',3600,60,300,300,now()-interval '1 hour',$3)",[policy,garage,owner]);
 const post=await serve({b01:createB01Store(sql),b02:createB02Store(sql),b03:createB03Store(sql),b07:createB07Store(sql)});
 const closed=await serve({});
 for(let n=0;n<8;n++){
  const label='driver'+n, driver=await makeIdentity(label);
  const [vehicle,period,member,assignment,sessionId]=Array.from({length:5},randomUUID);
  await admin.query('INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES($1,$2,now())',[vehicle,garage]);
  await admin.query("INSERT INTO scc.\"VehicleOwnershipPeriod\"(id,\"vehicleId\",\"garageId\",\"startedAt\",\"updatedAt\") VALUES($1,$2,$3,now()-interval '1 day',now())",[period,vehicle,garage]);
  await admin.query("INSERT INTO scc.\"FleetMembership\"(id,\"garageId\",\"userId\",role,\"joinedAt\",\"grantedById\",\"updatedAt\") VALUES($1,$2,$3,'DRIVER',now(),$4,now())",[member,garage,driver,owner]);
  await admin.query("INSERT INTO scc.\"FleetDriverAssignment\"(id,\"membershipId\",\"garageId\",\"userId\",\"vehicleId\",\"periodId\",\"assignedById\",\"startsAt\",\"ownedPeriodGarageId\",\"updatedAt\") VALUES($1,$2,$3,$4,$5,$6,$7,now()-interval '1 day',$3,now())",
   [assignment,member,garage,driver,vehicle,period,owner]);
  const pair=ok(await post(android('issue'),'owner',{assignmentId:assignment}));
  const secret=randomBytes(32).toString('base64url'),source=pair.sourceId;
  const deviceDigest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',source,assignment,secret])).digest('hex');
  ok(await post(android('redeem'),label,{ticket:pair.enrollmentTicket,deviceDigest,acceptWorkLocationConsent:true}));
  await admin.query("INSERT INTO scc.\"TrackingWorkWindow\"(id,\"policyId\",\"garageId\",\"driverAssignmentId\",\"vehicleId\",\"periodId\",\"userId\",\"startsAt\",\"endsAt\") VALUES(gen_random_uuid(),$1,$2,$3,$4,$5,$6,now()-interval '5 minutes',now()+interval '5 minutes')",
   [policy,garage,assignment,vehicle,period,driver]);
  const auth=['b01d',source,assignment,secret].join('.');
  assert.equal(ok(await post(android('start'),auth,{sessionId,permission:true,consent:true,controlRevision:1})).intervalSeconds,300);
  evidence.push({assignment,vehicle,sessionId,label,auth,eventId:randomUUID()});
 }
 const occurredAt=new Date().toISOString();
 const fix={latitude:0.5,longitude:0.7,accuracyMeters:8};
 const ingestBody=(e)=>({sessionId:e.sessionId,eventId:e.eventId,occurredAt,...fix});
 const burst=performance.now();
 const pairs=await Promise.all(evidence.map(e=>Promise.all([post(android('ingest'),e.auth,ingestBody(e)),post(android('ingest'),e.auth,ingestBody(e))])));
 const wall=performance.now()-burst;
 const times=pairs.flat().map(x=>x.ms).sort((x,y)=>x-y),receiptIds=new Set();
 for(const p of pairs){
  const [one,two]=p.map(ok);assert.equal(one.receiptId,two.receiptId);assert.deepEqual([one.replayed,two.replayed].sort(),[false,true]);receiptIds.add(one.receiptId);
 }
 assert.equal(receiptIds.size,8);
 const count=async()=>Number((await admin.query('SELECT count(*) FROM scc."TelemetryObservation"')).rows[0].count);
 assert.equal(await count(),8);
 const range=()=>({from:new Date(Date.now()-600000).toISOString(),to:new Date(Date.now()+1000).toISOString()});
 const first=evidence[0];
 for(const e of evidence){
  const v=ok(await post(visibility,'owner',{assignmentId:e.assignment}));assert.equal(v.state,'current');
  assert.equal(v.source,'personal_phone');assert.equal(v.lastSeen.latitude,fix.latitude);
  const rows=ok(await post(history,'owner',{assignmentId:e.assignment,...range()}));assert.equal(rows.points.length,1);
  assert.equal(rows.points[0].occurredAtMs,Date.parse(occurredAt));assert.equal(rows.source,'personal_phone');
  const a=ok(await post(answer,'owner',{assignmentId:e.assignment}));assert.equal(a.visibility,'current');
  assert.equal(a.operational,'unknown','no approved route is not normal');assert.equal('lastSeen' in a,false);
 }
 assert.equal((await post(visibility,'outsider',{assignmentId:first.assignment})).status,403);
 assert.equal((await post(history,first.label,{assignmentId:first.assignment,...range()})).status,403);
 assert.equal((await post(answer,'outsider',{assignmentId:first.assignment})).status,403);
 assert.equal((await closed(answer,'owner',{assignmentId:first.assignment})).status,404);
 assert.equal((await post(android('ingest'),first.auth,{...ingestBody(first),latitude:0.6})).status,409);
 const next=()=>({...ingestBody(first),eventId:randomUUID(),occurredAt:new Date().toISOString()});
 ok(await post(android('stop'),first.auth,{sessionId:first.sessionId,controlRevision:2}));
 assert.equal((await post(android('ingest'),first.auth,next())).status,403);
 const stopped=ok(await post(visibility,'owner',{assignmentId:first.assignment}));
 assert.equal(stopped.state,'inactive');assert.equal('lastSeen' in stopped,false);
 assert.equal(ok(await post(answer,'owner',{assignmentId:first.assignment})).operational,'intentionally_inactive');
 assert.equal(ok(await post(history,'owner',{assignmentId:first.assignment,...range()})).points.length,1);
 ok(await post(android('withdraw'),first.auth,{sessionId:first.sessionId,controlRevision:3}));
 assert.equal(ok(await post(history,'owner',{assignmentId:first.assignment,...range()})).points.length,0);
 assert.equal(ok(await post(answer,'owner',{assignmentId:first.assignment})).operational,'unknown');
 assert.equal((await post(android('ingest'),first.auth,next())).status,403);
 assert.equal(await count(),8);
 await assert.rejects(app.query('SELECT "latitude" FROM scc."TelemetryObservation"'),{code:'42501'});
 const p50=times[Math.ceil(times.length*.5)-1],p95=times[Math.ceil(times.length*.95)-1];
 console.log('B09_PROTECTED_INGRESS_RECEIPT '+JSON.stringify({syntheticStreams:8,requests:16,committed:8,replayed:8,
   readBackStreams:8,postStopDenied:true,withdrawalHidesHistory:true,otherScopeDenied:true,
   wallMs:Math.round(wall),p50Ms:Math.round(p50),p95Ms:Math.round(p95),pg:db.rows[0].version}));
}finally{
 for(const s of servers){s.close();s.closeAllConnections();await once(s,'close');}
 await Promise.all([admin.end(),app.end()]);
}
