\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); subj uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 stranger uuid:=gen_random_uuid(); stranger_session uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 secret text:=repeat('a',64); events jsonb:='[]'; reply jsonb; notice uuid; stamp timestamptz; n int; ticket_id uuid; key text:=repeat('A',87); endpoint text:='https://fcm.googleapis.com/fcm/send/speed-owner-fixture';
BEGIN
 INSERT INTO auth.users(id) VALUES(subj),(stranger);
 INSERT INTO auth.sessions(id,user_id) VALUES(sess,subj),(stranger_session,stranger);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(gen_random_uuid(),stranger,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','speed fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,usr,secret,t-interval '10 minutes',t+interval '1 day');
 IF scc.gps_speed_owner_v1(subj,sess,'PERSONAL',v,p,g,'get',NULL,NULL,NULL)->>'enabled' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'default should be off';END IF;
 IF scc.gps_speed_owner_v1(stranger,stranger_session,'PERSONAL',v,p,g,'set',100,true,NULL)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign user configured vehicle';END IF;
 IF scc.gps_speed_owner_v1(subj,sess,'PERSONAL',v,p,g,'set',100,true,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner set failed';END IF;
 -- Only synthetic time adjustment; actual users never backdate preference.
 UPDATE scc.gps_speed_pref SET changed_at=t-interval '5 minutes' WHERE period_id=p;
 IF scc.gps_edge_start_v1('personal',d,secret,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'start failed';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '5 minutes',"endsAt"=t+interval '7 hours' WHERE id=s;
 IF scc.gps_speed_permit_v1('personal',d,secret,s,v,p,g)->>'edgeSpeedVersion' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'capability missing';END IF;
 IF scc.gps_speed_permit_v1('personal',d,repeat('b',64),s,v,p,g)->>'edgeSpeedVersion' IS NOT NULL THEN RAISE EXCEPTION 'wrong credential capability';END IF;
 FOR i IN 0..3 LOOP
  stamp:=t-interval '60 seconds'+i*interval '15 seconds';
  events:=events||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char(stamp AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.0+i*.005,'longitude',100.0,'accuracyMeters',5,'speedMps',36,'speedAccuracyMps',0.5));
 END LOOP;
 IF scc.gps_speed_batch_v1('personal',d,repeat('b',64),s,v,p,g,jsonb_build_object('events',events))->>'status' IS DISTINCT FROM 'denied' OR EXISTS(SELECT FROM scc.gps_speed_notice WHERE share_id=s) THEN RAISE EXCEPTION 'unauthorized incident';END IF;
 reply:=scc.gps_speed_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',events));
 IF reply->>'accepted' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'GPS admission %',reply;END IF;
 SELECT id INTO notice FROM scc.gps_speed_notice WHERE share_id=s;
 IF notice IS NULL OR (SELECT count(*) FROM scc.gps_speed_notice WHERE share_id=s)<>1 THEN RAISE EXCEPTION 'continuous overspeed missing';END IF;
 reply:=scc.gps_speed_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',events));
 IF reply->>'replayed' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_speed_notice WHERE share_id=s)<>1 THEN RAISE EXCEPTION 'replay duplicate';END IF;
 reply:=scc.gps_speed_owner_v1(subj,sess,NULL,NULL,NULL,NULL,'inbox',NULL,NULL,NULL);
 IF jsonb_array_length(reply->'events')<>1 OR reply#>>'{events,0,id}'<>notice::text THEN RAISE EXCEPTION 'owner inbox %',reply;END IF;
 IF jsonb_array_length(scc.gps_speed_owner_v1(stranger,stranger_session,NULL,NULL,NULL,NULL,'inbox',NULL,NULL,NULL)->'events')<>0 OR
 scc.gps_speed_owner_v1(stranger,stranger_session,NULL,NULL,NULL,NULL,'ack',NULL,NULL,notice)->>'status'<>'denied' THEN RAISE EXCEPTION 'notice cross-account';END IF;
 IF scc.gps_speed_owner_v1(subj,sess,NULL,NULL,NULL,NULL,'ack',NULL,NULL,notice)->>'status'<>'ready' THEN RAISE EXCEPTION 'ack failed';END IF;
 IF scc.gps_speed_owner_v1(subj,sess,NULL,NULL,NULL,NULL,'ack',NULL,NULL,notice)->>'status'<>'ready' OR (SELECT count(*) FROM scc.gps_speed_notice_ack WHERE notice_id=notice)<>1 THEN RAISE EXCEPTION 'ack replay';END IF;
 IF scc.gps_speed_push_owner_v1(subj,sess,'register',endpoint,key)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'push registration';END IF;
 IF scc.gps_speed_push_owner_v1(stranger,stranger_session,'register',endpoint,key)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'endpoint takeover';END IF;
 SELECT ticket INTO ticket_id FROM scc.gps_speed_push_claim_v1(s,key);
 IF ticket_id IS NULL OR scc.gps_speed_push_recheck_v1(ticket_id,key) IS DISTINCT FROM endpoint THEN RAISE EXCEPTION 'push claim/recheck';END IF;
 PERFORM scc.gps_speed_push_finish_v1(ticket_id,'accepted');
 IF EXISTS(SELECT FROM scc.gps_speed_push_claim_v1(s,key)) THEN RAISE EXCEPTION 'push duplicate';END IF;
 IF scc.gps_speed_push_owner_v1(subj,sess,'revoke',endpoint,key)->>'registered' IS DISTINCT FROM 'false' OR scc.gps_speed_push_recheck_v1(ticket_id,key) IS NOT NULL THEN RAISE EXCEPTION 'push revoke';END IF;
 IF scc.b09_personal_phone_location(d,secret,'stop',s,v,p,g,'{}')->>'status'<>'ready' OR
 scc.gps_speed_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',events))->>'status'<>'denied' THEN RAISE EXCEPTION 'stop ignored';END IF;
 IF scc.gps_speed_leg_v1(15,100,5,15.005,100,31,15,NULL,NULL) IS NOT NULL OR scc.gps_speed_leg_v1(15,100,5,15.005,100,5,61,NULL,NULL) IS NOT NULL THEN RAISE EXCEPTION 'unknown quality/gap accepted';END IF;
 IF (scc.gps_speed_leg_v1(15,100,5,15,100,5,15,NULL,NULL)->>'low')::numeric<>0 THEN RAISE EXCEPTION 'stationary jitter';END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) rol WHERE has_table_privilege(rol,'scc.gps_speed_notice','SELECT') OR has_table_privilege(rol,'scc.gps_speed_pref','SELECT')) THEN RAISE EXCEPTION 'private table exposed';END IF;
 RAISE NOTICE 'M93 personal speed: configured only, actual batch admitted, consecutive speed, one notice, replay, owner ack, denied scope, stop, unknown, separate push claim/revoke, ACL PASS';
END $test$;
ROLLBACK;
