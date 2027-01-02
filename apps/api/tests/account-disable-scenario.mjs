// Run only within the rollback-only account-stop proof after both personal cars stop.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
export async function verifyDisabled({page,query,json,post,a,b,deviceSession,token2,foreignToken,status,meter,logoutCount}){
 const clearing=process.env.SCC_TEST_CLOSE_GPS==='1';
 const consent=clearing?{clearServerGps:true}:{};
 const endpoint='/api/identity/requests/deactivate';
 const read='/api/identity/requests/status';
 const device=randomUUID(),otherDevice=randomUUID();
 await query(`INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
  VALUES($1,$2,repeat('d',64),now()-interval '10 minutes',now()+interval '1 day'),
        ($3,$4,repeat('b',64),now()-interval '10 minutes',now()+interval '1 day')`,[device,a.id,otherDevice,b.id]);
 const phone=(id,k)=>json("scc.b09_durable_android_credential($1,repeat($2,64),'verify',NULL)",[id,k]);
 // Active driver (not owner) on a foreign vehicle: preserve car and second driver.
 const otherId=randomUUID(),otherSub=randomUUID(),otherSession=randomUUID();
 await query('INSERT INTO auth.users(id) VALUES($1)',[otherSub]);
 await query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[otherSession,otherSub]);
 const third=(await json('scc.identity_admit($1,$2)',[otherSub,otherSession])).accountId;
 assert(third);
 for(const rider of [a.id,third]){
  await query(`INSERT INTO scc.b09_personal_drive_invitation(vehicle_id,period_id,garage_id,owner_id,invitee_id,issued_at,starts_at,ends_at,accepted_at,no_expiry)
   SELECT "vehicleId",id,"garageId",$2,$3,now(),now(),now()+interval '1 day',now(),false FROM scc."VehicleOwnershipPeriod"
   WHERE "vehicleId"=$1 AND "endedAt" IS NULL`,[b.vehicle,b.id,rider]);
 }
 const liveDriver=id=>json('EXISTS(SELECT FROM scc.b09_personal_drive_invitation WHERE vehicle_id=$1 AND invitee_id=$2 AND accepted_at IS NOT NULL AND revoked_at IS NULL)',[b.vehicle,id]);
 assert(await liveDriver(a.id));assert(await liveDriver(third));
 await query(`INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt")
  SELECT $1,"vehicleId",id,"garageId",$2,$3,now(),now()+interval '1 hour' FROM scc."VehicleOwnershipPeriod"
  WHERE "vehicleId"=$4 AND "endedAt" IS NULL`,[otherId,a.id,device,b.vehicle]);
 const gps=process.env.SCC_TEST_CLOSE_GPS==='1'?await (await import('./account-gps-close.mjs')).seed({query,json,a,b,otherId,device,otherDevice}):null;
 await query('SAVEPOINT org');
 const org=randomUUID();
 await query(`INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES($1,'ORGANIZATION','Test company',$2,now())`,[org,a.id]);
 await query(`INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,status,"updatedAt") VALUES(gen_random_uuid(),$1,$2,'OWNER','ACTIVE',now())`,[org,a.id]);
 const orgHold=await post(endpoint,{action:'preview',...consent});
 assert.equal(orgHold.status,409);assert.equal((await orgHold.json()).reason,'organization');
 await query('ROLLBACK TO org');
 console.log('Organization controller without succession is held PASS');
 const actorState=()=>json('(SELECT status FROM scc."AppUser" WHERE id=$1)',[a.id]);
 assert(await phone(device,'d'));assert(await phone(otherDevice,'b'));
 assert.equal((await post(read,null,token2)).status,200);
 assert.equal((await json('scc.identity_admit($1,$2)',[a.subject,deviceSession])).status,'active');
 assert.equal((await post(endpoint,{action:'preview',userId:b.id})).status,400);
 const first=await (await post(endpoint,{action:'preview',...consent})).json();
 assert.equal(first.status,'preview');
 if(clearing){
  assert.equal((await post(endpoint,{action:'preview'})).status,403);
  assert.equal((await post(endpoint,{action:'confirm',confirmed:true,challenge:first.challenge})).status,403);
  assert.equal((await post(endpoint,{action:'confirm',confirmed:true,challenge:first.challenge,clearServerGps:false})).status,400);
  console.log('Old client and declined GPS intent cannot authorize purge PASS');
 }
 const accept=challenge=>({action:'confirm',confirmed:true,challenge,...consent});
 assert.equal((await post(endpoint,accept(first.challenge),token2)).status,409);
 assert.equal((await post(endpoint,accept(first.challenge),foreignToken)).status,409);
 assert.equal((await post(endpoint,{...accept(first.challenge),confirmed:false})).status,400);
 await query("UPDATE scc.account_deactivation SET valid_until=now()-interval '1 second'");
 assert.equal((await post(endpoint,accept(first.challenge))).status,409);
 assert.equal(await actorState(),'ACTIVE');
 const fresh=await (await post(endpoint,{action:'preview',...consent})).json();
 await query('SAVEPOINT new_car');
 assert.equal((await json("scc.personal_garage($1,$2,'create',$3,$4)",[a.subject,a.sessionId,randomUUID(),{nickname:'New car'}])).status,'ready');
 const blocked=await post(endpoint,accept(fresh.challenge));
 assert.equal(blocked.status,409);assert.equal((await blocked.json()).reason,'vehicles');
 await query('ROLLBACK TO new_car');
 if(gps)await gps.failure(()=>post(endpoint,accept(fresh.challenge)));
 await query('SAVEPOINT fail_second');
 await query(`CREATE FUNCTION pg_temp.fail_last_stage() RETURNS trigger LANGUAGE plpgsql AS $block$
 BEGIN IF NEW.status='DISABLED' THEN RAISE EXCEPTION 'isolated failure at last step'; END IF; RETURN NEW; END $block$;
 CREATE TRIGGER fail_last_stage BEFORE UPDATE OF status ON scc."AppUser" FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_last_stage();`);
 assert.equal((await post(endpoint,accept(fresh.challenge))).status,503);
 assert(await phone(device,'d'));assert.equal(await actorState(),'ACTIVE');
 assert.equal(await json('(SELECT confirmed_at IS NULL FROM scc.account_deactivation WHERE actor=$1)',[a.id]),true);
 await query('ROLLBACK TO fail_second');
 console.log('Recheck ownership, distinct session and user, expiry, failed disable rolls back device and account PASS');
 const panel=page.getByRole('region',{name:'ปิดใช้งานบัญชี'});
 const start=panel.getByRole('button',{name:'ตรวจก่อนปิดบัญชี'});
 await start.click();
 const confirm=panel.getByRole('button',{name:'ยืนยันปิดใช้งานบัญชี'});
 await confirm.waitFor();assert(await confirm.isDisabled());
 await panel.getByRole('button',{name:'ยังไม่ปิดบัญชี'}).click();
 assert.equal(await actorState(),'ACTIVE');
 await start.click();
 if(clearing)await panel.getByText(/ไม่ลบข้อมูลในโทรศัพท์/).waitFor();
 await panel.getByLabel('ฉันต้องการปิดบัญชีนี้ทุกอุปกรณ์').check();
 await confirm.click();
 await page.getByText(process.env.SCC_TEST_LOGOUT_DENIED==='1'?/ยังยืนยันการออกจากระบบของผู้ให้บริการทุกอุปกรณ์ไม่ได้/:/ปิดใช้งานบัญชีและออกจากระบบทุกอุปกรณ์แล้ว/).first().waitFor();
 assert.equal(logoutCount(),1);
 assert.equal(await actorState(),'DISABLED');
 if(gps)await gps.done();
 for(const sig of [undefined,token2]){
  assert.equal((await post(read,null,sig)).status,401);
  assert.equal((await post(endpoint,{action:'preview',...consent},sig)).status,401);
 }
 assert.equal((await post(read,null,foreignToken)).status,200);
 const later=randomUUID();
 await query('INSERT INTO auth.sessions(id,user_id) VALUES($1,$2)',[later,a.subject]);
 for(const sid of [a.sessionId,deviceSession,later]){
  assert.equal((await json('scc.identity_admit($1,$2)',[a.subject,sid])).status,'denied');
  assert.equal(await json('scc.session_account_enabled_v1($1,$2)',[a.subject,sid]),false);
 }
 assert.equal(await phone(device,'d'),null);assert(await phone(otherDevice,'b'));
 assert.equal(await json('(SELECT "revokedAt" IS NOT NULL FROM scc."DurableAndroidDevice" WHERE id=$1)',[device]),true);
 assert.equal(await json('(SELECT "valueKm" FROM scc."OdometerRecord" WHERE id=$1)',[meter]),45678);
 assert.equal(await status(a.vehicle),'ARCHIVED');assert.equal(await status(b.vehicle),'ACTIVE');
 assert.equal(await json('(SELECT state FROM scc."DeletionRequest" WHERE id=$1)',[a.requestId]),'PENDING');
 assert.equal(await json('(SELECT count(*)::int FROM scc."AppUser" WHERE "authSubject"=$1)',[a.subject]),1);
 assert.equal(await liveDriver(a.id),false);assert.equal(await liveDriver(third),true);
 assert.equal(await json('EXISTS(SELECT FROM scc."PersonalLocationShare" WHERE id=$1 AND "stoppedAt" IS NOT NULL)',[otherId]),true);
 console.log('Driver grant and active GPS share ended; other driver retained, owner vehicle unaffected PASS');
 console.log('Deactivate: UI -> server -> database, global logout mock, two sessions plus new sign-in denied, Android device denied, history and foreign account preserved PASS');
}
