\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
DO $test$
DECLARE subj uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); other_u uuid:=gen_random_uuid(); other_subj uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); oid uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); orphan uuid:=gen_random_uuid(); old uuid:=gen_random_uuid(); low_id uuid:=gen_random_uuid(); high_id uuid:=gen_random_uuid(); correction_id uuid:=gen_random_uuid(); reset_id uuid:=gen_random_uuid(); t timestamptz:=statement_timestamp(); j jsonb; m bigint; val bigint; version0 text; version1 text;
BEGIN
 IF (SELECT cross_enabled FROM scc.gps_gap_policy_v1) IS DISTINCT FROM false THEN RAISE EXCEPTION 'cross default'; END IF;
 INSERT INTO auth.users(id) VALUES(subj),(other_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sess,subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,subj,t),(other_u,other_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','isolated cross-gap',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,u,repeat('c',64),t-interval '1 day',t+interval '1 day'),(d2,other_u,repeat('d',64),t-interval '1 day',t+interval '1 day');
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',oid,'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture actual failed'; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES
 (a,v,p,g,u,d,t-interval '30 minutes',t-interval '20 minutes',t-interval '20 minutes'),
 (b,v,p,g,other_u,d2,t-interval '19 minutes 56 seconds',t-interval '10 minutes',t-interval '10 minutes'),
 (old,v,p,g,u,d,t-interval '9 minutes',t-interval '7 minutes',t-interval '7 minutes'),
 (orphan,v,p,g,other_u,d2,t-interval '6 minutes',t-interval '3 minutes',t-interval '3 minutes');
 INSERT INTO scc.gps_edge_share_consent SELECT id,"startedAt",1 FROM scc."PersonalLocationShare" WHERE id IN(a,b,old);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES
 (a,gen_random_uuid(),t-interval '24 minutes',t-interval '24 minutes',t+interval '6 days',15.0,100.0,6),
 (b,gen_random_uuid(),t-interval '17 minutes',t-interval '16 minutes',t+interval '6 days',15.05,100.0,48),
 (b,gen_random_uuid(),t-interval '16 minutes 14 seconds',t-interval '16 minutes',t+interval '6 days',15.045,100.0,8),
 (old,gen_random_uuid(),t-interval '8 minutes',t-interval '7 minutes 30 seconds',t+interval '6 days',15.05,100.0,8),
 (orphan,gen_random_uuid(),t-interval '5 minutes',t-interval '4 minutes',t+interval '6 days',15.055,100.0,8);
 SELECT meters INTO m FROM scc.gps_intershare_chord_v1(a,b);
 IF m NOT BETWEEN 5000 AND 5010 THEN RAISE EXCEPTION 'cross-driver endpoint recovery %',m; END IF;
 IF EXISTS(SELECT 1 FROM scc.gps_intershare_chord_v1(a,old)) OR EXISTS(SELECT 1 FROM scc.gps_intershare_chord_v1(old,orphan)) THEN RAISE EXCEPTION 'nonadjacent/unconsented bridge'; END IF;
 -- An accepted actual during the OFF gap blocks the chord; undo this synthetic observation.
 BEGIN
  j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',gen_random_uuid(),'occurredAt',to_char((t-interval '20 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
  IF j->>'status' IS DISTINCT FROM 'ready' OR EXISTS(SELECT 1 FROM scc.gps_intershare_chord_v1(a,b)) THEN RAISE EXCEPTION 'intervening actual allowed'; END IF;
  RAISE EXCEPTION USING ERRCODE='P0097',MESSAGE='rollback fixture observation';
 EXCEPTION WHEN SQLSTATE 'P0097' THEN NULL;
 END;
 -- pre-existing summary: no retro bridge into an already finalized next round
 INSERT INTO scc.gps_mileage_round_v1(share_id,full_m,full_intervals,after_anchor_m,after_intervals) VALUES(old,0,0,0,0);
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 IF j->>'estimatedKm' IS DISTINCT FROM '100000' OR EXISTS(SELECT 1 FROM scc.gps_current_floor_v1 WHERE vehicle_id=v) THEN RAISE EXCEPTION 'closed gate side effect'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET cross_enabled=true WHERE singleton;
 IF (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '1 hour'))<>m THEN RAISE EXCEPTION 'cross sum omitted, double count or backfill'; END IF;
 IF (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '21 minutes'))<>0 THEN RAISE EXCEPTION 'crossed cutoff'; END IF;
 IF scc.gps_current_mileage_v2(gen_random_uuid(),sess,v,p,oid)->>'status' IS DISTINCT FROM 'denied' OR EXISTS(SELECT 1 FROM scc.gps_current_floor_v1 WHERE vehicle_id=v) THEN RAISE EXCEPTION 'unauthorized floor write'; END IF;
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 IF j->>'estimatedKm' IS DISTINCT FROM '100005' OR j->>'approximate' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'cross estimate'; END IF;
 SELECT ctid::text INTO version0 FROM scc.gps_current_floor_v1 WHERE vehicle_id=v;
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 SELECT ctid::text INTO version1 FROM scc.gps_current_floor_v1 WHERE vehicle_id=v;
 IF version0 IS DISTINCT FROM version1 THEN RAISE EXCEPTION 'equal read wrote floor'; END IF;
 IF scc.gps_mileage_finalize_v1()<>2 OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'cross finalize repeat'; END IF;
 IF (SELECT count(*) FROM scc.gps_intershare_distance_v1 WHERE vehicle_id=v)<>1 THEN RAISE EXCEPTION 'cross numeric retention count'; END IF;
 -- Age synthetic raw receipts to seven-day expiry and exercise the existing production retention function.
 UPDATE scc."PersonalLocationPoint" SET "occurredAt"=t-interval '169 hours',"receivedAt"=t-interval '169 hours',"expiresAt"=t-interval '1 hour' WHERE "shareId" IN(a,b,orphan,old);
 val:=scc.b09_expire_personal_location_points();
 IF val<>5 THEN RAISE EXCEPTION 'actual expiry count %',val; END IF;
 IF EXISTS(SELECT 1 FROM scc."PersonalLocationPoint" WHERE "shareId" IN(a,b,orphan,old)) THEN RAISE EXCEPTION 'actual raw expiry failed'; END IF;
 IF scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'finalized bridge replay after actual raw expiry'; END IF;
 IF (SELECT meters FROM scc.gps_current_distance_v2(v,p,t-interval '1 hour'))<>m THEN RAISE EXCEPTION 'cross bridge not retained'; END IF;
 -- Simulate late invalidation of derived numeric data without changing any manual record.
 DELETE FROM scc.gps_intershare_distance_v1 WHERE vehicle_id=v;
 j:=scc.gps_current_mileage_v2(subj,sess,v,p,oid);
 IF j->>'estimatedKm' IS DISTINCT FROM '100005' OR (j->>'recordedDistanceKm')::numeric<>0 THEN RAISE EXCEPTION 'monotonic floor or honest computed distance failed'; END IF;
 SELECT ctid::text INTO version1 FROM scc.gps_current_floor_v1 WHERE vehicle_id=v;
 IF version0 IS DISTINCT FROM version1 THEN RAISE EXCEPTION 'lower recalculation rewrote floor'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET cross_enabled=false WHERE singleton;
 IF scc.gps_current_mileage_v2(subj,sess,v,p,oid)->>'estimatedKm' IS DISTINCT FROM '100000' THEN RAISE EXCEPTION 'closed gate retained cross floor'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET cross_enabled=true WHERE singleton;
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',low_id,'occurredAt',to_char((t-interval '1 minute') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100003'));
 IF j->>'status' IS DISTINCT FROM 'ready' OR scc.gps_current_mileage_v2(subj,sess,v,p,low_id)->>'estimatedKm' IS DISTINCT FROM '100005' THEN RAISE EXCEPTION 'lower manual incorrectly promoted over floor'; END IF;
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',high_id,'occurredAt',to_char((t-interval '1 second') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100006'));
 IF j->>'status' IS DISTINCT FROM 'ready' OR scc.gps_current_mileage_v2(subj,sess,v,p,high_id)->>'estimatedKm' IS DISTINCT FROM '100006' THEN RAISE EXCEPTION 'higher manual did not reset floor'; END IF;
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','correction','requestId',correction_id,'correctionOfId',high_id,'odometerKm','100004'));
 IF j->>'status' IS DISTINCT FROM 'ready' OR scc.gps_current_mileage_v2(subj,sess,v,p,correction_id)->>'estimatedKm' IS DISTINCT FROM '100004' THEN RAISE EXCEPTION 'explicit current correction blocked'; END IF;
 j:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','reset','requestId',reset_id,'occurredAt',to_char((t-interval '0.1 second') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','200','resetReason','fixture explicit replacement'));
 IF j->>'status' IS DISTINCT FROM 'ready' OR scc.gps_current_mileage_v2(subj,sess,v,p,reset_id)->>'estimatedKm' IS DISTINCT FROM '200' THEN RAISE EXCEPTION 'explicit meter reset blocked'; END IF;
 IF (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"=v AND "periodId"=p)<>5 THEN RAISE EXCEPTION 'manual history changed'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r WHERE has_table_privilege(r,'scc.gps_current_floor_v1','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege(r,'scc.gps_intershare_distance_v1','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege(r,'scc.gps_intershare_chord_v1(uuid,uuid)','EXECUTE') OR has_function_privilege(r,'scc.gps_current_mileage_calculate_v2(uuid,uuid,uuid,uuid,uuid)','EXECUTE') OR has_function_privilege(r,'scc.gps_current_mileage_admitted_v2(uuid,uuid,uuid,uuid,uuid)','EXECUTE')) THEN RAISE EXCEPTION 'ACL leak'; END IF;
END $test$;
ROLLBACK;
SELECT 'M97_CROSS_SHARE_AND_MONOTONIC_FLOOR_PASS';
