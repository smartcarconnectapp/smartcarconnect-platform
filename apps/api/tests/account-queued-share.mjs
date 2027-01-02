// Run only from account-stop-isolated.mjs inside its fresh loopback transaction.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';

export async function queuedShare({query,json,a}){
 assert.equal(await json("inet_server_addr()='127.0.0.1'::inet AND current_database()='scc' AND current_setting('scc.synthetic',true)=$1",[process.env.SCC_FIXTURE_PROOF]),true);
 const device=randomUUID(),share=randomUUID(),digest='e'.repeat(64);
 await query(`INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
   VALUES($1,$2,$3,now()-interval '30 minutes',now()+interval '1 day')`,[device,a.id,digest]);
 const {p,g}= (await query('SELECT id p,"garageId" g FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=$1 AND "endedAt" IS NULL',[a.vehicle])).rows[0];
 const scope=[device,digest,share,a.vehicle,p,g];
 const send=async(kind,events)=>json("scc."+kind+"('personal',$1,$2,$3,$4,$5,$6,$7::jsonb)",[...scope,JSON.stringify({events})]);
 const start=await json("scc.gps_edge_start_v1('personal',$1,$2,$3,$4,$5,$6,$7::jsonb)",[...scope,JSON.stringify({consent:true,permission:true,archiveConsent:true})]);
 assert.equal(start.status,'ready');
 await query(`UPDATE scc."PersonalLocationShare" SET "startedAt"=now()-interval '25 minutes',"endsAt"=now()+interval '7 hours' WHERE id=$1`,[share]);
 await query(`UPDATE scc.gps_edge_share_consent SET consented_at=now()-interval '25 minutes' WHERE share_id=$1`,[share]);
 const anchor=Number(await json("extract(epoch from statement_timestamp())*1000"));
 const point=age=>({eventId:randomUUID(),occurredAt:new Date(anchor-age*1000).toISOString(),latitude:15,longitude:100,accuracyMeters:7});
 const live=[point(20)],backlog=[point(1200),point(1185),point(690)];
 const late=[point(500)];
 assert.equal((await send('gps_edge_batch_v1',live)).accepted,1);
 await query(`UPDATE scc."PersonalLocationPoint" SET "receivedAt"=statement_timestamp()-interval '13 seconds' WHERE "shareId"=$1`,[share]);
 assert.equal((await send('gps_offline_batch_v1',backlog)).accepted,3);
 assert.equal((await send('gps_offline_batch_v1',backlog)).replayed,3);
 const counts=async()=> (await query('SELECT count(*)::int AS n,count(*) FILTER(WHERE offline_history)::int AS history FROM scc."PersonalLocationPoint" WHERE "shareId"=$1',[share])).rows[0];
 const retained=async()=>assert.deepEqual(await counts(),{n:4,history:3});
 await retained();
 return {
  async stopped(){
   await retained();
   assert.equal((await send('gps_offline_batch_v1',late)).status,'denied');
   await retained();
   console.log('RC25 stopped: pending queue rejected, prior 1 live + 3 backfills preserved PASS');
  },
  async closed(){
   assert.deepEqual(await counts(),{n:0,history:0});
   for(const events of [backlog,late])assert.equal((await send('gps_offline_batch_v1',events)).status,'denied');
   assert.equal((await send('gps_edge_batch_v1',live)).status,'denied');
   assert.deepEqual(await counts(),{n:0,history:0});
   console.log('RC25 closed: no stored points, stale backfill, lost-receipt replay and late live write rejected PASS');
  }
 };
}
