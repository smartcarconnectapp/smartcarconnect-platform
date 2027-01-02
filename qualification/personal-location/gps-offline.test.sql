BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'loopback only'; END IF; END $guard$;
SET LOCAL ROLE scc_migration_login;
\ir gps-offline.candidate.sql
RESET ROLE;
DO $test$
DECLARE
 t timestamptz:=clock_timestamp(); subj uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 proof text:=repeat('a',64); events jsonb:='[]'; reply jsonb; evt jsonb; second jsonb; i int;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','isolated synthetic',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,usr,proof,t-interval '130 minutes',t+interval '1 day');
 IF scc.b09_personal_phone_location(d,proof,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'legacy start failed'; END IF;
 IF scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'legacy share adopted without new consent'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'stop',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'legacy stop failed'; END IF;
 s:=gen_random_uuid();
 IF scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":false}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'edge start consent/idempotency failed'; END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '125 minutes',"endsAt"=t+interval '5 hours' WHERE id=s;
 UPDATE scc.gps_edge_share_consent SET consented_at=t-interval '124 minutes' WHERE share_id=s;
 evt:=jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.25,'longitude',100.2,'accuracyMeters',8);
 second:=evt||jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 IF scc.gps_offline_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(second)))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'history before live';END IF;
 reply:=scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(evt)));
 IF reply->>'accepted' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'live not accepted %',reply; END IF;
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(second)))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'legacy age gate'; END IF;
 IF scc.gps_offline_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(second)))->>'status' IS DISTINCT FROM 'rate_limited' THEN RAISE EXCEPTION 'flood gate'; END IF;
 FOR i IN 0..29 LOOP
  -- Advance the synthetic receipt window instead of waiting ten seconds per batch.
  UPDATE scc."PersonalLocationPoint" SET "receivedAt"=t-interval '12 seconds' WHERE "shareId"=s;
  SELECT jsonb_agg(evt||jsonb_build_object('eventId',gen_random_uuid(),'latitude',15.20+tick*0.0001,'occurredAt',to_char((t-interval '120 minutes 15 seconds'+tick*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY tick)
   INTO events FROM generate_series(i*16,i*16+15) tick;
  reply:=scc.gps_offline_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events));
  IF reply->>'accepted' IS DISTINCT FROM '16' THEN RAISE EXCEPTION 'history batch % %',i,reply; END IF;
  reply:=scc.gps_offline_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events));
  IF reply->>'replayed' IS DISTINCT FROM '16' THEN RAISE EXCEPTION 'lost receipt retry'; END IF;
 END LOOP;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=s)<>481 OR (SELECT "eventId"::text FROM scc."PersonalLocationPoint" WHERE "shareId"=s ORDER BY "occurredAt" DESC LIMIT 1) IS DISTINCT FROM evt->>'eventId' THEN RAISE EXCEPTION 'live regressed or duplicate'; END IF;
 IF scc.gps_offline_batch_v1('personal',gen_random_uuid(),proof,s,v,p,g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong phone'; END IF;
 UPDATE scc."PersonalLocationShare" SET "stoppedAt"=clock_timestamp() WHERE id=s;
 IF scc.gps_offline_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'closed round'; END IF;
 RAISE NOTICE 'OFFLINE_2H_480_PLUS_LIVE_REPLAY_STOP_PASS';
END $test$;
ROLLBACK;
