BEGIN;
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
 VALUES(d,usr,proof,t-interval '10 minutes',t+interval '1 day');
 IF scc.b09_personal_phone_location(d,proof,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'legacy start failed'; END IF;
 IF scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'legacy share adopted without new consent'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'stop',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'legacy stop failed'; END IF;
 s:=gen_random_uuid();
 IF scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":false}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.gps_edge_start_v1('personal',d,proof,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'edge start consent/idempotency failed'; END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '5 minutes',"endsAt"=t+interval '7 hours' WHERE id=s;
 FOR i IN 0..3 LOOP
  events:=events||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),
   'occurredAt',to_char((t-interval '60 seconds'+i*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
   'latitude',15.25,'longitude',100.2,'accuracyMeters',8));
 END LOOP;
 IF scc.gps_edge_batch_v1('personal',d,repeat('b',64),s,v,p,g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong credential'; END IF;
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,gen_random_uuid(),g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong period'; END IF;
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_set(events,'{3,latitude}','91')))->>'status' IS DISTINCT FROM 'invalid'
 OR EXISTS(SELECT FROM scc."PersonalLocationPoint" WHERE "shareId"=s) THEN RAISE EXCEPTION 'partial invalid insert'; END IF;
 reply:=scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events));
 IF reply->>'status'<>'ready' OR reply->>'accepted'<>'4' OR reply->>'replayed'<>'0' THEN RAISE EXCEPTION 'four fixes not admitted %',reply->>'status'; END IF;
 reply:=scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events));
 IF reply->>'accepted'<>'0' OR reply->>'replayed'<>'4' OR (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=s)<>4 THEN RAISE EXCEPTION 'exact replay duplicates'; END IF;
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_set(events,'{0,latitude}','14')))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'changed replay accepted'; END IF;
 evt:=events->0||jsonb_build_object('eventId',gen_random_uuid());
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(evt)))->>'status' IS DISTINCT FROM 'rate_limited' THEN RAISE EXCEPTION 'burst accepted'; END IF;
 -- Legacy writer still rejects closer than 45 seconds (same share).
 IF scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,evt)->>'status' IS DISTINCT FROM 'rate_limited' THEN RAISE EXCEPTION 'legacy guard changed'; END IF;
 second:=events->3||jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '1 second') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(second)))->>'status' IS DISTINCT FROM 'rate_limited' THEN RAISE EXCEPTION 'request burst allowed'; END IF;
 -- In the synthetic fixture only, advance request pacing without sleeping; 40m is not trusted as a stop.
 UPDATE scc."PersonalLocationPoint" SET "receivedAt"=t-interval '11 seconds' WHERE "shareId"=s;
 IF scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',jsonb_build_array(second||'{"accuracyMeters":40}'::jsonb)))->>'status' IS DISTINCT FROM 'ready'
 OR EXISTS(SELECT FROM scc.stationary_episode WHERE share_id=s AND NOT alerted) THEN RAISE EXCEPTION 'edge low quality accumulated stop evidence'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'stop',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' OR
 scc.gps_edge_batch_v1('personal',d,proof,s,v,p,g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'stop ignored'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role_name
 WHERE has_function_privilege(role_name,'scc.gps_edge_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE'))
 THEN RAISE EXCEPTION 'batch not closed'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role_name WHERE has_function_privilege(role_name,'scc.gps_edge_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')) THEN RAISE EXCEPTION 'edge start not closed'; END IF;
 RAISE NOTICE 'M90 synthetic personal batch: four events, replay, atomic malformed, wrong scope, legacy cadence, request burst, stop, closed ACL PASS';
END $test$;
ROLLBACK;
