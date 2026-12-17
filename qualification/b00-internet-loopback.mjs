import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {randomUUID,randomBytes,timingSafeEqual,createHash,X509Certificate} from 'node:crypto';
import {createServer,request} from 'node:https';
import {readFileSync,writeFileSync,unlinkSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {resolve} from 'node:path';
assert.equal(process.env.B00_INET_SCOPE,'ISOLATED_SYNTHETIC_ONLY');
assert.equal(process.env.RUNNER_NAME,'SmartCar');
const require=createRequire(resolve('apps/api/package.json'));
const {Pool}=require('pg');
assert.ok(process.env.PGPASSWORD);
const pool=new Pool({host:'127.0.0.1',port:55432,user:'scc',database:'scc',password:process.env.PGPASSWORD,ssl:false,max:8,options:'-c log_statement=none -c log_min_error_statement=panic -c log_error_verbosity=terse -c log_parameter_max_length=0 -c log_parameter_max_length_on_error=0 -c log_min_duration_statement=-1 -c log_duration=off -c log_min_messages=panic -c log_min_duration_sample=-1 -c log_transaction_sample_rate=0'});
const tokens=new Map();let server;
const tlsDir=mkdtempSync(join(tmpdir(),'b00-tls-'));
const certFile=join(tlsDir,'fixture.pem'),pfxFile=join(tlsDir,'fixture.p12');
const tlsPass=randomBytes(24).toString('hex');
function keytool(args){
 const x=spawnSync(join(process.env.ProgramFiles,'Android','Android Studio','jbr','bin','keytool.exe'),args,{windowsHide:true,encoding:'utf8'});
 if(x.status!==0)throw Error('Local JBR keytool failed');
}

let stopped=false,fixtureDeadline=Date.now()+120000;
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
  await exec('INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","consentId","permissionGrantedAt","startsAt","endsAt") VALUES($1,$2,$3,$4,\'PERSONAL_PHONE\',$5,$6,$7,$8,$9,$10,$11::timestamptz-interval \'1 hour\',$11::timestamptz-interval \'20 minutes\',$11::timestamptz+interval \'30 minutes\')',[sess,mb,ms,g,v,p,win,fa,d,co,t]);
  await c.query('COMMIT');
  const pairSecret=randomBytes(16);const token=createHash('sha256').update(pairSecret).digest('hex');const principal={sess,mc,ms,g,v,p,co,t,token,pairSecret};tokens.set(token,principal);return principal;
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
  if(!s||s.revokedAt||stopped||Date.now()>=fixtureDeadline){await c.query('ROLLBACK');return 'rejected'}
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
async function bodyOf(req){
 if(req.headers['content-type']!=='application/json')return null;
 let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>32768)return null}
 try{return {raw,data:JSON.parse(raw)}}catch{return null}
}

