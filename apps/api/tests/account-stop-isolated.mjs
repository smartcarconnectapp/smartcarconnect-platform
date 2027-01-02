import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {Client} from 'pg';
import {createApi} from '../dist/server.js';
import {createAccountRightsService} from '../dist/account-rights-route.js';
import {chromium,devices} from '../../web/node_modules/playwright/index.mjs';
import {preview} from '../../web/node_modules/vite/dist/node/index.js';
import {fileURLToPath} from "node:url";
const disable=process.env.SCC_TEST_DISABLE==='1';
const port=Number(process.env.SCC_FIXTURE_PORT),tag=process.env.SCC_FIXTURE_PROOF;
assert(port>1024&&port!==5432&&port<=65535&&/^[a-f0-9]{32}$/.test(tag??''));
const db=new Client({host:'127.0.0.1',database:'scc',user:'scc',port,ssl:false,connectionTimeoutMillis:4000});
await db.connect();
const query=(sql,args)=>db.query(sql,args);
const json=async(sql,args)=>(await query('select '+sql+' as result',args)).rows[0].result;
const file=async f=>readFile(new URL('../../../qualification/personal-location/'+f,import.meta.url),'utf8');
let browser,api,web;
try{
 assert.equal(await json("inet_server_addr()='127.0.0.1'::inet and current_user='scc' and current_database()='scc' and current_setting('scc.synthetic',true)=$1",[tag]),true);
 await query('BEGIN');
 await query("SET LOCAL statement_timeout='6s'");
 await query("SET LOCAL ROLE scc_migration_login");
 await query(await file('account-vehicle-intent.candidate.sql'));
 await query(await file('account-stop.candidate.sql'));
 if(disable)await query(await file('account-deactivation.candidate.sql'));
 if(disable&&process.env.SCC_TEST_CLOSE_GPS==='1'){
  if(!(await json("to_regclass('scc.b09_owner_sample') IS NOT NULL")))await query(`
   -- Minimal legacy join keys only, never installed on a real database.
   CREATE TABLE scc.b09_owner_trial(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES scc."AppUser"(id));
   CREATE TABLE scc.b09_owner_phone(id uuid PRIMARY KEY,trial_id uuid NOT NULL REFERENCES scc.b09_owner_trial(id));
   CREATE TABLE scc.b09_owner_sample(phone_id uuid NOT NULL REFERENCES scc.b09_owner_phone(id),event_id uuid PRIMARY KEY);
   ALTER TABLE scc.b09_owner_trial ENABLE ROW LEVEL SECURITY;
   ALTER TABLE scc.b09_owner_phone ENABLE ROW LEVEL SECURITY;
   ALTER TABLE scc.b09_owner_sample ENABLE ROW LEVEL SECURITY;
   SET LOCAL scc.legacy_fixture='1';`);
  await query(await file('gps-offline.candidate.sql'));
  await query('ALTER TABLE scc."PersonalLocationPoint" DISABLE TRIGGER route_watch_after_accepted_fix');
  await query(await file('account-gps-close.candidate.sql'));
  await query('UPDATE scc.gps_raw_retention_policy_v1 SET enabled=true,activated_at=statement_timestamp() WHERE singleton AND NOT enabled');
 }
 await query("RESET ROLE");
 if(disable){
  for(const role of ['scc_app_login','anon','authenticated','service_role']){
   assert.equal(await json("has_function_privilege($1,'scc.account_deactivate_v1(uuid,uuid,text,uuid)','execute')",[role]),false);
  }
  await query('GRANT EXECUTE ON FUNCTION scc.account_deactivate_v1(uuid,uuid,text,uuid),scc.session_account_enabled_v1(uuid,uuid) TO scc_app_login');
 }
 for(const role of ['scc_app_login','anon','authenticated','service_role']){
  assert.equal(await json("has_function_privilege($1,'scc.account_stop_v1(uuid,uuid,uuid,text,uuid)','execute')",[role]),false);
 }
 await query('GRANT EXECUTE ON FUNCTION scc.account_vehicle_intent_v1(uuid,uuid,uuid,uuid,text,integer),scc.account_stop_v1(uuid,uuid,uuid,text,uuid),scc.a19_account_rights_prepare_review_v1(uuid,uuid,text,uuid) TO scc_app_login');
 const account=async name=>{
  const subject=randomUUID(),sessionId=randomUUID();
  await query('INSERT INTO auth.users(id) VALUES($1)',[subject]);
  await query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[sessionId,subject]);
  const id=(await json('scc.identity_admit($1,$2)',[subject,sessionId])).accountId;
  const vehicle=randomUUID();
  assert.equal((await json("scc.personal_garage($1,$2,'create',$3,$4)",[subject,sessionId,vehicle,{nickname:name}])).status,'ready');
  const requestId=(await json("scc.identity_account_request($1,$2,'delete')",[subject,sessionId])).requestId;
  return {kind:'verified',id,subject,sessionId,providers:['facebook'],vehicle,requestId};
 };
 const a=await account('รถส่วนตัวทดสอบ'),b=await account('Foreign car');
 const extra=randomUUID();
 assert.equal((await json("scc.personal_garage($1,$2,'create',$3,$4)",[a.subject,a.sessionId,extra,{nickname:'รถคันที่สอง'}])).status,'ready');
 const status=v=>json('(SELECT status FROM scc."Vehicle" WHERE id=$1)',[v]);
 const meter=randomUUID();
 await query(`INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","updatedAt")
  SELECT $1,$2,id,clock_timestamp(),45678,'MANUAL',$3,clock_timestamp() FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=$2 AND "endedAt" IS NULL`,[meter,a.vehicle,a.id]);
 const limited={query:async(sql,args)=>{
  await query('SAVEPOINT scope_query');
  try{
   await query('SET LOCAL ROLE scc_app_login');
   const r=await query(sql,args);
   await query('RESET ROLE');return r;
  }catch(e){await query('ROLLBACK TO scope_query');console.error('limited query error',e.code,e.message.slice(0,110));throw e;}
  finally{await query('RELEASE SAVEPOINT scope_query');}
 }};
 const rc25=disable&&process.env.SCC_TEST_CLOSE_GPS==='1'
   ?await (await import('./account-queued-share.mjs')).queuedShare({query,json,a}):null;
 const service=createAccountRightsService(limited,true,true,disable);
 assert.equal(createAccountRightsService(limited,true,true).disable,undefined);
 if(disable)assert.equal((await service.disable.act(a,{action:'preview',...(process.env.SCC_TEST_CLOSE_GPS==='1'?{clearServerGps:true}:{})})).body.reason,'vehicles');
 assert.equal(createAccountRightsService(limited,true).stop,undefined);
 const call=(action,who=a,rest={})=>service.stop(who,{action,requestId:a.requestId,...rest});
 const confirm=challenge=>call('confirm',a,{challenge,confirmed:true});
 assert.equal((await call('preview',b)).code,403);
 assert.equal((await call('preview',a,{subject:b.subject})).code,400);
 assert.equal((await call('preview')).code,409);
 await query('SAVEPOINT before_decisions');
 const vehicles=(await service.intent(a,{requestId:a.requestId})).body.vehicles;
 assert.equal(vehicles.length,2);
 const choose=(v,choice,revision)=>service.intent(a,{requestId:a.requestId,periodId:v.periodId,choice,revision});
 for(const v of vehicles)assert.equal((await choose(v,'stop_recording',0)).code,200);
 const first=await call('preview');assert.equal(first.code,200);
 assert.equal((await call('confirm',a,{challenge:first.body.challenge,confirmed:false})).code,400);
 const second=(await call('preview')).body;
 assert.equal((await confirm(first.body.challenge)).code,409);
 await choose(vehicles[0],'transfer',1);await choose(vehicles[0],'stop_recording',2);
 assert.equal((await confirm(second.challenge)).code,409);
 const third=(await call('preview')).body;
 await query("UPDATE scc.account_stop_confirmation SET valid_until=now()-interval '1 minute'");
 assert.equal((await confirm(third.challenge)).code,409);
 const failedPreview=(await call('preview')).body;
 const lastId=await json('(SELECT "vehicleId" FROM scc."VehicleOwnershipPeriod" WHERE id=$1)',[vehicles[1].periodId]);
 const firstId=await json('(SELECT "vehicleId" FROM scc."VehicleOwnershipPeriod" WHERE id=$1)',[vehicles[0].periodId]);
 assert.equal(firstId===lastId,false);
 await query(`CREATE FUNCTION pg_temp.stop_fault() RETURNS trigger LANGUAGE plpgsql AS $fault$
 BEGIN
  IF NEW.id='${lastId}' AND NEW.status='ARCHIVED' THEN
   IF NOT EXISTS(SELECT FROM scc."Vehicle" WHERE id='${firstId}' AND status='ARCHIVED') THEN RAISE EXCEPTION 'wrong order'; END IF;
   RAISE EXCEPTION 'isolated second vehicle failure';
  END IF;
  RETURN NEW;
 END $fault$;
 CREATE TRIGGER stop_test_fault BEFORE UPDATE OF status ON scc."Vehicle" FOR EACH ROW EXECUTE FUNCTION pg_temp.stop_fault();`);
 await assert.rejects(confirm(failedPreview.challenge),/isolated second vehicle failure/);
 assert.equal(await status(a.vehicle),'ACTIVE');assert.equal(await status(extra),'ACTIVE');
 assert.equal(await json('(SELECT count(*)::int FROM scc.account_stop_confirmation WHERE stopped_at IS NOT NULL)'),0);
 await query('DROP TRIGGER stop_test_fault ON scc."Vehicle"');
 console.log('Forced failure at second vehicle rolls back both records and confirmation PASS');
 const fourth=(await call('preview')).body;
 await query("UPDATE scc.\"DeletionRequest\" SET state='CANCELLED' WHERE id=$1",[a.requestId]);
 assert.equal((await confirm(fourth.challenge)).code,403);
 await query('ROLLBACK TO before_decisions');
 assert.equal(await status(a.vehicle),'ACTIVE');assert.equal(await status(extra),'ACTIVE');
 console.log('Preview binding: wrong account, injected identity, incomplete choices, expired, changed revision, replacement, cancelled request denied PASS');
 const token='fixture-'+randomUUID();
 const deviceSession=randomUUID(),token2='other-'+randomUUID(),foreignToken='foreign-'+randomUUID();
 if(disable)await query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[deviceSession,a.subject]);
 let signedOut=0;
 api=createApi({health:async()=>({status:'ready'}),accountRights:service},'isolated',{
  verify:async header=>header==='Bearer '+token?a:header==='Bearer '+token2?{...a,sessionId:deviceSession}:header==='Bearer '+foreignToken?b:{kind:'unauthorized'},config:()=>null
 });
 await new Promise(resolve=>api.listen(0,'127.0.0.1',resolve));
 const root=fileURLToPath(new URL('../../web/',import.meta.url));
 web=await preview({root,configFile:false,preview:{host:'127.0.0.1',port:4391,strictPort:true},logLevel:'error'});
 browser=await chromium.launch();
 const page=await browser.newPage({...devices['Pixel 7'],serviceWorkers:'block'});
 page.setDefaultTimeout(8000);
 const auth='https://dlgqnjsyseshrsetdvte.supabase.co';
 let sent,confirmations=0;
 const post=async (suffix,body,session=token)=>fetch('http://127.0.0.1:'+api.address().port+suffix,{
  method:body?'POST':'GET',headers:{Authorization:'Bearer '+session,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
 await page.route('**/*',async route=>{
  const q=route.request(),url=new URL(q.url()),path=url.pathname;
  if(disable&&url.origin===auth&&path==='/auth/v1/logout'&&url.searchParams.get('scope')==='global'&&q.method()==='POST'){
   signedOut++;return route.fulfill({status:process.env.SCC_TEST_LOGOUT_DENIED==='1'?400:204,headers:{'access-control-allow-origin':'http://127.0.0.1:4391'}});
  }
  if(url.origin!=='http://127.0.0.1:4391')return route.abort();
  if(!path.startsWith('/api/'))return route.continue();
  if(path.startsWith('/api/identity/requests/')){
   const input=q.method()==='POST'?q.postDataJSON():undefined;
   if(input?.action==='confirm'){confirmations++;sent=input;}
   const r=await post(path,input,q.headers().authorization?.slice(7)??'');
   if(!r.ok)console.error('local route',path,r.status);
   return route.fulfill({status:r.status,json:await r.json()});
  }
  if(path==='/api/identity/config')return route.fulfill({json:{url:auth,publishableKey:'sb_publishable_fixture_only',providers:['facebook'],manualLinking:false}});
  if(path==='/api/identity/session')return route.fulfill({json:{status:'active',accountId:a.id,providers:['facebook']}});
  if(path==='/api/health/ready')return route.fulfill({json:{status:'ready'}});
  if(path==='/api/garage')return route.fulfill({json:{status:'ready',garageId:null,selectedVehicleId:null,vehicles:[],privateAvailable:true,catalog:{makes:[],models:[],variants:[]}}});
  return route.fulfill({status:path==='/api/admin/team'?403:404,json:{status:'unavailable'}});
 });
 await page.addInitScript(({token,subject})=>{
  localStorage.setItem('sb-dlgqnjsyseshrsetdvte-auth-token',JSON.stringify({access_token:token,refresh_token:'fixture-only',token_type:'bearer',
   expires_at:Math.floor(Date.now()/1000)+3600,expires_in:3600,user:{id:subject,aud:'authenticated',role:'authenticated',app_metadata:{provider:'facebook'},user_metadata:{},created_at:'2026-01-01T00:00:00Z'}}));
 },{token,subject:a.subject});
 await page.goto('http://127.0.0.1:4391/');
 const click=async name=>page.getByRole('button',{name,exact:true}).click();
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();
 await click('โปรไฟล์และบัญชีของฉัน');
 await page.getByRole('region',{name:'สถานะคำขอข้อมูลบัญชี'}).getByRole('button',{name:'ตรวจสอบขอบเขตคำขอ'}).last().click();
 const radios=page.getByLabel('ยกเลิกการบันทึกและเก็บประวัติเดิม');
 await radios.nth(0).click();await page.getByText(/เลือกแล้ว 1 จาก 2/).waitFor();
 await radios.nth(1).click();await page.getByText(/เลือกแล้ว 2 จาก 2/).waitFor();
 await click('ตรวจรายการก่อนยืนยัน');
 const panel=page.getByRole('region',{name:'ยืนยันหยุดบันทึก'});
 await panel.getByText(/รถส่วนตัวทดสอบ/).waitFor();
 const confirmButton=panel.getByRole('button',{name:'ยืนยันยกเลิกการบันทึก',exact:true});
 assert(await confirmButton.isDisabled());
 await click('กลับไปตรวจรายการ');
 assert.equal(confirmations,0);
 assert.equal(await status(a.vehicle),'ACTIVE');assert.equal(await status(extra),'ACTIVE');
 await click('ตรวจรายการก่อนยืนยัน');
 await panel.getByLabel('ฉันตรวจรายการและยืนยันสิทธิ์แล้ว').check();
 await confirmButton.click();
 await page.getByRole('region',{name:'ผลการยกเลิกการบันทึก'}).getByText(/ยกเลิกการบันทึกแล้ว 2 คัน.*บัญชียังไม่ถูกลบ/).waitFor();
 assert.equal(confirmations,1);
 const after=await service.intent(a,{requestId:a.requestId});
 assert.equal(after.body.unresolved,0);
 assert.equal(after.body.transferred,0);
 assert.deepEqual(after.body.receipt,{vehicles:2,drafts:0});
 assert.equal(after.body.vehicles.length,0);
 assert.equal(await page.getByText(/รอตรวจหลักฐานการเปลี่ยนสิทธิ์/).count(),0);
 await page.reload();
 await page.locator('header').getByRole('button',{name:'เพิ่มเติม',exact:true}).click();
 await click('โปรไฟล์และบัญชีของฉัน');
 await page.getByRole('region',{name:'สถานะคำขอข้อมูลบัญชี'}).getByRole('button',{name:'ตรวจสอบขอบเขตคำขอ'}).last().click();
 await page.getByRole('region',{name:'ผลการยกเลิกการบันทึก'}).getByText(/ยกเลิกการบันทึกแล้ว 2 คัน.*บัญชียังไม่ถูกลบ/).waitFor();
 assert.equal(await confirmButton.count(),0);assert.equal(confirmations,1);
 console.log('Receipt after page reload without repeated confirmation PASS');
 const replay=await post('/api/identity/requests/stop-recording',sent);
 assert.equal(replay.status,200);assert.equal((await replay.json()).status,'stopped');
 assert.equal((await post('/api/identity/requests/stop-recording',sent,'expired')).status,401);
 assert.equal(await status(a.vehicle),'ARCHIVED');assert.equal(await status(extra),'ARCHIVED');
 assert.equal(await status(b.vehicle),'ACTIVE');
 assert.equal(await json('(SELECT "valueKm" FROM scc."OdometerRecord" WHERE id=$1)',[meter]),45678);
 assert.equal(await json('(SELECT state FROM scc."DeletionRequest" WHERE id=$1)',[a.requestId]),'PENDING');
 assert.equal(await json('(SELECT status FROM scc."AppUser" WHERE id=$1)',[a.id]),'ACTIVE');
 assert.equal(await json('(SELECT count(*)::int FROM scc.account_stop_confirmation WHERE stopped_at IS NOT NULL)'),1);
 console.log('Mobile UI -> API -> restricted PostgreSQL: preview/back, explicit confirmation, two archived, history preserved, other car active, account not deleted, replay safe PASS');
 if(disable){
  await rc25?.stopped();
  const {verifyDisabled}=await import('./account-disable-scenario.mjs');
  await verifyDisabled({page,query,json,post,a,b,deviceSession,token2,foreignToken,status,meter,logoutCount:()=>signedOut});
  await rc25?.closed();
 }
}finally{
 await browser?.close();
 if(web)await new Promise(resolve=>web.httpServer.close(resolve));
 if(api)await new Promise(resolve=>api.close(resolve));
 await query('ROLLBACK').finally(()=>db.end());
}
