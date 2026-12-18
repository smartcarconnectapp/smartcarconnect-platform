import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {randomUUID,randomBytes,timingSafeEqual,createHash,X509Certificate,createHmac,createCipheriv,createDecipheriv} from 'node:crypto';
import {createServer} from 'node:http';
import {createServer as tcpServer} from 'node:net';
import {lookup,resolve4,resolve6} from 'node:dns/promises';
import {readFileSync,writeFileSync,unlinkSync} from 'node:fs';
import {spawn,spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {resolve} from 'node:path';
const loopbackOnly=process.env.B00_GPS_LOOPBACK_ONLY==='1';
assert.equal(process.env.B00_INET_SCOPE,loopbackOnly?'TEST_ENCRYPTED_LOOPBACK_ONLY':'OWNER_APPROVED_ENCRYPTED_FIELD_GPS');
assert.equal(process.env.RUNNER_NAME,'SmartCar');
const require=createRequire(resolve('apps/api/package.json'));
const {Pool}=require('pg');
assert.ok(process.env.PGPASSWORD);
const pool=new Pool({host:'127.0.0.1',port:55432,user:'scc',database:'scc',password:process.env.PGPASSWORD,ssl:false,max:8,options:'-c log_statement=none -c log_min_error_statement=panic -c log_error_verbosity=terse -c log_parameter_max_length=0 -c log_parameter_max_length_on_error=0 -c log_min_duration_statement=-1 -c log_duration=off -c log_min_messages=panic -c log_min_duration_sample=-1 -c log_transaction_sample_rate=0'});

const prefix='SCC B00 GPS v1 ';
const derive=(master,purpose)=>createHmac('sha256',master).update(prefix+purpose,'utf8').digest();
function sealed(key,direction,path,clear,iv=randomBytes(12)){
 assert.equal(iv.length,12);const c=createCipheriv('aes-256-gcm',key,iv);
 c.setAAD(Buffer.from(prefix+direction+' '+path));
 return iv.toString('hex')+'.'+Buffer.concat([c.update(clear,'utf8'),c.final(),c.getAuthTag()]).toString('hex');
}
function opened(key,direction,path,value){
 if(typeof value!=='string'||!/^([0-9a-f]{24})\.([0-9a-f]{32,8192})$/.test(value)||value.length%2!==1)throw Error('envelope');
 const iv=Buffer.from(value.slice(0,24),'hex'),data=Buffer.from(value.slice(25),'hex');
 const c=createDecipheriv('aes-256-gcm',key,iv,{authTagLength:16});c.setAAD(Buffer.from(prefix+direction+' '+path));
 c.setAuthTag(data.subarray(-16));return Buffer.concat([c.update(data.subarray(0,-16)),c.final()]).toString('utf8');
}
function cryptoPreflight(){
 const fixture=Buffer.alloc(32),iv=Buffer.from('000102030405060708090a0b','hex'),send=derive(fixture,'c2s'),receive=derive(fixture,'s2c');
 try{
  assert.equal(derive(fixture,'bearer').toString('hex'),'4be220b2589f0fe40062387d293e0e7a49a96874f1be2f1957a8d5c4cb22af87');
  const request='000102030405060708090a0b.9878728766465fa6c14838fb588132c6b5e4cd6de05126d6';
  assert.equal(opened(send,'c2s','/fixture/pair',request),'B00-test');
  assert.equal(sealed(receive,'s2c','/fixture/receipt','B00-test',iv),'000102030405060708090a0b.f3be2d9cc9ee9cd8e6929b8cb4a93b8b73151d7c03047f23');
  assert.throws(()=>opened(send,'c2s','/fixture/receipt',request));
  assert.throws(()=>opened(receive,'c2s','/fixture/pair',request));
  assert.throws(()=>opened(send,'c2s','/fixture/pair',request.slice(0,-1)+'7'));
 }finally{send.fill(0);receive.fill(0);}
}
const tokens=new Map();let server,child,codeOwned=false,principal=null,stage='LOCAL_PREFLIGHT';
let stopped=false,fixtureDeadline=0,paired=false,done=false,busy=false,bodyRaw=null,ev=null,attempts=0,commits=0,receiptIssued=false,nonce=randomBytes(16).toString('hex');
const RUNNER_SHIFT_BUDGET=18000000,SETUP_BUDGET=1200000; // isolated Windows runner only, not product shift policy
const completed=[];const records=new Map();let provisionServer=null,adb=null,serial=null,reverseOwned=false;let slotAttempts=0,pairAt=0;const period=loopbackOnly?200:300000,slotWindow=loopbackOnly?60000:60000;
const edgeChallenge=randomBytes(16).toString('hex');
const codeFile=process.env.B00_INET_CODEFILE,exe=process.env.B00_CLOUDFLARED;
if(!loopbackOnly)assert.ok(exe);
const query=(sql,params=[])=>pool.query(sql,params);
async function seed(name){
 const [u,d,g,v,p,fm,fa,co,pol,ms,mc,mb,win,sess]=Array.from({length:14},()=>randomUUID());
 const c=await pool.connect();
 try{
  await c.query('BEGIN');
  const exec=(sql,params)=>c.query(sql,params);
  const {rows:[{t}]}=await exec("SELECT date_trunc('milliseconds',clock_timestamp()) AS t",[]);
  await exec('INSERT INTO scc."AppUser"(id,"updatedAt") VALUES($1,$3),($2,$3)',[u,d,t]);
  await exec('INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES($1,\'ORGANIZATION\',$2,$3,$4)',[g,'B00 isolated owner trial '+name,u,t]);
  await exec('INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),$1,$2,\'ACTIVE\',$3)',[g,'B00 isolated owner trial '+name,t]);
  await exec('INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES($1,$2,$3)',[v,g,t]);
  await exec('INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES($1,$2,$3,$4::timestamptz-interval \'1 day\',$4)',[p,v,g,t]);
  await exec('INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES($1,$2,$3,\'DRIVER\',$5::timestamptz-interval \'1 day\',$4,$5)',[fm,g,d,u,t]);
  await exec('INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt") VALUES($1,$2,$3,$4,$5,$6,$7,$8::timestamptz-interval \'1 day\',$3,$8)',[fa,fm,g,d,v,p,u,t]);
  await exec('INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES($1,$2,\'PHASE2_LOCATION_WORK_TIME\',\'fixture-only\',$3::timestamptz-interval \'1 hour\',$3)',[co,d,t]);
  await exec('INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById") VALUES($1,$2,1,\'Asia/Bangkok\',21600,900,300,300,$3::timestamptz-interval \'1 hour\',$4)',[pol,g,t,u]);
  await exec('INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","hardwareApprovalId","enrolledById","enrolledAt") VALUES($1,$2,\'PERSONAL_PHONE\',NULL,$3,$4::timestamptz-interval \'1 hour\')',[ms,g,d,t]);
  await exec('INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil") VALUES($1,$2,$3,\'PERSONAL_PHONE\',$4,$5::timestamptz-interval \'1 hour\',$5::timestamptz+interval \'6 hours\')',[mc,ms,g,'fixture-'+randomUUID(),t]);
  await exec('INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES($1,$2,$3,\'PERSONAL_PHONE\',$4,$5,$3,$6,$7::timestamptz-interval \'1 hour\')',[mb,ms,g,v,p,u,t]);
  await exec('INSERT INTO scc."TrackingWorkWindow"(id,"policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt") VALUES($1,$2,$3,$4,$5,$6,$7,$8::timestamptz-interval \'30 minutes\',$8::timestamptz+interval \'6 hours\')',[win,pol,g,fa,v,p,d,t]);

  await c.query('COMMIT');
  const pairSecret=randomBytes(32);const token=derive(pairSecret,'bearer').toString('hex');const principal={mc,ms,g,v,p,co,t,mb,win,fa,d,active:null,work:new Map(),token,pairSecret,c2s:derive(pairSecret,'c2s'),s2c:derive(pairSecret,'s2c')};tokens.set(token,principal);return principal;
 }catch(e){await c.query('ROLLBACK');throw e}finally{c.release()}
}
const validRequest=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
async function openWork(p,requestId){
 const prior=p.work.get(requestId);
 if(prior)return prior.closed?null:prior;
 const c=await pool.connect();try{
  await c.query('BEGIN');
  if(p.active)await c.query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",date_trunc(\'milliseconds\',clock_timestamp())) WHERE id=$1',[p.active.sess]);
  const sess=randomUUID();
  const {rows:[r]}=await c.query('INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","consentId","permissionGrantedAt","startsAt","endsAt") VALUES($1,$2,$3,$4,\'PERSONAL_PHONE\',$5,$6,$7,$8,$9,$10,date_trunc(\'milliseconds\',clock_timestamp()),date_trunc(\'milliseconds\',clock_timestamp()),$11) RETURNING "startsAt"',[sess,p.mb,p.ms,p.g,p.v,p.p,p.win,p.fa,p.d,p.co,new Date(fixtureDeadline)]);
  await c.query('COMMIT');
  if(p.active){p.active.closed=true;for(const rec of records.values())if(rec.session===p.active.sess&&rec.committed&&!rec.confirmed)rec.interrupted=true;}
  const work={requestId,sess,startAt:r.startsAt.getTime(),closed:false};p.work.set(requestId,work);p.active=work;paired=true;console.log('B00 WORK START '+[...p.work.values()].filter(w=>w.sess).length);return work;
 }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
}
async function closeWork(p,requestId){
 let work=p.work.get(requestId);
 if(!work){p.work.set(requestId,{requestId,closed:true,sess:null});return {stopped:true,committed:0,lastCommittedAt:0};}
 if(!work.closed){
  await query('UPDATE scc."MobileTrackingSession" SET "revokedAt"=COALESCE("revokedAt",date_trunc(\'milliseconds\',clock_timestamp())) WHERE id=$1',[work.sess]);work.closed=true;
  if(p.active===work)p.active=null;
  for(const rec of records.values())if(rec.session===work.sess&&rec.committed&&!rec.confirmed)rec.interrupted=true;
  console.log('B00 WORK STOP; enrollment retained for explicit restart');
 }
 const rows=[...records.values()].filter(r=>r.session===work.sess&&r.committed);
 if(work.sess){
  const {rows:[n]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation" WHERE "mobileSessionId"=$1',[work.sess]);assert.equal(n.n,rows.length);
  for(const {event:e} of rows){
   const {rows:[exact]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation" WHERE "mobileSessionId"=$1 AND "producerEventId"=$2 AND "occurredAt"=$3 AND latitude=$4 AND longitude=$5 AND "accuracyMeters"=$6',[work.sess,e.producerEventId,e.occurredAt,e.latitude,e.longitude,e.accuracyMeters]);assert.equal(exact.n,1);
   assert.equal(await admit({...p,sess:work.sess},e),'rejected');
  }
  console.log('B00 WORK STOP NATIVE VERIFIED rows='+rows.length+' handsetProofs='+rows.filter(r=>r.confirmed).length+' interrupted='+rows.filter(r=>r.interrupted).length);
 }
 return {stopped:true,committed:rows.length,lastCommittedAt:rows.reduce((m,r)=>Math.max(m,Date.parse(r.event.occurredAt)),0),proofs:rows.filter(r=>r.confirmed).length};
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
 let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>10000)return null}
 try{return {raw,data:JSON.parse(raw)}}catch{return null}
}


const fresh=e=>valid(e)&&Object.keys(e).length===5&&Date.now()-Date.parse(e.occurredAt)<=60000&&Date.parse(e.occurredAt)<=Date.now();
function replyProtected(res,p,path,value){reply(res,200,{sealed:sealed(p.s2c,'s2c',path,JSON.stringify(value))});}
async function protectedBody(req,p){
 const wire=await bodyOf(req);
 if(!wire?.data||Object.keys(wire.data).length!==1)return null;
 try{const clear=opened(p.c2s,'c2s',req.url,wire.data.sealed);if(clear.length>4096)return null;return {raw:clear,data:JSON.parse(clear)};}catch{return null;}
}
let requests=0;
async function handler(req,res){
 if(Date.now()>=fixtureDeadline||stopped||done)return reply(res,403,{error:'closed'});
 if(!authenticate(req.headers.authorization))return reply(res,401,req.method==='GET'&&req.url==='/fixture/pair'?{error:'unauthorized',edgeChallenge}:{error:'unauthorized'});
 if(busy)return reply(res,429,{error:'bounded'});
 const p=authenticate(req.headers.authorization);

 busy=true;
 try{
  if(req.method!=='POST'||!['/fixture/pair','/fixture/stop','/fixture/receipt','/api/telemetry/observations/batch'].includes(req.url))return reply(res,404,{error:'route'});
  const parsed=await protectedBody(req,p),b=parsed?.data;
  if(!b||typeof b!=='object'||Array.isArray(b))return reply(res,403,{error:'encrypted_contract'});
  if(stopped||done||Date.now()>=fixtureDeadline)return reply(res,403,{error:'closed'});
  if(req.url==='/fixture/pair'){
   if(Object.keys(b).length!==2||b.intent!=='owner-field-work'||!validRequest(b.requestId))return reply(res,403,{error:'pair'});
   const work=await openWork(p,b.requestId);if(!work)return reply(res,403,{error:'retired_work'});
   return replyProtected(res,p,req.url,{session:work.sess,expires:fixtureDeadline,startAt:work.startAt,serverTime:Date.now(),periodMs:period});
  }
  if(req.url==='/fixture/stop'){
   if(Object.keys(b).length!==1||!validRequest(b.requestId))return reply(res,403,{error:'stop'});
   return replyProtected(res,p,req.url,await closeWork(p,b.requestId));
  }
  const work=p.active;
  if(!work||work.closed||b.sessionId!==work.sess)return reply(res,403,{error:'scope'});
  if(req.url==='/fixture/receipt'){
   const rec=records.get(b.eventId);
   if(!rec||rec.session!==work.sess||!rec.committed||Object.keys(b).length!==7||b.nonce!==rec.nonce||b.queueSize!==0||b.cellular!==true||typeof b.requestScreenOn!=='boolean'||typeof b.fixScreenOn!=='boolean')return reply(res,403,{error:'receipt'});
   if(!rec.confirmed){rec.confirmed=true;completed.push({event:rec.event,requestScreenOn:b.requestScreenOn,fixScreenOn:b.fixScreenOn,attempts:rec.attempts});console.log('B00 FIELD RECEIPT '+completed.length+' screen request/fix='+b.requestScreenOn+'/'+b.fixScreenOn);}
   return replyProtected(res,p,req.url,{confirmed:true,count:completed.length});
  }
  if(req.url!=='/api/telemetry/observations/batch')return reply(res,404,{error:'route'});
  if(b.schemaVersion!==1||Object.keys(b).length!==3||!Array.isArray(b.events)||b.events.length!==1||!fresh(b.events[0]))return reply(res,400,{error:'fresh_contract'});
  const e=b.events[0], id=e.producerEventId, delta=Date.parse(e.occurredAt)-work.startAt,slot=loopbackOnly?records.size:Math.floor((delta+5000)/period);
  if(!loopbackOnly&&(slot<0||Date.parse(e.occurredAt)>=fixtureDeadline||delta-slot*period>=slotWindow+5000))return reply(res,403,{error:'slot_time'});
  let rec=records.get(id);
  if(rec){
   if(rec.session!==work.sess||rec.raw!==parsed.raw)return reply(res,403,{error:'conflict'});
  }else{
   if(!loopbackOnly&&[...records.values()].some(r=>r.session===work.sess&&r.slot===slot))return reply(res,403,{error:'slot_replay'});
   rec={session:work.sess,raw:parsed.raw,event:e,nonce:randomBytes(16).toString('hex'),slot,attempts:0,confirmed:false,committed:false};records.set(id,rec);
  }
  attempts++;rec.attempts++;
  const status=await admit({...p,sess:work.sess},e);
  if(status==='rejected')return reply(res,403,{error:'admission'});
  if(status==='accepted'){rec.committed=true;commits++;console.log('B00 FIELD NATIVE COMMIT '+commits);}
  if(status==='accepted'||status==='duplicate')return replyProtected(res,p,req.url,{eventId:id,status,nonce:rec.nonce});
  return reply(res,500,{error:'internal'});
 }finally{busy=false;}
}
try{
 cryptoPreflight();console.log('B00 AES-256-GCM INTEROPERABILITY / DIRECTION / PATH / TAG PREFLIGHT PASS');
 const {rows:[id]}=await query("SELECT current_database() AS db,current_user AS u,current_setting('server_version') AS v,inet_server_port() AS port,inet_server_addr()::text AS host");
 assert.equal(id.db,'scc');assert.equal(id.u,'scc');assert.match(id.v,/^17\.12/);assert.equal(id.port,55432);assert.equal(id.host,'127.0.0.1/32');
 const {rows:[logging]}=await query("SELECT current_setting('log_statement') AS statement,current_setting('log_min_error_statement') AS errors,current_setting('log_error_verbosity') AS verbosity,current_setting('log_parameter_max_length_on_error') AS params,current_setting('log_parameter_max_length') AS ordinary,current_setting('log_min_duration_statement') AS duration,current_setting('log_duration') AS durations,current_setting('log_min_messages') AS messages,current_setting('log_min_duration_sample') AS sampled,current_setting('log_transaction_sample_rate') AS transactions,current_setting('listen_addresses') AS listen");
 assert.equal(logging.statement,'none');assert.equal(logging.errors,'panic');assert.equal(logging.verbosity,'terse');assert.equal(logging.params,'0');assert.equal(logging.ordinary,'0');assert.equal(logging.duration,'-1');assert.equal(logging.durations,'off');assert.equal(logging.messages,'panic');assert.equal(logging.sampled,'-1');assert.equal(logging.transactions,'0');assert.equal(logging.listen,'127.0.0.1');
 console.log('B00 PRIVACY PREFLIGHT PASS — isolated loopback DB and parameter/statement logging disabled for trial connections');
 const {rows:[empty]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(empty.n,0);


 const a=await seed('A');principal=a;
 fixtureDeadline=Date.now()+RUNNER_SHIFT_BUDGET+SETUP_BUDGET;
 server=createServer({maxHeaderSize:4096,requestTimeout:10000,headersTimeout:10000},(req,res)=>handler(req,res).catch(()=>{if(!res.headersSent)reply(res,500,{error:'internal'});else res.destroy()}));
 server.setTimeout(10000,s=>s.destroy());server.maxConnections=16;
 await new Promise((ok,fail)=>{server.once('error',fail);server.listen(0,'127.0.0.1',ok)});
 assert.equal(server.address().address,'127.0.0.1');
 const origin='http://127.0.0.1:'+server.address().port;
 const denied=await fetch(origin+'/fixture/pair',{redirect:'error'});assert.equal(denied.status,401);assert.deepEqual(await denied.json(),{error:'unauthorized',edgeChallenge});
 const wrong=await fetch(origin+'/fixture/pair',{headers:{Authorization:'Bearer '+'0'.repeat(64)},redirect:'error'});assert.equal(wrong.status,401);

 const before=await fetch(origin+'/api/telemetry/observations/batch',{method:'POST',headers:{Authorization:'Bearer '+a.token,'Content-Type':'application/json'},body:'{}',redirect:'error'});assert.equal(before.status,403);
 const protectedBefore=await fetch(origin+'/api/telemetry/observations/batch',{method:'POST',headers:{Authorization:'Bearer '+a.token,'Content-Type':'application/json'},body:JSON.stringify({sealed:sealed(a.c2s,'c2s','/api/telemetry/observations/batch','{}')}),redirect:'error'});assert.equal(protectedBefore.status,403);
 const tampered=sealed(a.c2s,'c2s','/fixture/pair','{"intent":"owner-field-work"}');
 const badPair=await fetch(origin+'/fixture/pair',{method:'POST',headers:{Authorization:'Bearer '+a.token,'Content-Type':'application/json'},body:JSON.stringify({sealed:tampered.slice(0,-1)+(tampered.endsWith('0')?'1':'0')}),redirect:'error'});assert.equal(badPair.status,403);
 assert.equal(paired,false);assert.equal(fresh(event(new Date(Date.now()-61000))),false);
 console.log('B00 GPS LOOPBACK AUTH / ENCRYPTED CONTRACT / PRE-PAIR / TAMPER DENIAL PASS');
 if(loopbackOnly){
  stage='ENCRYPTED_LOOPBACK_ONLY';
  const exchange=async(path,b)=>{
   const r=await fetch(origin+path,{method:'POST',headers:{Authorization:'Bearer '+a.token,'Content-Type':'application/json'},body:JSON.stringify({sealed:sealed(a.c2s,'c2s',path,JSON.stringify(b))}),redirect:'error',signal:AbortSignal.timeout(5000)});
   const j=await r.json();return {status:r.status,data:r.status===200?JSON.parse(opened(a.s2c,'s2c',path,j.sealed)):j};
  };
  const route='/api/telemetry/observations/batch';
  let prior=null,priorRequest=null,oldBody=null;
  for(let cycle=0;cycle<2;cycle++){
   const requestId=randomUUID();
   const p=await exchange('/fixture/pair',{intent:'owner-field-work',requestId});assert.equal(p.status,200);
   const sid=p.data.session;assert.ok(sid&&sid!==prior);
   const retry=await exchange('/fixture/pair',{intent:'owner-field-work',requestId});assert.equal(retry.data.session,sid);
   if(prior){assert.equal((await exchange('/fixture/pair',{intent:'owner-field-work',requestId:priorRequest})).status,403);assert.equal((await exchange(route,oldBody)).status,403);}
   const e=event(new Date(),{occurredAt:new Date().toISOString(),latitude:12.345679,longitude:45.123457,accuracyMeters:3.15});
   const body={schemaVersion:1,sessionId:sid,events:[e]};
   const ack=await exchange(route,body);assert.equal(ack.status,200);assert.equal(ack.data.status,'accepted');
   const dup=await exchange(route,body);assert.equal(dup.status,200);assert.equal(dup.data.status,'duplicate');
   assert.equal((await exchange(route,{...body,events:[{...e,latitude:11}]})).status,403);
   if(cycle===0){
    const proof={sessionId:sid,eventId:e.producerEventId,nonce:ack.data.nonce,queueSize:0,cellular:true,requestScreenOn:true,fixScreenOn:true};
    assert.equal((await exchange('/fixture/receipt',{...proof,nonce:'0'.repeat(32)})).status,403);
    assert.equal((await exchange('/fixture/receipt',proof)).status,200);
   }
   // Second stop intentionally races the optional handset proof; native commit remains exact.
   const stop=await exchange('/fixture/stop',{requestId});assert.equal(stop.status,200);assert.equal(stop.data.committed,1);assert.equal(stop.data.proofs,cycle===0?1:0);
   assert.equal((await exchange('/fixture/stop',{requestId})).data.committed,1);
   assert.equal((await exchange(route,body)).status,403);
   prior=sid;priorRequest=requestId;oldBody=body;
  }
  const tombstone=randomUUID();assert.equal((await exchange('/fixture/stop',{requestId:tombstone})).status,200);assert.equal((await exchange('/fixture/pair',{intent:'owner-field-work',requestId:tombstone})).status,403);
  console.log('B00 REPEATED START STOP / NEW NATIVE SESSION / REPLAY DENIAL / STOP-RACE RECONCILIATION PASS');

 }else{
 // No public exposure until encrypted-only local gateway and PG checks pass.
 const ownedHome=process.env.B00_INET_HOME;assert.ok(ownedHome);
 const childEnv={SystemRoot:process.env.SystemRoot,WINDIR:process.env.WINDIR,PATH:process.env.PATH,TEMP:ownedHome,TMP:ownedHome,USERPROFILE:ownedHome,HOME:ownedHome,APPDATA:ownedHome,LOCALAPPDATA:ownedHome};
 for(const k of Object.keys(childEnv))if(typeof childEnv[k]!=='string')delete childEnv[k];
 let url=null,exited=false,verifiedVia=null;
 const rejectedUrls=new Set();
 for(let registration=1;registration<=2;registration++){
 stage='TUNNEL_URL';
 url=null;exited=false;verifiedVia=null;
 child=spawn(exe,['tunnel','--no-autoupdate','--metrics','127.0.0.1:0','--url',origin],{windowsHide:true,stdio:['ignore','pipe','pipe'],cwd:ownedHome,env:childEnv});
 let log='';
 // Use only the exact standalone URL row emitted by the pinned provider LogTable,
 // after its provisioning message. Never accept an arbitrary URL from diagnostic logs.
 const collect=x=>{
  log=(log+x.toString()).slice(-16384);
  if(url)return;
  const marker=log.indexOf('Your quick Tunnel has been created!');
  if(marker<0)return;
  const m=log.slice(marker).match(/\|\s+(https:\/\/[a-z0-9-]{1,63}\.trycloudflare\.com)\s+\|/);
  if(m)url=m[1];
 };
 child.stdout.on('data',collect);child.stderr.on('data',collect);child.on('exit',()=>exited=true);child.on('error',()=>exited=true);
 const readyBy=Math.min(Date.now()+120000,fixtureDeadline-RUNNER_SHIFT_BUDGET);
 while(!url&&!exited&&Date.now()<readyBy)await new Promise(r=>setTimeout(r,200));
 if(!url||exited){
  const tags=[['DNS',/dns|lookup|resolve/i],['CONNECTIVITY',/connectivity|7844|handshake|timeout/i],['TLS',/x509|certificate|tls/i],['PROVIDER_AUTH',/email|verification|unauthorized|forbidden/i],['RATE_LIMIT',/rate.limit|429/i],['CONFIG',/unknown flag|incorrect usage|config/i],['QUIC',/quic/i],['HTTP2',/http2/i]];
  console.log('B00 TUNNEL START DIAGNOSTIC '+JSON.stringify({urlSeen:!!url,exited,exitCode:child.exitCode,categories:tags.filter(t=>t[1].test(log)).map(t=>t[0])}));
  throw Error('TUNNEL_URL_UNAVAILABLE');
 }
 if(rejectedUrls.has(url))throw Error('PROVIDER_REISSUED_UNRESOLVABLE_HOST');
 console.log('B00 EXACT PROVIDER TABLE URL ASSIGNED — registration '+registration+'; not disclosed');
 stage='PUBLIC_DENIAL';
 const publicReadyBy=Math.min(Date.now()+120000,fixtureDeadline-RUNNER_SHIFT_BUDGET);
 let lastStatus=null,lastError=null,lastCurl=null;
 // Verify the public route refuses anonymous requests before handing out local secret.
 let publicDenied=false;
 const safeCode=x=>typeof x==='string'&&/^[A-Z0-9_]{1,64}$/.test(x)?x:null;
 const exactDenial=(status,body)=>{try{const parsed=JSON.parse(body);return status===401&&parsed.error==='unauthorized'&&parsed.edgeChallenge===edgeChallenge&&Object.keys(parsed).length===2;}catch{return false;}};
 const curlProbe=()=>new Promise(resolve=>{
  const curl=join(process.env.SystemRoot||'C:\\Windows','System32','curl.exe');
  let out='',finished=false;
  const finish=x=>{if(!finished){finished=true;resolve(x);}};
  // Windows native HTTPS client: standard certificate and hostname checks, no redirects,
  // no credential, no curlrc, no proxy or trust-store changes.
  const p=spawn(curl,['-q','--silent','--show-error','--proto','=https','--connect-timeout','5','--max-time','8','--max-filesize','4096','--write-out','\n%{http_code}',url+'/fixture/pair'],{windowsHide:true,stdio:['ignore','pipe','ignore'],env:childEnv,cwd:ownedHome});
  p.stdout.on('data',b=>{out+=b.toString();if(out.length>8192)p.kill();});
  p.on('error',e=>finish({code:safeCode(e.code)||'SPAWN_ERROR'}));
  p.on('close',code=>{const i=out.lastIndexOf('\n'),status=Number(out.slice(i+1));finish({code,status:Number.isInteger(status)?status:null,verified:code===0&&exactDenial(status,out.slice(0,i))});});
 });
 while(!publicDenied&&!exited&&Date.now()<publicReadyBy){
  try{
   const r=await fetch(url+'/fixture/pair',{redirect:'error',signal:AbortSignal.timeout(5000)});
   lastStatus=r.status;
   publicDenied=exactDenial(r.status,await r.text());
   if(publicDenied)verifiedVia='NODE_TLS';
  }catch(e){lastError={name:e.name,cause:safeCode(e.cause?.code),nested:(e.cause?.errors||[]).slice(0,4).map(x=>safeCode(x.code))};}
  if(!publicDenied&&!exited&&Date.now()<publicReadyBy){
   lastCurl=await curlProbe();
   if(lastCurl.verified){publicDenied=true;verifiedVia='WINDOWS_NATIVE_TLS';}
  }
  if(!publicDenied)await new Promise(r=>setTimeout(r,500));
 }
 if(!publicDenied||exited){
  // Diagnostic-only comparison. Do not use returned addresses for HTTP,
  // change DNS settings, flush caches or override TLS/hostname validation.
  const host=new URL(url).hostname;
  const bounded=async fn=>{let timer;try{return await Promise.race([fn(),new Promise(r=>{timer=setTimeout(()=>r({error:'DIAG_TIMEOUT'}),6000)})]);}catch(e){return {error:safeCode(e.code)||safeCode(e.cause?.code)||'DIAG_ERROR'};}finally{clearTimeout(timer);}};
  const os=async h=>bounded(async()=>{const r=await lookup(h,{all:true});return {v4:r.filter(x=>x.family===4).length,v6:r.filter(x=>x.family===6).length};});
  const dns=async(h,type)=>bounded(async()=>({count:(await(type===4?resolve4(h):resolve6(h))).length}));
  const doh=async(h,type)=>bounded(async()=>{
   const target=new URL('https://cloudflare-dns.com/dns-query');target.searchParams.set('name',h);target.searchParams.set('type',type);
   const r=await fetch(target,{headers:{Accept:'application/dns-json'},redirect:'error',signal:AbortSignal.timeout(5000)});
   if(!r.ok)return {http:r.status};
   const x=await r.json();
   return {status:Number.isInteger(x.Status)?x.Status:null,addressCount:(x.Answer||[]).filter(y=>y.type===(type==='A'?1:28)).length};
  });
  const [system,configuredA,configuredAAAA,publicA,publicAAAA,control]=await Promise.all([os(host),dns(host,4),dns(host,6),doh(host,'A'),doh(host,'AAAA'),os('cloudflare-dns.com')]);
  console.log('B00 DNS COMPARISON (counts/status only) '+JSON.stringify({system,configuredA,configuredAAAA,publicA,publicAAAA,control}));
  const tags=[['REGISTERED',/registered tunnel connection/i],['DNS',/dns|lookup|resolve/i],['CONNECTIVITY',/connectivity|7844|handshake|timeout/i],['TLS',/x509|certificate|tls/i],['QUIC',/quic/i],['HTTP2',/http2/i]];
  console.log('B00 PUBLIC DENIAL DIAGNOSTIC '+JSON.stringify({lastStatus,lastError,lastCurl,exited,provider:tags.filter(t=>t[1].test(log)).map(t=>t[0])}));
  // A public NXDOMAIN corroborated by the local resolver indicates the
  // assigned name is not usable; retrying DNS/HTTP against it is not recovery.
  // Replace only that registration once, before revealing any bearer.
  const publicNameAbsent=system.error==='ENOTFOUND'&&publicA.status===3&&publicAAAA.status===3&&((control.v4||0)+(control.v6||0)>0);
  if(registration===1&&publicNameAbsent&&!exited&&!paired&&!codeOwned&&Date.now()+RUNNER_SHIFT_BUDGET<fixtureDeadline){
   rejectedUrls.add(url);
   child.kill();
   await new Promise(r=>{if(child.exitCode!==null||child.signalCode!==null)return r();child.once('exit',r);setTimeout(r,3000);});
   assert.ok(child.exitCode!==null||child.signalCode!==null,'Owned registration termination uncertain');
   console.log('B00 PUBLIC NXDOMAIN CONFIRMED; FAILED OWNED REGISTRATION TERMINATED; one distinct replacement permitted');
   continue;
  }
  throw Error('PUBLIC_DENIAL_NOT_VERIFIED');
 }
 break;
 }
 assert.ok(verifiedVia&&!exited&&fixtureDeadline-Date.now()>=RUNNER_SHIFT_BUDGET,'No verified endpoint with sufficient remaining handset window');
 console.log('B00 EXACT PUBLIC ORIGIN DENIAL VERIFIED via '+verifiedVia);
 stage='HANDSET_RECEIPT';
 adb=join(process.env.LOCALAPPDATA,'Android','Sdk','platform-tools','adb.exe');
 const devices=spawnSync(adb,['devices'],{encoding:'utf8',timeout:15000,windowsHide:true});
 assert.equal(devices.status,0);const ids=devices.stdout.split(/\r?\n/).map(x=>x.match(/^(\S+)\s+device\s*$/)?.[1]).filter(Boolean).filter(x=>createHash('sha256').update(x).digest('hex')==='ef30c663395f69445a19e5a6e51fc483eec7c633b18e0c60c8fe499abecb8fbf');assert.equal(ids.length,1);serial=ids[0];
 const adbCall=args=>spawnSync(adb,['-s',serial,...args],{encoding:'utf8',timeout:20000,windowsHide:true});
 const existing=adbCall(['reverse','--list']);assert.equal(existing.status,0);assert.ok(!existing.stdout.includes('tcp:51996'));
 const secretNonce=randomBytes(32).toString('hex');
 let provisioned=false,claimed=false;
 provisionServer=tcpServer(sock=>{
  sock.setTimeout(8000,()=>sock.destroy());let buffer='',sent=false;
  sock.on('data',chunk=>{
   buffer+=chunk.toString('utf8');if(buffer.length>256){sock.destroy();return;}
   if(!sent&&buffer.includes('\n')){
    if(buffer!==secretNonce+'\n'||claimed){sock.destroy();return;}
    claimed=true;sent=true;buffer='';sock.write(JSON.stringify({host:url,secret:a.pairSecret.toString('hex'),expiry:fixtureDeadline,startBy:fixtureDeadline-RUNNER_SHIFT_BUDGET})+'\n');
   }else if(sent&&buffer==='READY\n'){provisioned=true; sock.end();}
  });sock.on('error',()=>{});
 });
 await new Promise((ok,fail)=>{provisionServer.once('error',fail);provisionServer.listen(51996,'127.0.0.1',ok)});
 assert.equal(adbCall(['reverse','tcp:51996','tcp:51996']).status,0);reverseOwned=true;
 const launch=adbCall(['shell','am','start','-n','app.smartcarconnect.b00cellularfield/app.smartcarconnect.b00syntheticpair.CellularPilotActivity','--es','provisionNonce',secretNonce]);assert.equal(launch.status,0);
 const provisionBy=Date.now()+30000;while(!provisioned&&Date.now()<provisionBy)await new Promise(r=>setTimeout(r,200));assert.ok(provisioned,'USB provisioning receipt missing');
 assert.equal(adbCall(['reverse','--remove','tcp:51996']).status,0);reverseOwned=false;
 await new Promise(ok=>provisionServer.close(ok));provisionServer=null;a.pairSecret.fill(0);
 console.log('B00 FIELD READY — USB PROVISIONED; DISCONNECT USB, OPEN APP AND PRESS START WORK');
 while(!done&&!stopped&&!exited&&Date.now()<(paired?fixtureDeadline:fixtureDeadline-RUNNER_SHIFT_BUDGET))await new Promise(r=>setTimeout(r,500));
 assert.ok(!exited,'Tunnel exited');
 }
 if(!stopped){if(a.active)await closeWork(a,a.active.requestId);stopped=true;}

 stage='FINAL_RECEIPT';
 assert.ok(paired,'No work session started');assert.ok(commits>0,'No native rows');
 console.log('B00 FIELD SUMMARY committed='+commits+' confirmed='+completed.length+' attempts='+attempts);
 stage='FINAL_ROW_COUNT';
 const {rows:[total]}=await query('SELECT count(*)::int AS n FROM scc."TelemetryObservation"');assert.equal(total.n,commits);
 for(const {event:ev,attempts:n,session} of [...records.values()].filter(r=>r.committed)){
  stage='FINAL_ROW_EXACT_'+([...records.values()].findIndex(x=>x.event===ev)+1);
  assert.ok(n>=1);
  const {rows:[row]}=await query('SELECT count(*)::int AS exact FROM scc."TelemetryObservation" WHERE "garageId"=$1 AND "vehicleId"=$2 AND "mobileSessionId"=$3 AND "producerEventId"=$4 AND "occurredAt"=$5 AND latitude=$6 AND longitude=$7 AND "accuracyMeters"=$8',[a.g,a.v,session,ev.producerEventId,ev.occurredAt,ev.latitude,ev.longitude,ev.accuracyMeters]);
  assert.equal(row.exact,1);stage='FINAL_REVOKED_ADMISSION';assert.equal(await admit({...a,sess:session},ev),'rejected');
 }
 if(!loopbackOnly){
  // Privacy-minimal route indication: only threshold boolean, no coordinates or distances in logs.
  const rad=x=>x*Math.PI/180;
  const separation=(a,b)=>{const x=Math.sin(rad(b.latitude-a.latitude)/2)**2+Math.cos(rad(a.latitude))*Math.cos(rad(b.latitude))*Math.sin(rad(b.longitude-a.longitude)/2)**2;return 6371000*2*Math.asin(Math.sqrt(Math.min(1,x)));};
  let moved=false;
  for(let i=0;i<completed.length;i++)for(let j=i+1;j<completed.length;j++){const a=completed[i].event,b=completed[j].event;if(separation(a,b)>=Math.max(100,3*(a.accuracyMeters+b.accuracyMeters)))moved=true;}
  console.log('B00 ROUTE MOVEMENT THRESHOLD MET='+moved+' (coarse boolean only, not navigation or accuracy certification)');
 }
 // Keep the already revoked origin and owned tunnel alive briefly to drain final receipt.
 await new Promise(r=>setTimeout(r,2000));
 const interrupted=[...records.values()].filter(r=>r.committed&&!r.confirmed&&r.interrupted).length;
 assert.equal(completed.length+interrupted,commits,'Unreconciled native commits');
 console.log('B00 STOP RECONCILIATION confirmed='+completed.length+' interrupted='+interrupted+' native='+commits);
 console.log(loopbackOnly?'B00 FIELD SYNTHETIC EXACT NATIVE ROWS / DEDUPE / REVOKE PASS; NO HANDSET OR ACTUAL GPS':'B00 FIELD ACTUAL EXACT NATIVE ROWS / STOP RECONCILIATION / REVOKE VERIFIED');
 }catch(e){console.error('B00 CELLULAR FIXTURE FAILURE stage='+stage+' code='+(e.code||e.name));process.exitCode=1;}
 finally{
  let cleanupFailed=false;
  stopped=true;
  try{if(principal?.active)await closeWork(principal,principal.active.requestId);}catch{cleanupFailed=true;}
  try{if(child&&child.exitCode===null&&child.signalCode===null){child.kill();await new Promise(r=>{if(child.exitCode!==null||child.signalCode!==null)return r();child.once('exit',r);setTimeout(r,3000);});if(child.exitCode===null&&child.signalCode===null)throw Error('child alive');}}catch{cleanupFailed=true;}
  try{if(server)await new Promise(ok=>{server.close(ok);server.closeAllConnections()});}catch{cleanupFailed=true;}
  try{if(reverseOwned){const r=spawnSync(adb,['-s',serial,'reverse','--remove','tcp:51996'],{timeout:10000,stdio:'ignore'});if(r.status!==0)cleanupFailed=true;}if(provisionServer)provisionServer.close();}catch{cleanupFailed=true;}
  try{for(const p of tokens.values()){p.pairSecret.fill(0);p.c2s.fill(0);p.s2c.fill(0);}tokens.clear();bodyRaw=null;ev=null;completed.length=0;records.clear();await pool.end();}catch{cleanupFailed=true;}
  if(cleanupFailed){console.error('B00 CELLULAR FIXTURE CLEANUP UNCERTAIN');process.exitCode=1;}
  else console.log('B00 OWNED CELLULAR FIXTURE CLOSED');
 }