const paired=new Set(), faults=new Set(), committed=new Set();
const synthetic=e=>valid(e)&&e.latitude===12.345679&&e.longitude===45.123457&&e.accuracyMeters===3.15&&Date.now()-Date.parse(e.occurredAt)<=60000&&Date.parse(e.occurredAt)<=Date.now();
async function handler(req,res){
 if(Date.now()>=fixtureDeadline)return reply(res,403,{error:'expired'});
 const p=authenticate(req.headers.authorization);
 if(!p)return reply(res,401,{error:'unauthorized'});
 if(req.method==='GET'&&req.url==='/fixture/pair'){
   if(paired.has(p.sess))return reply(res,409,{error:'already_paired'});
   paired.add(p.sess);return reply(res,200,{session:p.sess,expires:fixtureDeadline});
 }
 if(!paired.has(p.sess))return reply(res,403,{error:'not_paired'});
 if(req.method==='POST'&&req.url==='/fixture/stop'){
   await query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",clock_timestamp()) WHERE id=$1',[p.sess]);
   return reply(res,200,{stopped:true});
 }
 if(req.method!=='POST'||req.url!=='/api/telemetry/observations/batch')return reply(res,404,{error:'not_found'});
 const parsed=await bodyOf(req);const b=parsed?.data;
 if(!b||b.sessionId!==p.sess)return reply(res,403,{error:'scope'});
 if(b.schemaVersion!==1||Object.keys(b).length!==3||!Array.isArray(b.events)||b.events.length!==1||!synthetic(b.events[0]))return reply(res,400,{error:'synthetic_contract'});
 const e=b.events[0];
 // Deliberate 503 before the first commit and lost response after commit.
 // These fault hooks are loopback qualification-only, never a deployed route.
 const key=p.sess+':'+e.producerEventId;
 if(!faults.has(key)){faults.add(key);return reply(res,503,{error:'temporary'});}
 const status=await admit(p,e);
 if(status==='rejected')return reply(res,403,{error:'admission'});
 if(status==='accepted'&&!committed.has(key)){committed.add(key);req.socket.destroy();return;}
 return reply(res,200,{eventId:e.producerEventId,status});
}
function send(port,ca,token,path,body){
 return new Promise((resolve,reject)=>{
   const headers={Accept:'application/json'};
   if(token)headers.Authorization='Bearer '+token;
   const data=body===undefined?null:JSON.stringify(body);
   if(data!==null){headers['Content-Type']='application/json';headers['Content-Length']=Buffer.byteLength(data);}
   const req=request({hostname:'127.0.0.1',port,path,method:data===null?'GET':'POST',ca,headers,timeout:4000},res=>{
     let raw='';res.on('data',x=>raw+=x);res.on('end',()=>{try{resolve({code:res.statusCode,body:JSON.parse(raw)})}catch(e){reject(e)}});res.on('error',reject);
   });req.on('timeout',()=>req.destroy(Error('timeout')));req.on('error',reject);req.end(data);
 });
}
try{
 const {rows:[id]}=await query("SELECT current_database() AS db,current_user AS u,current_setting('server_version') AS v,inet_server_port() AS port,inet_server_addr()::text AS host");
 assert.equal(id.db,'scc');assert.equal(id.u,'scc');assert.match(id.v,/^17\.12/);assert.equal(id.port,55432);assert.equal(id.host,'127.0.0.1/32');
 const {rows:[logging]}=await query("SELECT current_setting('log_statement') AS statement,current_setting('log_min_error_statement') AS errors,current_setting('log_error_verbosity') AS verbosity,current_setting('log_parameter_max_length_on_error') AS params,current_setting('log_parameter_max_length') AS ordinary,current_setting('log_min_duration_statement') AS duration,current_setting('log_duration') AS durations,current_setting('log_min_messages') AS messages,current_setting('log_min_duration_sample') AS sampled,current_setting('log_transaction_sample_rate') AS transactions,current_setting('listen_addresses') AS listen");
 assert.equal(logging.statement,'none');assert.equal(logging.errors,'panic');assert.equal(logging.verbosity,'terse');assert.equal(logging.params,'0');assert.equal(logging.ordinary,'0');assert.equal(logging.duration,'-1');assert.equal(logging.durations,'off');assert.equal(logging.messages,'panic');assert.equal(logging.sampled,'-1');assert.equal(logging.transactions,'0');assert.equal(logging.listen,'127.0.0.1');
 console.log('B00 PRIVACY PREFLIGHT PASS — isolated loopback DB and parameter/statement logging disabled for trial connections');
 const {rows:[empty]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(empty.n,0);

 const a=await seed('A'),b=await seed('B');
 keytool(['-genkeypair','-alias','fixture','-keyalg','RSA','-keysize','2048','-validity','1','-dname','CN=127.0.0.1','-ext','SAN=ip:127.0.0.1','-keystore',pfxFile,'-storetype','PKCS12','-storepass',tlsPass,'-keypass',tlsPass]);
 keytool(['-exportcert','-rfc','-alias','fixture','-keystore',pfxFile,'-storepass',tlsPass,'-file',certFile]);
 server=createServer({pfx:readFileSync(pfxFile),passphrase:tlsPass,minVersion:'TLSv1.2'},(req,res)=>handler(req,res).catch(()=>{if(!res.headersSent)reply(res,500,{error:'internal'});else res.destroy()}));
 server.requestTimeout=10000;server.headersTimeout=10000;server.setTimeout(10000,s=>s.destroy());
 await new Promise((ok,fail)=>{server.once('error',fail);server.listen(0,'127.0.0.1',ok)});
 assert.equal(server.address().address,'127.0.0.1');
 const port=server.address().port,ca=readFileSync(certFile);
 fixtureDeadline=Date.now()+60000;
 const call=(t,path,data)=>send(port,ca,t,path,data);
 const batch='/api/telemetry/observations/batch';
 const ev=event(new Date(),{latitude:12.345679,longitude:45.123457,accuracyMeters:3.15});
 const body={schemaVersion:1,sessionId:a.sess,events:[ev]};
 assert.equal((await call(null,batch,body)).code,401);
 assert.equal((await call('0'.repeat(64),batch,body)).code,401);
 assert.equal((await call(a.token,batch,body)).code,403);
 assert.equal((await call(a.token,'/fixture/pair')).body.session,a.sess);
 assert.equal((await call(a.token,'/fixture/pair')).code,409);
 assert.equal((await call(b.token,'/fixture/pair')).body.session,b.sess);
 assert.equal((await call(b.token,batch,body)).code,403);
 assert.equal((await call(a.token,batch,{...body,garageId:b.g})).code,400);
 assert.equal((await call(a.token,batch,{...body,events:[{...ev,latitude:1}]})).code,400);
 assert.equal((await call(a.token,batch,{...body,events:[{...ev,occurredAt:new Date(Date.now()-61000).toISOString()}]})).code,400);
 assert.equal((await call(a.token,batch,body)).code,503);
 const count=async()=> (await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"')).rows[0].n;
 assert.equal(await count(),0);
 await assert.rejects(call(a.token,batch,body));
 assert.equal(await count(),1);
 const r=await call(a.token,batch,body);
 assert.deepEqual(r,{code:200,body:{eventId:ev.producerEventId,status:'duplicate'}});
 assert.equal(await count(),1);
 const row=(await query('SELECT ("garageId"=$1 AND "vehicleId"=$2 AND "mobileSessionId"=$3 AND "producerEventId"=$4 AND "occurredAt"=$5 AND latitude=$6 AND longitude=$7 AND "accuracyMeters"=$8) AS exact FROM scc."TelemetryObservation"',[a.g,a.v,a.sess,ev.producerEventId,ev.occurredAt,ev.latitude,ev.longitude,ev.accuracyMeters])).rows[0];
 assert.equal(row.exact,true);
 assert.equal((await call(a.token,batch,{...body,events:[{...ev,occurredAt:new Date(Date.parse(ev.occurredAt)-1).toISOString()}]})).code,403);
 assert.equal((await call(a.token,'/fixture/stop',{})).code,200);
 assert.equal((await call(a.token,batch,body)).code,403);
 fixtureDeadline=Date.now()-1;
 assert.equal((await call(b.token,batch,{...body,sessionId:b.sess})).code,403);
 assert.equal(await count(),1);
 console.log('B00 INTERNET CONTRACT LOOPBACK PASS — TLS/auth, tenant binding, synthetic-only, stale denial, 503, lost commit response, identical retry, native row equality, conflict/revoke/expiry denial');
 }catch(e){console.error('B00 INTERNET CONTRACT FAILURE '+(e.code||e.name));process.exitCode=1;}
 finally{
   if(server)await new Promise(ok=>{server.close(ok);server.closeAllConnections()});
   tokens.clear();await pool.end();rmSync(tlsDir,{recursive:true,force:true});
 }
