\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
SET LOCAL ROLE scc_migration_login;
\ir road-gap.candidate.sql
RESET ROLE;
DO $test$
DECLARE key0 text; total0 bigint; n0 bigint; subj uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); other_u uuid:=gen_random_uuid(); other_subj uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); oid uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); overlap uuid:=gen_random_uuid(); t timestamptz:=statement_timestamp(); m bigint; val bigint; j jsonb; prior uuid; version0 text; version1 text;
BEGIN
 IF scc.gps_endpoint_policy_v1() THEN RAISE EXCEPTION 'M98 default'; END IF;
 INSERT INTO auth.users(id) VALUES(subj),(other_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sess,subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,subj,t),(other_u,other_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','isolated endpoint',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '30 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,u,repeat('c',64),t-interval '15 days',t+interval '1 day'),(d2,other_u,repeat('d',64),t-interval '15 days',t+interval '1 day');
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',oid,'occurredAt',to_char((t-interval '20 days') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture actual failed'; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES
 (a,v,p,g,u,d,t-interval '6 days 4 hours',t-interval '6 days 1 hour',t-interval '6 days 1 hour'),
 (e,v,p,g,other_u,d2,t-interval '5 days 2 hours',t-interval '5 days 1 hour',t-interval '5 days 1 hour');
 INSERT INTO scc.gps_edge_share_consent SELECT id,"startedAt",1 FROM scc."PersonalLocationShare" WHERE id IN(a,e);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES
 (a,gen_random_uuid(),t-interval '6 days 3 hours',t-interval '6 days 3 hours',t+interval '1 day',15.0,100.0,6),
 (a,gen_random_uuid(),t-interval '6 days 2 hours',t-interval '6 days 2 hours',t+interval '1 day',15.01,100.0,8),
 (a,gen_random_uuid(),t-interval '6 days 1 hour 30 minutes',t-interval '6 days 1 hour 30 minutes',t+interval '1 day',15.05,100.0,48),
 (e,gen_random_uuid(),t-interval '5 days 1 hour 30 minutes',t-interval '5 days 1 hour 30 minutes',t+interval '2 days',15.06,100.0,48);
 IF (SELECT meters FROM scc.gps_mileage_recovery_v1(a,t-interval '20 days',t))<>0 OR (SELECT meters FROM scc.gps_mileage_recovery_v2(a,t-interval '20 days',t)) NOT BETWEEN 1110 AND 1115 THEN RAISE EXCEPTION 'same-share hour bridge'; END IF;
 IF scc.gps_endpoint_capture_v1(a) OR EXISTS(SELECT 1 FROM scc.gps_mileage_endpoint_v1) THEN RAISE EXCEPTION 'closed capture'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET enabled=true,cross_enabled=true,endpoint_enabled=true WHERE singleton;
 val:=scc.gps_endpoint_seed_v1(); IF val<>1 THEN RAISE EXCEPTION 'seed count %',val; END IF; IF (SELECT share_id FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=v) IS DISTINCT FROM a THEN RAISE EXCEPTION 'latest reliable seed'; END IF;
 IF scc.gps_mileage_finalize_v1()<>2 OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'finalize repeat'; END IF;
 IF (SELECT count(*) FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=v)<>1 OR NOT (SELECT endpoint_checked AND NOT endpoint_present FROM scc.gps_mileage_round_v1 WHERE share_id=e) THEN RAISE EXCEPTION 'empty share erased checkpoint'; END IF;
 IF (SELECT lat FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=v)<>15.01 THEN RAISE EXCEPTION 'unreliable endpoint captured'; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES
 (b,v,p,g,other_u,d2,t-interval '20 minutes',t-interval '10 minutes',t-interval '10 minutes');
 INSERT INTO scc.gps_edge_share_consent SELECT id,"startedAt",1 FROM scc."PersonalLocationShare" WHERE id=b;
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES
 (b,gen_random_uuid(),t-interval '18 minutes',t-interval '18 minutes',t+interval '6 days',15.07,100.0,48),
 (b,gen_random_uuid(),t-interval '17 minutes',t-interval '17 minutes',t+interval '6 days',15.055,100.0,8);
 SELECT previous_share_id,meters INTO prior,m FROM scc.gps_intershare_chord_v2(b);
 IF prior IS DISTINCT FROM a OR m NOT BETWEEN 5000 AND 5010 THEN RAISE EXCEPTION 'long gap endpoint / empty attempt / different driver %',m; END IF;
 IF (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '20 days')) NOT BETWEEN 6110 AND 6125 THEN RAISE EXCEPTION 'live estimate without expired raw'; END IF;
 IF scc.gps_intershare_sum_v2(v,p,t-interval '1 day')<>0 THEN RAISE EXCEPTION 'manual cutoff crossing'; END IF;
 BEGIN
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES
 (overlap,v,p,g,u,d,t-interval '19 minutes',t-interval '16 minutes',t-interval '16 minutes');
 INSERT INTO scc.gps_edge_share_consent SELECT id,"startedAt",1 FROM scc."PersonalLocationShare" WHERE id=overlap;
 IF EXISTS(SELECT 1 FROM scc.gps_intershare_chord_v2(b)) THEN RAISE EXCEPTION 'overlap not fenced'; END IF;
 RAISE EXCEPTION USING ERRCODE='P0098',MESSAGE='rollback overlap';
 EXCEPTION WHEN SQLSTATE 'P0098' THEN NULL;
 END;
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 IF j->>'estimatedKm' IS DISTINCT FROM '100006' THEN RAISE EXCEPTION 'live temporary mileage %',j->>'estimatedKm'; END IF;
 IF scc.gps_mileage_finalize_v1()<>1 OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'bridge replay'; END IF;
 IF (SELECT count(*) FROM scc.gps_intershare_distance_v1 WHERE vehicle_id=v)<>1 OR (SELECT share_id FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=v) IS DISTINCT FROM b THEN RAISE EXCEPTION 'persist/advance'; END IF;
 SELECT count(*) INTO n0 FROM scc."PersonalLocationPoint";
 SELECT meters INTO total0 FROM scc.gps_current_distance_v2(v,p,t-interval '20 days');
 IF scc.road_gap_review_v1(other_subj,sess,v,p,oid) IS NOT NULL OR
    scc.road_gap_review_v1(subj,sess,v,gen_random_uuid(),oid) IS NOT NULL OR
    scc.road_gap_review_v1(subj,sess,v,p,gen_random_uuid()) IS NOT NULL THEN RAISE EXCEPTION 'foreign scope'; END IF;
 j:=scc.road_gap_review_v1(subj,sess,v,p,oid);
 IF (j->>'direct')::integer IS DISTINCT FROM m OR j->'anchors' IS DISTINCT FROM '[[15.01,100],[15.055,100]]'::jsonb
 THEN RAISE EXCEPTION 'no reliable endpoints'; END IF;
 key0:=j->>'key';
 IF scc.road_gap_review_v1(subj,sess,v,p,oid,'stale',8000) IS NOT NULL OR
    scc.road_gap_review_v1(subj,sess,v,p,oid,key0,1) IS NOT NULL OR
    scc.road_gap_review_v1(subj,sess,v,p,oid,key0,999999) IS NOT NULL OR
    (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '20 days')) IS DISTINCT FROM total0 THEN RAISE EXCEPTION 'invalid proposal'; END IF;
 IF scc.road_gap_review_v1(subj,sess,v,p,oid,key0,8000)->>'applied' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'not applied'; END IF;
 IF scc.road_gap_review_v1(subj,sess,v,p,oid,key0,9000) IS NOT NULL OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'duplicate'; END IF;
 IF (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '20 days')) IS DISTINCT FROM total0-m+8000 THEN RAISE EXCEPTION 'double count'; END IF;
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 IF j->>'estimatedKm' IS DISTINCT FROM '100009' OR j->>'baselineKm' IS DISTINCT FROM '100000' OR j->>'approximate' IS DISTINCT FROM 'true'
 OR scc.gps_intershare_sum_v2(v,p,t-interval '1 day')<>0
 OR (SELECT count(*) FROM scc."PersonalLocationPoint")<>n0
 OR (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"=v)<>1 THEN RAISE EXCEPTION 'estimate/history'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role WHERE has_function_privilege(role,'scc.road_gap_review_v1(uuid,uuid,uuid,uuid,uuid,text,bigint)','EXECUTE')) THEN RAISE EXCEPTION 'ACL'; END IF;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=t WHERE id=p;
 IF scc.gps_intershare_sum_v2(v,p,t-interval '20 days')<>0 OR scc.road_gap_review_v1(subj,sess,v,p,oid) IS NOT NULL THEN RAISE EXCEPTION 'period ended';END IF;
 RAISE NOTICE 'ROAD_GAP_PASS direct=% original_total=% adjusted_total=% manual=100000 estimate=100009 no_new_points',m,total0,total0-m+8000;
END $test$;
ROLLBACK;
