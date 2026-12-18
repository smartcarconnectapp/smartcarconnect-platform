import assert from 'node:assert/strict';
import {existsSync} from 'node:fs';
import {randomUUID, randomBytes, createHash} from 'node:crypto';
import {once} from 'node:events';
import {createRequire} from 'node:module';
import {createApi} from '../../apps/api/dist/server.js';
import {createB01Store} from '../../apps/api/dist/b01-android.js';
import {createB02Store} from '../../apps/api/dist/b02-visibility.js';
import {createB03Store} from '../../apps/api/dist/b03-history-route.js';

const mode=process.argv[2];
assert.ok(['--self-test','--usb-session'].includes(mode));
const base='http://127.0.0.1:27841';
const uri=new URL(process.env.SCC_B09_ISOLATED_URL??'about:blank');
assert.deepEqual([uri.protocol,uri.hostname,uri.pathname,uri.username],['postgresql:','127.0.0.1','/scc','scc']);
const {Pool}=createRequire(new URL('../../apps/api/package.json',import.meta.url))('pg');
const admin=new Pool({connectionString:uri.href,max:2});
const app=new Pool({connectionString:uri.href,max:4,options:'-c role=scc_app_login'});
const sql=admin.query.bind(admin);
const appSql=app.query.bind(app);
const ownerToken=randomBytes(32).toString('base64url'),driverToken=randomBytes(32).toString('base64url');
const identities=new Map();
async function identity(token){
 const [subject,sessionId,user]=Array.from({length:3},randomUUID);
 await sql('INSERT INTO auth.users(id) VALUES($1)',[subject]);
 await sql('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
 await sql('INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES($1,$2,now())',[user,subject]);
 identities.set(token,{kind:'verified',subject,sessionId,providers:['google']});
 return user;
}
function json(res,status,data){
 res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});
 res.end(JSON.stringify(data));
}
const html='<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>SmartCarConnect B09 USB TEST</title><h1>SmartCarConnect B09 USB TEST</h1><p>ระบบทดสอบแยก ไม่ใช่ DEV เลือกยืนยันเฉพาะเมื่อพร้อมอนุญาตตำแหน่งระหว่างรอบทดสอบนี้</p><button id="confirm" disabled>ยืนยันจับคู่โทรศัพท์ทดสอบ</button><p id="status" role="status"></p><script src="/pair.js" defer></script>';
const browserJS="const p=new URLSearchParams(location.hash.replace(/^#b01-pair\\?/,''));history.replaceState(null,'','/');const ticket=p.get('ticket'),deviceDigest=p.get('deviceDigest'),button=document.getElementById('confirm'),status=document.getElementById('status');button.disabled=!ticket||!deviceDigest;if(button.disabled)status.textContent='กรุณาเปิดหน้านี้จากปุ่มลงทะเบียนในแอปทดสอบ';button.onclick=async()=>{button.disabled=true;try{const r=await fetch('/fixture/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ticket,deviceDigest,acceptWorkLocationConsent:true})});if(!r.ok)throw Error();status.textContent='จับคู่แล้ว กลับไปที่แอปทดสอบ';}catch{status.textContent='จับคู่ไม่สำเร็จ กรุณาตรวจตั๋วทดสอบ';}};";
const pickupHtml='<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>B09 USB copy</title><h1>SmartCarConnect B09 USB TEST</h1><button id="copy" disabled>รับและคัดลอกรหัสทดสอบ</button><p id="copy-status" role="status"></p><textarea id="ticket" readonly hidden aria-label="รหัสทดสอบ"></textarea><script src="/copy.js" defer></script>';
const pickupJs="const cap=location.hash.slice(1);history.replaceState(null,'','/copy');const b=document.getElementById('copy'),s=document.getElementById('copy-status'),t=document.getElementById('ticket');b.disabled=!/^[0-9a-f]{48}$/.test(cap);b.onclick=async()=>{b.disabled=true;try{const r=await fetch('/fixture/copy',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({cap})});if(!r.ok)throw Error();t.value=(await r.json()).ticket;t.hidden=false;t.focus();t.select();t.setSelectionRange(0,t.value.length);let copied=false;try{if(navigator.clipboard){await navigator.clipboard.writeText(t.value);copied=true;}}catch{}if(!copied){try{copied=document.execCommand('copy');}catch{}}s.textContent=copied?'คัดลอกแล้ว กลับไปวางรหัสในแอปทดสอบ':'กดค้างที่รหัส เลือกทั้งหมด แล้วกดคัดลอก';if(copied){t.value='';t.hidden=true;}}catch{s.textContent='รับรหัสไม่ได้ กรุณารอรหัสใหม่';}};";
const android=a=>'/api/b01/android/'+a;
async function post(path,token,body){
 const r=await fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body),signal:AbortSignal.timeout(7500)});
 return [r.status,await r.json()];
}
function ok(result){assert.equal(result[0],200); return result[1];}
let server, timer, interval, watchdog, signalHandler;
try {
 const initial=(await sql("SELECT current_database() AS db, inet_server_addr()::text AS addr, (SELECT count(*)::int FROM scc.\"Garage\") AS garages, (SELECT count(*)::int FROM scc.\"TelemetryObservation\") AS points")).rows[0];
 assert.deepEqual(initial,{db:'scc',addr:'127.0.0.1/32',garages:0,points:0});
 const owner=await identity(ownerToken), driver=await identity(driverToken);
 const [garage,vehicle,period,member,assignment,policy]=Array.from({length:6},randomUUID);
 await sql("INSERT INTO scc.\"Garage\"(id,kind,name,\"createdById\",\"updatedAt\") VALUES($1,'ORGANIZATION','B09 USB fixture',$2,now())",[garage,owner]);
 await sql("INSERT INTO scc.\"FleetOrganization\"(id,\"garageId\",\"displayName\",status,\"updatedAt\") VALUES(gen_random_uuid(),$1,'B09 USB fixture','ACTIVE',now())",[garage]);
 await sql("INSERT INTO scc.\"FleetMembership\"(id,\"garageId\",\"userId\",role,\"joinedAt\",\"grantedById\",\"updatedAt\") VALUES(gen_random_uuid(),$1,$2,'OWNER',now(),$2,now()),($3,$1,$4,'DRIVER',now(),$2,now())",[garage,owner,member,driver]);
 await sql('INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES($1,$2,now())',[vehicle,garage]);
 await sql("INSERT INTO scc.\"VehicleOwnershipPeriod\"(id,\"vehicleId\",\"garageId\",\"startedAt\",\"updatedAt\") VALUES($1,$2,$3,now()-interval '1 day',now())",[period,vehicle,garage]);
 await sql("INSERT INTO scc.\"FleetDriverAssignment\"(id,\"membershipId\",\"garageId\",\"userId\",\"vehicleId\",\"periodId\",\"assignedById\",\"startsAt\",\"ownedPeriodGarageId\",\"updatedAt\") VALUES($1,$2,$3,$4,$5,$6,$7,now()-interval '1 day',$3,now())",[assignment,member,garage,driver,vehicle,period,owner]);
 await sql("INSERT INTO scc.\"TrackingPolicyRevision\"(id,\"garageId\",revision,\"timeZone\",\"retentionSeconds\",\"maxDelaySeconds\",\"movingIntervalSeconds\",\"stationaryIntervalSeconds\",\"effectiveFrom\",\"createdById\") VALUES($1,$2,1,'Asia/Bangkok',3600,60,300,300,now()-interval '1 hour',$3)",[policy,garage,owner]);
 await sql("INSERT INTO scc.\"TrackingWorkWindow\"(id,\"policyId\",\"garageId\",\"driverAssignmentId\",\"vehicleId\",\"periodId\",\"userId\",\"startsAt\",\"endsAt\") VALUES(gen_random_uuid(),$1,$2,$3,$4,$5,$6,now()-interval '1 minute',now()+interval '55 minutes')",[policy,garage,assignment,vehicle,period,driver]);
 server=createApi({health:async()=>({status:'ready'}),b01:createB01Store(appSql),b02:createB02Store(appSql),b03:createB03Store(appSql)},'usb-fixture',{verify:async h=>identities.get(h?.replace(/^Bearer /,''))??{kind:'unauthorized'}});
 const [api]=server.listeners('request');assert.ok(api);
 server.removeAllListeners('request');
 let ticket, pickup=randomBytes(24).toString("hex"), paired=false, pairing=false;
const trace=(event,code)=>{if(mode==='--usb-session')console.log('B09_USB_STEP '+JSON.stringify({event,code}));};
admin.on('error',()=>trace('database_unavailable',503));
app.on('error',()=>trace('database_unavailable',503));
 async function route(req,res){
  if(req.headers.host!=='127.0.0.1:27841'||(req.headers.origin&&req.headers.origin!==base))return json(res,403,{status:'denied'});
  if(req.method==='GET'&&['/','/pair.js','/copy','/copy.js'].includes(req.url)){
   const page=['/','/copy'].includes(req.url);if(req.url==='/')trace('pair_page_opened',200);
   res.writeHead(200,{'Content-Type':page?'text/html; charset=utf-8':'text/javascript; charset=utf-8','Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff','Content-Security-Policy':"default-src 'none'; script-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"});
   return res.end(req.url==='/copy'?pickupHtml:req.url==='/copy.js'?pickupJs:page?html:browserJS);
  }
  if(req.method==='POST'&&req.url==='/fixture/copy'){
 if(req.headers.origin!==base||!ticket||!pickup||paired)return json(res,403,{status:'denied'});
 try {
  const chunks=[];let size=0;
  for await(const b of req){if((size+=b.length)>256)return json(res,400,{status:'invalid'});chunks.push(b);}
  const x=JSON.parse(Buffer.concat(chunks).toString('utf8'));
  if(!pickup||x.cap!==pickup||Object.keys(x).length!==1)return json(res,403,{status:'denied'});
  pickup=undefined;trace('ticket_copied_to_browser',200);
  return json(res,200,{ticket});
 }catch{return json(res,400,{status:'invalid'});}
}
if(req.method==='POST'&&req.url==='/fixture/pair'){res.once('finish',()=>trace('pair_confirmation',res.statusCode));
   if(!ticket||paired||pairing){trace('pair_ticket_not_available',409);return json(res,409,{status:'ticket_unavailable'});}
const contentType=(req.headers['content-type']??'').split(';')[0].trim().toLowerCase();
if(contentType!=='application/json'){trace('pair_media_type_mismatch',415);return json(res,415,{status:'media_type'});}
   pairing=true;
   try {
    const parts=[];let n=0;
    for await(const c of req){if((n+=c.length)>1024){return json(res,400,{status:'bad_request'});} parts.push(c);}
    const payload=JSON.parse(Buffer.concat(parts).toString('utf8'));
    if(payload.ticket!==ticket){trace('pair_ticket_mismatch',403);return json(res,403,{status:'ticket_mismatch'});}
if(payload.acceptWorkLocationConsent!==true||!(/^[0-9a-f]{64}$/).test(payload.deviceDigest??'')){trace('pair_payload_invalid',400);return json(res,400,{status:'invalid'});}
    const [status,result]=await post(android('redeem'),driverToken,{ticket,deviceDigest:payload.deviceDigest,acceptWorkLocationConsent:true});
    trace('protected_redeem',status);if(status===200){paired=true;ticket=undefined;}
    return json(res,status,{status:result.status});
   } catch{return json(res,400,{status:'bad_request'});} finally{pairing=false;}
  }
  if(req.method!=='POST'||!/^\/api\/b0(?:1\/android\/(?:issue|redeem|verify|start|permit|ingest|stop|rotate|withdraw)|2\/android\/visibility|3\/android\/history)$/.test(req.url))return json(res,404,{status:'not_found'});
  if(req.url===android('verify'))res.once('finish',()=>trace('device_verify',res.statusCode));
return api(req,res);
 }
 server.on('request',(req,res)=>{route(req,res).catch(()=>{if(!res.headersSent)json(res,500,{status:'unavailable'});else res.destroy();});});
 server.listen(27841,'127.0.0.1');await once(server,'listening');
 const pair=ok(await post(android('issue'),ownerToken,{assignmentId:assignment}));ticket=pair.enrollmentTicket;
 const range=()=>({assignmentId:assignment,from:new Date(Date.now()-3600000).toISOString(),to:new Date(Date.now()+1000).toISOString()});
 const count=async()=>Number((await sql('SELECT count(*) FROM scc."TelemetryObservation"')).rows[0].count);
 if(mode==='--self-test'){
  const page=await fetch(base);assert.equal(page.status,200);assert.match(await page.text(),/B09 USB TEST/);
const pick=async(cap,origin=base)=>fetch(base+'/fixture/copy',{method:'POST',headers:{Origin:origin,'Content-Type':'application/json'},body:JSON.stringify({cap})});
const code=pickup;
assert.equal((await pick(code,'https://example.invalid')).status,403);
assert.equal((await pick('invalid')).status,403);
const received=await pick(code);assert.equal(received.status,200);assert.equal((await received.json()).ticket,ticket);
assert.equal((await pick(code)).status,403);
  assert.equal((await fetch(base+'/pair.js',{headers:{Origin:'https://example.invalid'}})).status,403);
  const secret=randomBytes(32).toString('base64url');
  const digest=createHash('sha256').update(JSON.stringify(['scc-b01-v1','device',pair.sourceId,assignment,secret])).digest('hex');
  const body={ticket,deviceDigest:digest,acceptWorkLocationConsent:true};
  assert.equal((await post('/fixture/pair',null,{...body,ticket:'wrong'}))[0],403);
  assert.equal((await fetch(base+'/fixture/pair',{method:'POST',headers:{'Content-Type':'text/plain'},body:JSON.stringify(body)})).status,415);
const browserLike=await fetch(base+'/fixture/pair',{method:'POST',headers:{Origin:base,'Content-Type':'application/json; charset=UTF-8'},body:JSON.stringify(body)});
assert.equal(browserLike.status,200);
  assert.equal((await post('/fixture/pair',null,body))[0],409);
  const key=['b01d',pair.sourceId,assignment,secret].join('.'), sessionId=randomUUID();
  const canonicalUtc=value=>assert.match(value,/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/);
  const verify=ok(await post(android('verify'),key,{}));
  assert.equal(verify.controlRevision,0);
  canonicalUtc(verify.validUntil);canonicalUtc(verify.serverNow);
  assert.ok(Date.parse(verify.validUntil)>Date.parse(verify.serverNow));
  const start=ok(await post(android('start'),key,{sessionId,permission:true,consent:true,controlRevision:1}));
  assert.equal(start.intervalSeconds,300);canonicalUtc(start.startsAt);canonicalUtc(start.validUntil);
  const permit=ok(await post(android('permit'),key,{sessionId}));
  canonicalUtc(permit.validUntil);canonicalUtc(permit.serverNow);
  const fix={sessionId,eventId:randomUUID(),occurredAt:new Date().toISOString(),latitude:0.5,longitude:0.7,accuracyMeters:8};
  assert.equal(ok(await post(android('ingest'),key,fix)).replayed,false);
  assert.equal(ok(await post(android('ingest'),key,fix)).replayed,true);
  assert.equal(ok(await post('/api/b03/android/history',ownerToken,range())).points.length,1);
  ok(await post(android('stop'),key,{sessionId,controlRevision:2}));
  assert.equal((await post(android('ingest'),key,{...fix,eventId:randomUUID()}))[0],403);
  ok(await post(android('withdraw'),key,{sessionId,controlRevision:3}));
  assert.equal(ok(await post('/api/b03/android/history',ownerToken,range())).points.length,0);
  assert.equal(await count(),1);
  console.log('B09_USB_FIXTURE_SELF_TEST_OK private_binding one_time_pair 300s precise_ingress replay stop withdraw');
 } else {
  // Print private pairing ticket only to the dedicated local operator console.
  console.log('B09_USB_PRIVATE_PICKUP='+pickup);
  let busy=false;
  interval=setInterval(async()=>{
    if(busy)return;busy=true;
    try{
     const [history,visibility,stored]=await Promise.all([post('/api/b03/android/history',ownerToken,range()),post('/api/b02/android/visibility',ownerToken,{assignmentId:assignment}),count()]);
     const times=history[0]===200?history[1].points.map(x=>x.occurredAtMs):[];
     const dbTimes=(await sql('SELECT "occurredAt" FROM scc."TelemetryObservation" ORDER BY "occurredAt"')).rows.map(r=>new Date(r.occurredAt).getTime());
     console.log('B09_USB_COUNTS '+JSON.stringify({at:new Date().toISOString(),paired,stored,visible:times.length,state:visibility[1].state??'unknown',sampleSpacingSeconds:dbTimes.slice(1).map((t,i)=>Math.round((t-dbTimes[i])/1000))}));
    }catch{console.log('B09_USB_STATUS_UNAVAILABLE');}finally{busy=false;}
  },15000);
  const stopPath=process.env.SCC_B09_USB_STOP_FILE;
const pairDeadline=Date.now()+9*60000;
await new Promise(resolve=>{
 timer=setTimeout(resolve,55*60000);signalHandler=resolve;
 process.once('SIGINT',resolve);process.once('SIGTERM',resolve);
 watchdog=setInterval(()=>{if((!paired&&Date.now()>pairDeadline)||(stopPath&&existsSync(stopPath)))resolve();},1000);
});
 }
} finally {
 clearInterval(interval);clearInterval(watchdog);clearTimeout(timer);
 if(signalHandler){process.off('SIGINT',signalHandler);process.off('SIGTERM',signalHandler);}
 if(server?.listening){const done=once(server,'close');server.close();server.closeAllConnections();await done;}
 await Promise.all([admin.end(),app.end()]);
}
