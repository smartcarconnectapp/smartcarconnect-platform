BEGIN;
DO $test$
DECLARE
 t timestamptz:=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 guest_subj uuid:=gen_random_uuid(); guest_sid uuid:=gen_random_uuid(); guest uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); other_d uuid:=gen_random_uuid();
 s uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid(); s3 uuid:=gen_random_uuid(); proof text:=repeat('a',64); other text:=repeat('b',64);
 payload jsonb; snapshot jsonb; cancelledAt timestamptz; anchor uuid:=gen_random_uuid(); recent uuid:=gen_random_uuid(); second_fix uuid:=gen_random_uuid();
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(subj),(guest_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(guest_sid,guest_subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(guest,guest_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','personal fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t),(gen_random_uuid(),g,guest,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,usr,proof,t-interval '1 minute',t+interval '1 day'),(other_d,guest,other,t-interval '1 minute',t+interval '1 day');
 IF scc.b09_personal_phone_location(d,proof,'start',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(d,other,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(other_d,other,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'missing consent, invalid credential, or viewer scope allowed'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.b09_personal_phone_location(d,proof,'start',s2,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'owner Start or overlapping session failure'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'permit',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'permit failed'; END IF;
 -- Back-date this authorized synthetic share only so the pacing test does not sleep a minute.
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '3 minutes',"endsAt"=t+interval '7 hours' WHERE id=s;
 PERFORM pg_sleep(0.008);
 payload:=jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '65 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.25,'longitude',100.2,'accuracyMeters',8);
 IF scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload||'{"occurredAt":"2001-01-01T00:00:00.000Z"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload||'{"latitude":91}')->>'status' IS DISTINCT FROM 'invalid'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload)->>'replayed' IS DISTINCT FROM 'false'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload)->>'replayed' IS DISTINCT FROM 'true'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload||'{"latitude":14}')->>'status' IS DISTINCT FROM 'conflict'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,jsonb_set(payload,'{eventId}',to_jsonb(gen_random_uuid())))->>'status' IS DISTINCT FROM 'rate_limited'
 THEN RAISE EXCEPTION 'location ingestion, replay, or cadence fixture failed'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload||jsonb_build_object(
   'eventId',second_fix,'occurredAt',to_char((t-interval '5 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')))->>'replayed' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION '60-second point was not admitted'; END IF;
 snapshot:=scc.b09_owner_location_with_personal(subj,sid,v,p,g);
 IF snapshot->>'sharingState' IS DISTINCT FROM 'sharing' OR (snapshot#>>'{latest,latitude}')::numeric IS DISTINCT FROM 15.25
 OR scc.b09_owner_location_with_personal(guest_subj,guest_sid,v,p,g) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_owner_location_with_personal(subj,guest_sid,v,p,g) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'owner read or isolation failure'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'stop',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.b09_personal_phone_location(d,proof,'permit',s,v,p,g,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(d,proof,'ingest',s,v,p,g,payload)->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(d,proof,'start',s,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_owner_location_with_personal(subj,sid,v,p,g)->'latest' IS DISTINCT FROM 'null'::jsonb
 OR (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=s)<>2
 THEN RAISE EXCEPTION 'Stop, retry after Stop, or read suppression failed'; END IF;
 IF scc.b09_personal_phone_location(d,proof,'start',s3,v,p,g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second share on registered handset failed'; END IF;
 cancelledAt:=clock_timestamp();
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=cancelledAt WHERE id=d;
 IF scc.b09_personal_phone_location(d,proof,'ingest',s3,v,p,g,payload)->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_owner_location_with_personal(subj,sid,v,p,g)->>'sharingState' IS DISTINCT FROM 'stopped'
 THEN RAISE EXCEPTION 'revoked handset still admitted'; END IF;
 IF has_table_privilege('scc_app_login','scc."PersonalLocationPoint"','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege('scc_app_login','scc.b09_personal_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b09_owner_location_with_personal(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected live grants'; END IF;

 INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(s,anchor,t-interval '7 days 1 minute',t-interval '7 days 1 minute',t-interval '6 days',1,1,8),
       (s,recent,t-interval '6 days 23 hours',t-interval '6 days 23 hours',t-interval '5 days',1,1,8);
 INSERT INTO scc.stationary_notice(share_id,anchor_event_id,observed_minutes,observed_at)
 VALUES(s,anchor,20,t-interval '7 days');
 INSERT INTO scc.location_gap_notice(share_id,silence_from,observed_at,observed_minutes)
 VALUES(s,t-interval '8 days 20 minutes',t-interval '8 days',20);
 IF scc.b09_expire_personal_location_points()<>1 THEN RAISE EXCEPTION 'wrong seven-day cutoff'; END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" WHERE "eventId"=anchor)
 OR NOT EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" WHERE "eventId"=recent)
 OR NOT EXISTS(SELECT 1 FROM scc.stationary_notice WHERE share_id=s AND anchor_event_id=anchor)
 OR NOT EXISTS(SELECT 1 FROM scc.location_gap_notice WHERE share_id=s)
 OR EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role_name
    WHERE has_function_privilege(role_name,'scc.b09_expire_personal_location_points()','EXECUTE'))
 THEN RAISE EXCEPTION 'retention crossed its boundary or lost notice history'; END IF;
 IF scc.b09_expire_personal_location_points()<>0 THEN RAISE EXCEPTION 'non-idempotent raw purge'; END IF;
 RAISE NOTICE 'M66 one-minute cadence, burst rejection, Stop, seven-day retention and independent alerts PASS';
END $test$;
ROLLBACK;