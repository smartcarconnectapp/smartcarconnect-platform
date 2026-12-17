// B00 actual single-fix fixture SOURCE ONLY. Never merge or deploy.
// No workflow invokes this file without a separately approved, exact test scope.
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
assert.equal(process.env.B00_SINGLE_FIX_AUTHORITY,'OWNER_APPROVED_PERIODIC_ISOLATED_USB','Explicit separately scoped trial authority required');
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
const records=new Map();let finished=false,finishing=false,finalTotals=null,pairedAt=0;
const trace={tlsConnections:0,tlsErrors:0,requests:0,authRejected:0,batchRequests:0,firstCommit:false,duplicateWritten:false,clientAck:false};

const pkg='app.smartcarconnect.b00periodic';
let stopped=false,batchInFlight=false;

const serial=process.env.B00_DEVICE_SERIAL;
const adbPath=process.env.B00_ADB_PATH;
assert.ok(serial&&/^[A-Za-z0-9._:-]+$/.test(serial)&&adbPath,'Explicit owner-selected device required');
function adb(args,input){
 const r=spawnSync(adbPath,['-s',serial,...args],{encoding:'utf8',input,windowsHide:true,timeout:10000});
 if(r.status!==0)throw Error('ADB operation failed (no device data logged)');
 return r.stdout;
}
let reverseOwned=false,session=null,fixtureDeadline=0,paired=false,codeOwned=false;
const codeFile=process.env.B00_LOCAL_PAIR_CODE_FILE;
assert.ok(codeFile,'Owner-local code file required');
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
async function handler(req,res){
 trace.requests++;
 if(!fixtureDeadline||Date.now()>=fixtureDeadline)return reply(res,403,{error:'fixture_closed'});
 const p=authenticate(req.headers.authorization);
 if(!p){trace.authRejected++;return reply(res,401,{error:'unauthorized'});}
 if(req.method==='GET'&&req.url==='/fixture/pair'){
  if(paired||stopped||finished)return reply(res,409,{error:'already_paired'});
  paired=true;pairedAt=Date.now();fixtureDeadline=pairedAt+720000;
  console.log('B00 PERIODIC PAIR AUTHENTICATED — 12-minute bounded session');
  return reply(res,200,{session:p.sess,issuedAt:pairedAt,expires:fixtureDeadline,durationMs:720000});
 }
 if(req.method==='POST'&&req.url==='/fixture/stop'){
  stopped=true;
  await query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",clock_timestamp()) WHERE id=$1',[p.sess]);
  const diagnostic=await bodyOf(req);
  const stages=new Set(['PAIR_CODE','PAIR_HTTP','PAIR_CONTRACT','QUEUE_INIT','WAIT','GPS','SEND','RETRY','RECEIPT','ACK','FINISH']);
  const failures=new Set(['NONE','PAIR_CONTRACT','CLOCK_SKEW','PAIR_BUDGET','IOException','ConnectException','SocketTimeoutException','SSLHandshakeException','JSONException','IllegalArgumentException','IllegalStateException','SecurityException','InterruptedException','RuntimeException']);
  const stage=stages.has(diagnostic?.data?.stage)?diagnostic.data.stage:'OTHER';
  const failure=failures.has(diagnostic?.data?.failure)?diagnostic.data.failure:'OTHER';
  const stopReasons=new Set(['NONE','USER_STOP','TASK_REMOVED','SERVICE_DESTROYED']);const reason=stopReasons.has(diagnostic?.data?.stopReason)?diagnostic.data.stopReason:'OTHER';
  console.log('B00 PERIODIC STOP REVOCATION RECORDED stage='+stage+' failure='+failure+' reason='+reason);
  return reply(res,200,{stopped:true});
 }
 if(!paired||stopped||finished||finishing)return reply(res,403,{error:'not_paired_or_stopped'});
 if(req.method!=='POST')return reply(res,404,{error:'not_found'});
 const parsed=await bodyOf(req);
 if(!parsed)return reply(res,400,{error:'invalid_body'});
 const {raw,data:body}=parsed;
 if(Date.now()>=fixtureDeadline||stopped||finished||finishing)return reply(res,403,{error:'fixture_closed'});
 if(req.url==='/fixture/receipt'){
  const r=records.get(body?.eventId);
  if(!r||!r.receiptIssued||body.sessionId!==p.sess||body.nonce!==r.nonce||body.queueSize!==0||typeof body.requestScreenOn!=='boolean'||typeof body.fixScreenOn!=='boolean')return reply(res,403,{error:'receipt_mismatch'});
  if(r.acked&&(r.requestScreenOn!==body.requestScreenOn||r.fixScreenOn!==body.fixScreenOn))return reply(res,409,{error:'receipt_conflict'});
  if(!r.acked){r.acked=true;r.requestScreenOn=body.requestScreenOn;r.fixScreenOn=body.fixScreenOn;console.log('B00 PERIODIC EVENT ACK slot='+r.slot+' requestScreenOn='+r.requestScreenOn+' fixScreenOn='+r.fixScreenOn);}
  return reply(res,200,{confirmed:true});
 }
 if(req.url==='/fixture/finish'){
  const fields=['attempts','accepted','delivered','missed','skipped'];
  if(batchInFlight||!body||Object.keys(body).length!==5||!fields.every(k=>Number.isInteger(body[k])&&body[k]>=0&&body[k]<=3)||body.attempts+body.skipped!==3||body.accepted+body.missed!==body.attempts||body.delivered!==body.accepted||body.delivered!==records.size||[...records.values()].some(r=>!r.acked))return reply(res,409,{error:'incomplete_receipts'});
  finishing=true;
  await query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",clock_timestamp()) WHERE id=$1',[p.sess]);
  finalTotals=body;finished=true;
  console.log('B00 PERIODIC FINISH '+JSON.stringify(finalTotals));
  return reply(res,200,{confirmed:true});
 }
 if(req.url!=='/api/telemetry/observations/batch')return reply(res,404,{error:'not_found'});
 trace.batchRequests++;
 if(!body||body.sessionId!==p.sess)return reply(res,403,{error:'scope'});
 if(body.schemaVersion!==1||Object.keys(body).some(k=>!['schemaVersion','sessionId','events'].includes(k))||!Array.isArray(body.events)||body.events.length!==1)return reply(res,400,{error:'contract'});
 const e=body.events[0],now=Date.now();
 if(!valid(e)||now-Date.parse(e.occurredAt)>60000||Date.parse(e.occurredAt)>now||Date.parse(e.occurredAt)<pairedAt-5000)return reply(res,400,{error:'invalid_fix'});
 const prior=records.get(e.producerEventId);
 const relative=Date.parse(e.occurredAt)-pairedAt,slot=Math.floor((relative+5000)/300000);
 if(slot<0||slot>2||relative<slot*300000-5000||relative>slot*300000+65000)return reply(res,400,{error:'outside_slot'});
 if(!prior&&[...records.values()].some(r=>r.slot===slot))return reply(res,403,{error:'slot_already_used'});
 if(prior&&(prior.raw!==raw||prior.acked))return reply(res,403,{error:'conflicting_or_closed_event'});
 if(!prior&&(records.size>=3||[...records.values()].some(r=>!r.acked)))return reply(res,403,{error:'event_cap_or_pending'});
 if(batchInFlight)return reply(res,409,{error:'batch_in_flight'});
 batchInFlight=true;
 try{
  const status=await admit(p,e);
  if(status==='rejected')return reply(res,403,{error:'admission_rejected'});
  if(!prior){
   assert.equal(status,'accepted');
   const {rows:[match]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation" WHERE "producerEventId"=$1 AND latitude=$3::numeric(9,6) AND longitude=$4::numeric(9,6) AND "accuracyMeters"=$5::numeric(10,2) AND "occurredAt"=$2',[e.producerEventId,e.occurredAt,e.latitude,e.longitude,e.accuracyMeters]);
   assert.equal(match.n,1);
   const r={raw,event:e,slot,nonce:randomBytes(16).toString('hex'),acked:false,receiptIssued:false};
   records.set(e.producerEventId,r);
   console.log('B00 PERIODIC NATIVE COMMIT slot='+slot+' count='+records.size+' elapsedMs='+(Date.now()-pairedAt)+' fixAgeMs='+(Date.now()-Date.parse(e.occurredAt)));
   if(records.size===1){req.socket.destroy();return;} // one deliberate response loss
   r.receiptIssued=true;res.setHeader('X-B00-Receipt',r.nonce);
   return reply(res,200,{eventId:e.producerEventId,status});
  }
  assert.equal(status,'duplicate');prior.receiptIssued=true;res.setHeader('X-B00-Receipt',prior.nonce);
  console.log('B00 PERIODIC DUPLICATE RESPONSE');
  return reply(res,200,{eventId:e.producerEventId,status});
 }finally{batchInFlight=false;}
}

try{
 const {rows:[id]}=await query("SELECT current_database() AS db,current_user AS u,current_setting('server_version') AS v,inet_server_port() AS port,inet_server_addr()::text AS host");
 assert.equal(id.db,'scc');assert.equal(id.u,'scc');assert.match(id.v,/^17\.12/);assert.equal(id.port,55432);assert.equal(id.host,'127.0.0.1/32');
 const {rows:[logging]}=await query("SELECT current_setting('log_statement') AS statement,current_setting('log_min_error_statement') AS errors,current_setting('log_error_verbosity') AS verbosity,current_setting('log_parameter_max_length_on_error') AS params,current_setting('log_parameter_max_length') AS ordinary,current_setting('log_min_duration_statement') AS duration,current_setting('log_duration') AS durations,current_setting('log_min_messages') AS messages,current_setting('log_min_duration_sample') AS sampled,current_setting('log_transaction_sample_rate') AS transactions,current_setting('listen_addresses') AS listen");
 assert.equal(logging.statement,'none');assert.equal(logging.errors,'panic');assert.equal(logging.verbosity,'terse');assert.equal(logging.params,'0');assert.equal(logging.ordinary,'0');assert.equal(logging.duration,'-1');assert.equal(logging.durations,'off');assert.equal(logging.messages,'panic');assert.equal(logging.sampled,'-1');assert.equal(logging.transactions,'0');assert.equal(logging.listen,'127.0.0.1');
 console.log('B00 PRIVACY PREFLIGHT PASS — isolated loopback DB and parameter/statement logging disabled for trial connections');
 const {rows:[empty]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(empty.n,0);
 const a=await seed('A');session=a.sess;
 keytool(['-genkeypair','-alias','fixture','-keyalg','RSA','-keysize','2048','-validity','1','-dname','CN=localhost','-ext','SAN=dns:localhost,ip:127.0.0.1','-keystore',pfxFile,'-storetype','PKCS12','-storepass',tlsPass,'-keypass',tlsPass]);
 keytool(['-exportcert','-rfc','-alias','fixture','-keystore',pfxFile,'-storepass',tlsPass,'-file',certFile]);
 server=createServer({pfx:readFileSync(pfxFile),passphrase:tlsPass,minVersion:'TLSv1.2'},(req,res)=>handler(req,res).catch(e=>{console.error('Fixture error:',e.code||e.name);if(!res.headersSent)reply(res,500,{error:'internal'});else res.destroy()}));
 server.requestTimeout=10000;server.headersTimeout=10000;server.setTimeout(10000,socket=>socket.destroy());
 server.on('secureConnection',()=>{trace.tlsConnections++});
 server.on('tlsClientError',()=>{trace.tlsErrors++});
 await new Promise((ok,fail)=>{server.once('error',fail);server.listen(0,'127.0.0.1',ok)});
 assert.equal(adb(['get-state']).trim(),'device');
 assert.ok(!adb(['reverse','--list']).includes('tcp:55433'),'Existing reverse mapping: do not overwrite');
 assert.ok(adb(['shell','pm','path',pkg]).trim().startsWith('package:'),'Pairing test app must be installed');
 adb(['reverse','tcp:55433','tcp:'+server.address().port]);reverseOwned=true;
 const expires=Date.now()+600000;fixtureDeadline=expires;
 const fingerprint=createHash('sha256').update(new X509Certificate(readFileSync(certFile)).raw).digest().subarray(0,16);
 const pairCode=Buffer.concat([a.pairSecret,fingerprint]).toString('base64url');
 writeFileSync(codeFile,pairCode+'\n',{flag:'wx',encoding:'utf8',mode:0o600});codeOwned=true;
 console.log('PERIODIC ISOLATED FIXTURE READY — local code file written, expires at '+new Date(expires).toISOString());
 console.log('OPEN DIRECTLY ON OWNER WINDOWS: '+codeFile+' (not Explorer search; never share code). Enter code and tap Start within 10 minutes.');
 while(Date.now()<fixtureDeadline&&!finished&&!stopped)await new Promise(ok=>setTimeout(ok,200));
 console.log('B00 PERIODIC SUMMARY '+JSON.stringify({tlsConnections:trace.tlsConnections,tlsErrors:trace.tlsErrors,requests:trace.requests,authRejected:trace.authRejected,batchRequests:trace.batchRequests,stored:records.size,acked:[...records.values()].filter(r=>r.acked).length,finished,stopped}));
 assert.ok(finished&&finalTotals,'Periodic session ended without final receipt');
 const {rows:[total]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(total.n,records.size);
 const first=records.values().next().value;
 if(first){assert.ok(Date.now()<fixtureDeadline,'Post-revoke check must be within prior deadline');assert.equal(await admit(a,first.event),'rejected');}
 const {rows:[after]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(after.n,records.size);
 session=null;
 assert.equal(records.size,3,'Not all three scheduled fixes delivered');
 assert.equal(new Set([...records.values()].map(r=>r.slot)).size,3);
 assert.equal(finalTotals.delivered,3);assert.equal(finalTotals.missed,0);assert.equal(finalTotals.skipped,0);
 console.log('PASS periodic three unique native rows, per-event value equality, retry dedupe, all ACKs, revocation denial');
 const off=[...records.values()].filter(r=>r.slot>0&&r.requestScreenOn===false&&r.fixScreenOn===false).length;
 console.log('B00 SCREEN-OFF VERIFIED LATER SLOTS='+off+'/2');
 assert.ok(off>=1,'No later screen-off request and accepted fix observed');

 }catch(e){throw Error('Periodic fixture failed; stage logs only ('+(e.code||e.name)+')');}finally{
 let cleanupError=null;
 try{if(codeOwned){unlinkSync(codeFile);console.log('B00 LOCAL PAIR CODE REMOVED');}}catch(e){cleanupError=e}
 try{if(session)await query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",clock_timestamp()) WHERE id=$1',[session]);}catch(e){cleanupError=e}
 // Stop admission and close idle sockets; allow the acknowledgement response to drain before removing USB routing.
 try{if(server){await new Promise(ok=>{const timer=setTimeout(()=>server.closeAllConnections(),5000);server.close(()=>{clearTimeout(timer);ok()});server.closeIdleConnections()});}}catch(e){cleanupError=e}
 try{if(reverseOwned){adb(['reverse','--remove','tcp:55433']);assert.ok(!adb(['reverse','--list']).includes('tcp:55433'));console.log('B00 OWNED USB REVERSE CLEANUP COMPLETE');}}catch(e){cleanupError=e}
 try{tokens.clear();records.clear();await pool.end();}finally{rmSync(tlsDir,{recursive:true,force:true})}
 if(cleanupError)throw Error('Fixture cleanup uncertain — inspect local device configuration/reverse and DB cleanup');
}
