// Invoked only inside account-stop-isolated's loopback transaction. No production connection.
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
export async function seed({query,json,a,b,otherId,device,otherDevice}){
 assert.equal(await json("inet_server_addr()='127.0.0.1'::inet AND current_database()='scc' AND current_setting('scc.synthetic',true)=$1",[process.env.SCC_FIXTURE_PROOF]),true);
 const legacy=await json("current_setting('scc.legacy_fixture',true)='1'");
 const trialPhone=randomUUID(),otherPhone=randomUUID();
 const legacyPoint=id=>query('INSERT INTO scc.b09_owner_sample(phone_id,event_id) VALUES($1,gen_random_uuid())',[id]);
 if(legacy)for(const [id,user] of [[trialPhone,a.id],[otherPhone,b.id]]){
  const trial=randomUUID();
  await query('INSERT INTO scc.b09_owner_trial(id,user_id) VALUES($1,$2)',[trial,user]);
  await query('INSERT INTO scc.b09_owner_phone(id,trial_id) VALUES($1,$2)',[id,trial]);
  await legacyPoint(id);
 }
 const mine=randomUUID(),theirs=randomUUID();
 for(const [id,actor,d,car] of [[mine,a.id,device,a.vehicle],[theirs,b.id,otherDevice,b.vehicle]]){
  await query(`INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
    SELECT $1,"vehicleId",id,"garageId",$2,$3,now()-interval '8 minutes',now()+interval '1 hour',now()-interval '4 minutes'
    FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=$4 ORDER BY "startedAt" DESC LIMIT 1`,[id,actor,d,car]);
 }
 const insert=id=>query(`INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT id,gen_random_uuid(),"startedAt","startedAt","startedAt"+interval '1 day',15,100,8 FROM scc."PersonalLocationShare" WHERE id=$1`,[id]);
 for(const id of [mine,theirs,otherId])assert.equal((await insert(id)).rowCount,1);
 await query('INSERT INTO scc.gps_edge_share_consent(share_id,consented_at,version) SELECT id,"startedAt",1 FROM scc."PersonalLocationShare" WHERE id=$1 OR id=$2',[mine,otherId]);
 await query(`INSERT INTO scc.gps_mileage_endpoint_v1(vehicle_id,period_id,share_id,at,lat,lon,acc)
 SELECT "vehicleId","periodId",id,"startedAt",15,100,8 FROM scc."PersonalLocationShare" WHERE id=$1`,[otherId]);
 const count=id=>json('(SELECT count(*)::int FROM scc."PersonalLocationPoint" WHERE "shareId"=$1)',[id]);
 const endpoint=()=>json('EXISTS(SELECT FROM scc.gps_mileage_endpoint_v1 WHERE share_id=$1)',[otherId]);
 // Seed the platform's B00 fixture without its outer transaction or its assertions.
 const fixture=await readFile(new URL('../../../prisma/tests/b00-telemetry-scope.sql',import.meta.url),'utf8');
 const begin=fixture.indexOf("DO $test$"),end=fixture.indexOf("RAISE NOTICE 'PASS separate hardware");
 assert(begin>0&&end>begin&&fixture.slice(begin,end).includes('RETURNING * INTO row_m;'));
 await query("select set_config('scc.fixture_actor',$1,true)",[a.id]);
 const setup=fixture.slice(begin,end).replace('d uuid:=gen_random_uuid();',"d uuid:=current_setting('scc.fixture_actor')::uuid;").replace('(u,t),(d,t),(other,t)','(u,t),(other,t)');
 assert(!setup.includes('(d,t)')&&setup.includes("current_setting('scc.fixture_actor')"));
 await query(setup+"END $test$;");
 const sources=async()=> (await query('SELECT "sourceKind" FROM scc."TelemetryObservation" ORDER BY "sourceKind"::text')).rows.map(r=>r.sourceKind);
 assert.deepEqual(await sources(),['HARDWARE','PERSONAL_PHONE']);
 for(const f of ['closed_gps_fence_v1']){
  assert.equal(await json("has_function_privilege('scc_app_login',$1,'EXECUTE')",['scc.'+f+'()']),false);
 }
 return {
  async failure(confirm){
   assert.equal(await count(mine),1);assert.equal(await count(otherId),1);
   await query('SAVEPOINT gps_error');
   await query(`CREATE FUNCTION pg_temp.fail_purge() RETURNS trigger LANGUAGE plpgsql AS $x$
   BEGIN RAISE EXCEPTION 'isolated purge failure'; END $x$;
   CREATE TRIGGER fail_purge BEFORE DELETE ON scc."PersonalLocationPoint" FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_purge();`);
   assert.equal((await confirm()).status,503);
   assert.equal(await count(mine),1);assert.equal(await count(otherId),1);assert(await endpoint());
   assert.equal(await json('(SELECT status FROM scc."AppUser" WHERE id=$1)',[a.id]),'ACTIVE');
   assert.equal(await json('(SELECT confirmed_at IS NULL FROM scc.account_deactivation WHERE actor=$1)',[a.id]),true);
   await query('ROLLBACK TO gps_error');
   console.log('GPS pending/preview kept both shares; forced purge failure rolled back account, receipt, endpoint and points PASS');
  },
  async done(){
   assert.equal(await count(mine),0);assert.equal(await count(otherId),0);
   assert.equal(await count(theirs),1);assert.equal(await endpoint(),false);
   assert(await json('EXISTS(SELECT FROM scc.gps_mileage_round_v1 WHERE share_id=$1)',[otherId]));
   for(const id of [mine,otherId]){
    await query('SAVEPOINT gps_replay');
    await assert.rejects(insert(id),{code:'42501'});
    await query('ROLLBACK TO gps_replay');
    assert.equal(await count(id),0);
   }
   assert.deepEqual(await sources(),['HARDWARE']);
   const seeded=await query(`INSERT INTO scc.gps_mileage_endpoint_v1(vehicle_id,period_id,share_id,at,lat,lon,acc)
    SELECT "vehicleId","periodId",id,"startedAt",15,100,8 FROM scc."PersonalLocationShare" WHERE id=$1`,[otherId]);
   assert.equal(seeded.rowCount,0);assert.equal(await endpoint(),false);
   if(legacy){
    assert.equal(await json('(SELECT count(*)::int FROM scc.b09_owner_sample WHERE phone_id=$1)',[trialPhone]),0);
    assert.equal(await json('(SELECT count(*)::int FROM scc.b09_owner_sample WHERE phone_id=$1)',[otherPhone]),1);
    await query('SAVEPOINT legacy_replay');await assert.rejects(legacyPoint(trialPhone),{code:'42501'});
    await query('ROLLBACK TO legacy_replay');
    console.log('Optional trial relation fixture: foreign sample retained and closed phone replay blocked PASS');
   }
   console.log('B00 phone cleared, hardware retained, stale GPS endpoint reseed prevented PASS');
   console.log('GPS removed archived and driver points, endpoint gone, other driver retained, delayed events rejected PASS');
  }
 };
}
