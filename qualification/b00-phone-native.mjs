// B00 disposable synthetic fixture. Never merge or deploy.
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {randomUUID,randomBytes,timingSafeEqual} from 'node:crypto';
import {createServer} from 'node:http';
import {resolve} from 'node:path';
const require=createRequire(resolve('apps/api/package.json'));
const {Pool}=require('pg');
assert.ok(process.env.PGPASSWORD);
const pool=new Pool({host:'127.0.0.1',port:55432,user:'scc',database:'scc',password:process.env.PGPASSWORD,ssl:false,max:8});
const tokens=new Map();let server;
const query=(sql,params=[])=>pool.query(sql,params);
async function seed(name){
 const [u,d,g,v,p,fm,fa,co,pol,ms,mc,mb,win,sess]=Array.from({length:14},()=>randomUUID());
 const c=await pool.connect();
 try{
  await c.query('BEGIN');
  const exec=(sql,params)=>c.query(sql,params);
  const {rows:[{t}]}=await exec("SELECT date_trunc('milliseconds',clock_timestamp()) AS t",[]);
  await exec('INSERT INTO scc."AppUser"(id,"updatedAt") VALUES($1,$3),($2,$3)',[u,d,t]);
  await exec('INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES($1,\'ORGANIZATION\',$2,$3,$4)',[g,'B00 synthetic '+name,u,t]);
  await exec('INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),$1,$2,\'ACTIVE\',$3)',[g,'B00 synthetic '+name,t]);
  await exec('INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES($1,$2,$3)',[v,g,t]);
  await exec('INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES($1,$2,$3,$4::timestamptz-interval \'1 day\',$4)',[p,v,g,t]);
  await exec('INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES($1,$2,$3,\'DRIVER\',$5::timestamptz-interval \'1 day\',$4,$5)',[fm,g,d,u,t]);
  await exec('INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt") VALUES($1,$2,$3,$4,$5,$6,$7,$8::timestamptz-interval \'1 day\',$3,$8)',[fa,fm,g,d,v,p,u,t]);
  await exec('INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES($1,$2,\'PHASE2_LOCATION_WORK_TIME\',\'fixture-only\',$3::timestamptz-interval \'1 hour\',$3)',[co,d,t]);
  await exec('INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById") VALUES($1,$2,1,\'Asia/Bangkok\',3600,900,300,300,$3::timestamptz-interval \'1 hour\',$4)',[pol,g,t,u]);
  await exec('INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","hardwareApprovalId","enrolledById","enrolledAt") VALUES($1,$2,\'PERSONAL_PHONE\',NULL,$3,$4::timestamptz-interval \'1 hour\')',[ms,g,d,t]);
  await exec('INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil") VALUES($1,$2,$3,\'PERSONAL_PHONE\',$4,$5::timestamptz-interval \'1 hour\',$5::timestamptz+interval \'1 hour\')',[mc,ms,g,'fixture-'+randomUUID(),t]);
  await exec('INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES($1,$2,$3,\'PERSONAL_PHONE\',$4,$5,$3,$6,$7::timestamptz-interval \'1 hour\')',[mb,ms,g,v,p,u,t]);
  await exec('INSERT INTO scc."TrackingWorkWindow"(id,"policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt") VALUES($1,$2,$3,$4,$5,$6,$7,$8::timestamptz-interval \'30 minutes\',$8::timestamptz+interval \'30 minutes\')',[win,pol,g,fa,v,p,d,t]);
  await exec('INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","consentId","permissionGrantedAt","startsAt","endsAt") VALUES($1,$2,$3,$4,\'PERSONAL_PHONE\',$5,$6,$7,$8,$9,$10,$11::timestamptz-interval \'1 hour\',$11::timestamptz-interval \'20 minutes\',$11::timestamptz+interval \'20 minutes\')',[sess,mb,ms,g,v,p,win,fa,d,co,t]);
  await c.query('COMMIT');
  const token=randomBytes(32).toString('hex');const principal={sess,mc,ms,g,v,p,co,t,token};tokens.set(token,principal);return principal;
 }catch(e){await c.query('ROLLBACK');throw e}finally{c.release()}
}
function authenticate(h){
 if(typeof h!=='string'||!/^Bearer [0-9a-f]{64}$/.test(h))return null;
 const raw=Buffer.from(h.slice(7));for(const [token,p] of tokens){if(timingSafeEqual(Buffer.from(token),raw))return p}return null;
}
function event(t,changes={}){return {producerEventId:randomUUID(),occurredAt:new Date(t.getTime()-2000).toISOString(),latitude:0,longitude:0,accuracyMeters:10,...changes}}
function valid(e){return e&&typeof e==='object'&&Object.keys(e).every(k=>['producerEventId','occurredAt','latitude','longitude','accuracyMeters'].includes(k))&&typeof e.producerEventId==='string'&&/^[0-9a-f-]{36}$/.test(e.producerEventId)&&typeof e.occurredAt==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(e.occurredAt)&&Number.isFinite(Date.parse(e.occurredAt))&&[e.latitude,e.longitude,e.accuracyMeters].every(Number.isFinite)&&Math.abs(e.latitude)<=90&&Math.abs(e.longitude)<=180&&e.accuracyMeters>=0&&e.accuracyMeters<=99999999.99}
async function admit(p,e){
 if(!valid(e))return 'rejected';
 const c=await pool.connect();
 try{
  await c.query('BEGIN');
  // Lock the session and its linked consent for the tested revocation paths.
  const {rows:[s]}=await c.query('SELECT m.*, w."policyId", pol."retentionSeconds", c.id AS credential FROM scc."MobileTrackingSession" m JOIN scc."TrackingWorkWindow" w ON w.id=m."windowId" JOIN scc."TrackingPolicyRevision" pol ON pol.id=w."policyId" JOIN scc."TelemetryCredential" c ON c."sourceId"=m."sourceId" JOIN scc."Consent" co ON co.id=m."consentId" WHERE m.id=$1 AND c.id=$2 FOR UPDATE OF m,co',[p.sess,p.mc]);
  if(!s){await c.query('ROLLBACK');return 'rejected'}
  const values=[s.bindingId,s.sourceId,s.garageId,s.sourceKind,s.vehicleId,s.periodId,s.credential,s.id,s.policyId,e.producerEventId,e.occurredAt,s.retentionSeconds,e.latitude,e.longitude,e.accuracyMeters];
  const result=await c.query('INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","mobileSessionId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(gen_random_uuid(),$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,date_trunc(\'milliseconds\',clock_timestamp()),$11::timestamptz+make_interval(secs=>$12),$13,$14,$15) ON CONFLICT("sourceId","producerEventId") DO NOTHING RETURNING id',values);
  let status='accepted';
  if(!result.rowCount){
   // Native BEFORE INSERT trigger executes even for conflicting rows; scope is checked before dedupe.
   const {rows:[r]}=await c.query('SELECT ("mobileSessionId"=$1 AND "periodId"=$2 AND "occurredAt"=$3 AND latitude=$4::numeric(9,6) AND longitude=$5::numeric(9,6) AND "accuracyMeters"=$6::numeric(10,2) AND "expiresAt">clock_timestamp()) AS same FROM scc."TelemetryObservation" WHERE "sourceId"=$7 AND "producerEventId"=$8',[s.id,s.periodId,e.occurredAt,e.latitude,e.longitude,e.accuracyMeters,s.sourceId,e.producerEventId]);status=r?.same?'duplicate':'rejected';
  }
  await c.query('COMMIT');return status;
 }catch(e){await c.query('ROLLBACK');if(['23514','23503','22003','22P02','22007','22008'].includes(e.code))return 'rejected';throw e}finally{c.release()}
}
function reply(res,code,data){res.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data))}
async function handler(req,res){
 const p=authenticate(req.headers.authorization);
 if(!p)return reply(res,401,{error:'unauthorized'});
 if(req.method!=='POST'||req.url!=='/api/telemetry/observations/batch')return reply(res,404,{error:'not_found'});
 if(req.headers['content-type']!=='application/json')return reply(res,415,{error:'media_type'});
 let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>32768)return reply(res,413,{error:'size'})}
 let body;try{body=JSON.parse(raw)}catch{return reply(res,400,{error:'json'})}
 if(!body||body.sessionId!==p.sess)return reply(res,403,{error:'scope'});
 if(body.schemaVersion!==1||Object.keys(body).some(k=>!['schemaVersion','sessionId','events'].includes(k))||!Array.isArray(body.events)||body.events.length<1||body.events.length>20)return reply(res,400,{error:'contract'});
 const results=[];for(const e of body.events)results.push(await admit(p,e));return reply(res,200,{results});
}
try{
 const {rows:[id]}=await query("SELECT current_database() AS db,current_user AS u,current_setting('server_version') AS v,inet_server_port() AS port,inet_server_addr()::text AS host");
 assert.equal(id.db,'scc');assert.equal(id.u,'scc');assert.match(id.v,/^17\.12/);assert.equal(id.port,55432);assert.equal(id.host,'127.0.0.1/32');
 const {rows:[empty]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(empty.n,0);
 const a=await seed('A'),b=await seed('B');
 server=createServer((req,res)=>handler(req,res).catch(e=>{console.error('Unexpected fixture failure:',e.code||e.name);if(!res.headersSent)reply(res,500,{error:'internal'});else res.destroy()}));
 await new Promise((ok,fail)=>{server.once('error',fail);server.listen(0,'127.0.0.1',ok)});
 const url='http://127.0.0.1:'+server.address().port+'/api/telemetry/observations/batch';
 async function send(p,events,sessionId=p.sess,token=p.token){
  const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify({schemaVersion:1,sessionId,events})});
  return [r.status,await r.json()];
 }
 async function status(p,e){const [code,r]=await send(p,[e]);assert.equal(code,200);return r.results[0]}
 const e=event(a.t);assert.equal(await status(a,e),'accepted');assert.equal(await status(a,e),'duplicate');assert.equal(await status(a,{...e,latitude:1}),'rejected');
 assert.equal((await send(a,[event(a.t)],b.sess))[0],403);assert.equal((await send(a,[event(a.t)],a.sess,'0'.repeat(64)))[0],401);
 assert.equal(await status(a,event(a.t,{garageId:b.g})),'rejected');
 console.log('PASS loopback authenticated HTTP, native insert, exact replay, conflicting replay, tenant/session and forged identity denial');
 assert.equal(await status(a,event(a.t,{latitude:91})),'rejected');
 assert.equal(await status(a,event(a.t,{occurredAt:new Date(a.t.getTime()+3600000).toISOString()})),'rejected');
 assert.equal(await status(a,event(a.t,{occurredAt:new Date(a.t.getTime()-901000).toISOString()})),'rejected');
 const race=event(a.t);const results=await Promise.all(Array.from({length:16},()=>status(a,race)));
 assert.equal(results.filter(x=>x==='accepted').length,1);assert.equal(results.filter(x=>x==='duplicate').length,15);
 console.log('PASS native concurrent same-key: 1 accepted / 15 duplicate; invalid coordinate, future and excessive delay denied');
 const older=event(a.t,{occurredAt:new Date(a.t.getTime()-120000).toISOString()});assert.equal(await status(a,older),'accepted');
 const {rows:[latest]}=await query('SELECT "producerEventId" AS eid FROM scc."TelemetryObservation" WHERE "garageId"=$1 ORDER BY "occurredAt" DESC,id DESC LIMIT 1',[a.g]);assert.notEqual(latest.eid,older.producerEventId);
 assert.equal(await status(b,event(b.t)),'accepted');
 const lock=await pool.connect();try{
  await lock.query('BEGIN');await lock.query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=clock_timestamp() WHERE id=$1',[a.sess]);
  const waiting=status(a,event(a.t));await new Promise(ok=>setTimeout(ok,100));await lock.query('COMMIT');assert.equal(await waiting,'rejected');
 }finally{await lock.query('ROLLBACK');lock.release()}
 assert.equal(await status(a,e),'rejected');
 await query('UPDATE scc."Consent" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE id=$1',[b.co]);
 assert.equal(await status(b,event(b.t)),'rejected');
 console.log('PASS native session revoke-before-admission ordering, replay after revoke, consent revoke, late arrival ordering');
 const {rows}=await query('SELECT "garageId" AS tenant,count(*)::int AS n FROM scc."TelemetryObservation" GROUP BY "garageId"');assert.equal(rows.find(r=>r.tenant===a.g).n,3);assert.equal(rows.find(r=>r.tenant===b.g).n,1);
 const reader=await pool.connect();try{await reader.query('BEGIN');await reader.query('SET LOCAL ROLE scc_app_login');await assert.rejects(()=>reader.query('SELECT count(*) FROM scc."TelemetryObservation"'),e=>e.code==='42501')}finally{await reader.query('ROLLBACK');reader.release()}
 console.log('PASS 4 committed synthetic observations, rejected rows absent, default application raw-read denied');
 console.log('B00 NATIVE HTTP FIXTURE COMPLETE — no production writer, no hosted effects');
}finally{if(server)await new Promise(ok=>server.close(ok));tokens.clear();await pool.end()}
