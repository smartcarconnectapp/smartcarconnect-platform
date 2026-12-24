\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
ALTER TABLE scc."PersonalLocationPoint" ENABLE TRIGGER scc_stationary_after_accepted_fix;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); base timestamptz:=t-interval '2 hours'; subj uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 stranger uuid:=gen_random_uuid(); stranger_session uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 secret text:=repeat('c',64); zones jsonb; z1 uuid:=gen_random_uuid();z2 uuid:=gen_random_uuid();z3 uuid:=gen_random_uuid(); stamp timestamptz; r jsonb; n uuid; ticket_id uuid; endpoint text:='https://fcm.googleapis.com/fcm/send/stop-fixture'; key text:=repeat('A',87); batch jsonb:='[]';
BEGIN
 INSERT INTO auth.users(id) VALUES(subj),(stranger);
 INSERT INTO auth.sessions(id,user_id) VALUES(sess,subj),(stranger_session,stranger);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(gen_random_uuid(),stranger,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','mission fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,usr,secret,t-interval '3 hours',t+interval '1 day');
 zones:=jsonb_build_array(jsonb_build_object('id',z1,'label','Hotel A','latitude',15,'longitude',100,'radiusMeters',100,'dwellMinutes',5,'notifyOverrun',false),
  jsonb_build_object('id',z2,'label','Hotel B','latitude',15.02,'longitude',100,'radiusMeters',100,'dwellMinutes',10,'notifyOverrun',false),
  jsonb_build_object('id',z3,'label','Hotel C','latitude',15.04,'longitude',100,'radiusMeters',100,'dwellMinutes',5,'notifyOverrun',true));
 IF scc.gps_mission_owner_v1(stranger,stranger_session,'PERSONAL',v,p,g,'set',zones)->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign owner';END IF;
 IF scc.gps_mission_owner_v1(subj,sess,'PERSONAL',v,p,g,'set',jsonb_build_array(zones->0,zones->0))->>'status'<>'invalid' THEN RAISE EXCEPTION 'duplicate zone';END IF;
 IF scc.gps_mission_owner_v1(subj,sess,'PERSONAL',v,p,g,'set',zones)->>'status'<>'ready' THEN RAISE EXCEPTION 'owner config';END IF;
 IF scc.owner_stationary_alerts(subj,sess,'PERSONAL',v,p,g,'set',5,true)->>'status'<>'ready' THEN RAISE EXCEPTION 'outside setting';END IF;
 -- Backdate only the synthetic policy/lease. All fixtures have real monotonic event and receipt times relative to the test clock.
 UPDATE scc.gps_mission_policy SET changed_at=base WHERE period_id=p;
 UPDATE scc.stationary_pref SET changed_at=base WHERE period_id=p;
 IF scc.gps_edge_start_v1('personal',d,secret,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status'<>'ready' THEN RAISE EXCEPTION 'start';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=base,"endsAt"=t+interval '5 hours' WHERE id=s;
 FOR i IN 0..4 LOOP
  stamp:=base+make_interval(mins=>1+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15,100,5);
 END LOOP;
 IF EXISTS(SELECT FROM scc.stationary_notice WHERE share_id=s) THEN RAISE EXCEPTION 'Hotel A false alert';END IF;
 FOR i IN 0..4 LOOP
  stamp:=base+make_interval(mins=>15+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.02,100,5);
 END LOOP;
 IF EXISTS(SELECT FROM scc.stationary_notice WHERE share_id=s) THEN RAISE EXCEPTION 'Hotel B false alert';END IF;
 FOR i IN 0..4 LOOP
  stamp:=base+make_interval(mins=>29+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.04,100,5);
 END LOOP;
 SELECT id INTO n FROM scc.stationary_notice WHERE share_id=s AND mission_label='Hotel C';
 IF n IS NULL OR (SELECT count(*) FROM scc.stationary_notice WHERE share_id=s)<>1 THEN RAISE EXCEPTION 'Hotel C optional overrun missing or duplicated';END IF;
 r:=scc.gps_mission_inbox_v1(subj,sess,NULL,NULL);
 IF r#>>'{events,0,missionLabel}'<>'Hotel C' OR r#>>'{events,0,missionThresholdMinutes}'<>'5' THEN RAISE EXCEPTION 'mission inbox %',r;END IF;
 IF scc.gps_mission_inbox_v1(stranger,stranger_session,n,'stationary')->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign ack';END IF;
 IF scc.gps_mission_inbox_v1(subj,sess,n,'stationary')->>'status'<>'ready' THEN RAISE EXCEPTION 'owner ack';END IF;
 -- Border uncertainty never accumulates the outside timer.
 FOR i IN 0..3 LOOP
  stamp:=base+make_interval(mins=>43+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.0009,100,10);
 END LOOP;
 IF (SELECT count(*) FROM scc.stationary_notice WHERE share_id=s)<>1 THEN RAISE EXCEPTION 'boundary false alert';END IF;
 FOR i IN 0..4 LOOP
  stamp:=base+make_interval(mins=>54+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.07,100,5);
 END LOOP;
 IF (SELECT count(*) FROM scc.stationary_notice WHERE share_id=s AND mission_label IS NULL AND mission_outside)<>1 THEN RAISE EXCEPTION 'outside missing/repeat';END IF;
 -- Unknown and gap cannot rearm an already-alerted outside stop.
 stamp:=base+interval '70 minutes';
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.07,100,100);
 FOR i IN 0..3 LOOP
  stamp:=base+make_interval(mins=>82+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.07,100,5);
 END LOOP;
 IF (SELECT count(*) FROM scc.stationary_notice WHERE share_id=s)<>2 THEN RAISE EXCEPTION 'gap rearmed alert';END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) rol WHERE has_table_privilege(rol,'scc.gps_mission_policy','SELECT') OR has_table_privilege(rol,'scc.gps_mission_episode','SELECT')) THEN RAISE EXCEPTION 'private table exposed';END IF;
 -- Synthetic only: mark the unacknowledged outside notice recent to test push delivery.
 UPDATE scc.stationary_notice SET observed_at=t WHERE share_id=s AND mission_label IS NULL;
 IF scc.gps_stop_push_owner_v1(subj,sess,'register',endpoint,key)->>'registered'<>'true' THEN RAISE EXCEPTION 'stop push register';END IF;
 IF scc.gps_stop_push_owner_v1(stranger,stranger_session,'register',endpoint,key)->>'status'<>'conflict' THEN RAISE EXCEPTION 'stop endpoint takeover';END IF;
 FOR i IN 0..3 LOOP
  batch:=batch||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '60 seconds'+i*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.07,'longitude',100,'accuracyMeters',5));
 END LOOP;
 r:=scc.gps_mission_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',batch),true);
 IF r->>'accepted'<>'4' OR r->>'stopPushPending'<>'true' THEN RAISE EXCEPTION 'mission wrapper %',r;END IF;
 SELECT ticket INTO ticket_id FROM scc.gps_stop_push_claim_v1(s,key);
 IF ticket_id IS NULL OR scc.gps_stop_push_recheck_v1(ticket_id,key) IS DISTINCT FROM endpoint THEN RAISE EXCEPTION 'stop push claim';END IF;
 PERFORM scc.gps_stop_push_finish_v1(ticket_id,'accepted');
 IF EXISTS(SELECT FROM scc.gps_stop_push_claim_v1(s,key)) THEN RAISE EXCEPTION 'duplicate push';END IF;
 IF scc.gps_stop_push_owner_v1(subj,sess,'revoke',endpoint,key)->>'registered'<>'false' OR scc.gps_stop_push_recheck_v1(ticket_id,key) IS NOT NULL THEN RAISE EXCEPTION 'stop revoke';END IF;
 r:=scc.gps_mission_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',batch),true);
 IF r->>'replayed'<>'4' OR r->>'stopPushPending' IS NOT NULL THEN RAISE EXCEPTION 'mission replay';END IF;
 IF scc.b09_personal_phone_location(d,secret,'stop',s,v,p,g,'{}')->>'status'<>'ready' OR scc.gps_mission_batch_v1('personal',d,secret,s,v,p,g,jsonb_build_object('events',batch),true)->>'status'<>'denied' THEN RAISE EXCEPTION 'stop ignored';END IF;
 -- Removing all mission stops re-enters the original M90 stationary trigger path.
 IF scc.gps_mission_owner_v1(subj,sess,'PERSONAL',v,p,g,'set','[]'::jsonb)->>'status'<>'ready' THEN RAISE EXCEPTION 'clear mission stops';END IF;
 s:=gen_random_uuid();
 IF scc.gps_edge_start_v1('personal',d,secret,s,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status'<>'ready' THEN RAISE EXCEPTION 'second sharing';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=base,"endsAt"=t+interval '5 hours' WHERE id=s;
 FOR i IN 0..3 LOOP
  stamp:=base+make_interval(mins=>1+i*3);
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","receivedAt","occurredAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES(s,gen_random_uuid(),stamp+interval '1 second',stamp,stamp+interval '24 hours',15.0,100,5);
 END LOOP;
 IF (SELECT count(*) FROM scc.stationary_notice WHERE share_id=s AND mission_label IS NULL AND NOT mission_outside)<>1 OR EXISTS(SELECT FROM scc.gps_mission_episode WHERE share_id=s) THEN RAISE EXCEPTION 'empty mission changed M90 ordinary stop';END IF;
 RAISE NOTICE 'M94 mission stop: 3 zones, optional overrun, outside, uncertain edge, low accuracy, gap, no duplicate, authorization, owner ack PASS';
END $test$;
ROLLBACK;
