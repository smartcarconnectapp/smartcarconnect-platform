\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
DO $test$
DECLARE subject uuid:=gen_random_uuid(); session_id uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); oid uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); restarted uuid:=gen_random_uuid(); old_round uuid:=gen_random_uuid(); long_round uuid:=gen_random_uuid(); t timestamptz:=statement_timestamp(); j jsonb; base bigint; extra bigint; extra2 bigint; n integer; result_m bigint; result_n bigint; high_id uuid:=gen_random_uuid(); low_id uuid:=gen_random_uuid();
BEGIN
 IF (SELECT enabled FROM scc.gps_gap_policy_v1) IS DISTINCT FROM false THEN RAISE EXCEPTION 'must be closed by default'; END IF;
 INSERT INTO auth.users(id) VALUES(subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(session_id,subject);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,subject,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','isolated gap fixture',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,u,repeat('b',64),t-interval '1 day',t+interval '1 day');
 j:=scc.personal_usage(subject,session_id,v,jsonb_build_object('action','odometer','requestId',oid,'occurredAt',to_char((t-interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'fixture actual failed'; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES
 (s,v,p,g,u,d,t-interval '40 minutes',t-interval '30 minutes',t-interval '30 minutes'),
 (restarted,v,p,g,u,d,t-interval '29 minutes 59 seconds',t-interval '28 minutes',t-interval '28 minutes'),
 (old_round,v,p,g,u,d,t-interval '27 minutes',t-interval '20 minutes',t-interval '20 minutes'),
 (long_round,v,p,g,u,d,t-interval '110 minutes',t-interval '60 minutes',t-interval '60 minutes');
 INSERT INTO scc.gps_edge_share_consent SELECT h.id,h."startedAt",1 FROM scc."PersonalLocationShare" h WHERE h.id IN(s,restarted,old_round,long_round);
 -- Recovery arrives out of occurredAt order. Ordinary 111m edge, ~445m long recovery, stationary drift.
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters") VALUES
 (s,gen_random_uuid(),t-interval '31 minutes 5 seconds',t-interval '31 minutes',t+interval '6 days',15.005,100,5),
 (s,gen_random_uuid(),t-interval '39 minutes',t-interval '31 minutes',t+interval '6 days',15,100,5),
 (s,gen_random_uuid(),t-interval '38 minutes 45 seconds',t-interval '31 minutes',t+interval '6 days',15.001,100,5),
 (s,gen_random_uuid(),t-interval '34 minutes',t-interval '31 minutes',t+interval '6 days',15.002,100,48),
 (s,gen_random_uuid(),t-interval '30 minutes 50 seconds',t-interval '30 minutes 40 seconds',t+interval '6 days',15.00501,100,5),
 (restarted,gen_random_uuid(),t-interval '29 minutes 30 seconds',t-interval '29 minutes',t+interval '6 days',15.015,100,5),
 (restarted,gen_random_uuid(),t-interval '29 minutes 15 seconds',t-interval '28 minutes 45 seconds',t+interval '6 days',15.017,100,50),
 (restarted,gen_random_uuid(),t-interval '28 minutes 50 seconds',t-interval '28 minutes 45 seconds',t+interval '6 days',15.0155,100,5),
 (restarted,gen_random_uuid(),t-interval '28 minutes 35 seconds',t-interval '28 minutes 10 seconds',t+interval '6 days',15.016,100,50),
 (restarted,gen_random_uuid(),t-interval '28 minutes 15 seconds',t-interval '28 minutes 10 seconds',t+interval '6 days',15.015501,100,5),
 (old_round,gen_random_uuid(),t-interval '26 minutes',t-interval '25 minutes',t+interval '6 days',15.1,100,6),
 (old_round,gen_random_uuid(),t-interval '21 minutes',t-interval '20 minutes 30 seconds',t+interval '6 days',15.104,100,6),
 (long_round,gen_random_uuid(),t-interval '109 minutes',t-interval '108 minutes',t+interval '6 days',15.1,100,5),
 (long_round,gen_random_uuid(),t-interval '106 minutes',t-interval '105 minutes',t+interval '6 days',16.0,100,5),
 (long_round,gen_random_uuid(),t-interval '61 minutes',t-interval '60 minutes 30 seconds',t+interval '6 days',15.11,100,5);
 SELECT meters,intervals INTO base,n FROM scc.gps_mileage_measure_v1(s,t-interval '40 minutes',t-interval '30 minutes');
 IF base NOT BETWEEN 110 AND 112 OR n<>2 THEN RAISE EXCEPTION 'original edge behavior changed %/%',base,n; END IF;
 SELECT meters,intervals INTO extra,n FROM scc.gps_mileage_recovery_v1(s,t-interval '40 minutes',t-interval '30 minutes');
 IF extra NOT BETWEEN 443 AND 446 OR n<>1 THEN RAISE EXCEPTION 'expected only gap chord %/%',extra,n; END IF;
 SELECT meters,intervals INTO result_m,result_n FROM scc.gps_mileage_recovery_v1(s,t-interval '35 minutes',t-interval '30 minutes');
 IF result_m<>0 OR result_n<>0 THEN RAISE EXCEPTION 'bridge crossed current anchor'; END IF;
 IF (SELECT meters FROM scc.gps_mileage_recovery_v1(long_round,t-interval '110 minutes',t-interval '60 minutes'))<>0 THEN RAISE EXCEPTION 'unbounded bridge'; END IF;
 SELECT meters,intervals INTO extra2,n FROM scc.gps_mileage_recovery_v1(restarted,t-interval '29 minutes 59 seconds',t-interval '28 minutes');
 IF extra2 NOT BETWEEN 55 AND 57 OR n<>2 THEN RAISE EXCEPTION 'short bad-fix recovery or stationary drift failed'; END IF;
 -- Pre-existing finalized legacy summary remains untouched even with raw points available.
 INSERT INTO scc.gps_mileage_round_v1(share_id,full_m,full_intervals,after_anchor_m,after_intervals) VALUES(old_round,0,0,0,0);
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '2 hours');
 IF result_m<>base THEN RAISE EXCEPTION 'closed gate counted add-on'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET enabled=true WHERE singleton;
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '2 hours');
 IF result_m<>base+extra+extra2 THEN RAISE EXCEPTION 'gap omitted, doubled, cross-share or legacy rewrite %',result_m; END IF;
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '26 minutes 30 seconds');
 IF result_m<>0 THEN RAISE EXCEPTION 'legacy finalized raw re-cutoff introduced a new bridge'; END IF;
 j:=scc.gps_current_mileage_v2(subject,session_id,v,p,oid);
 IF j->>'estimatedKm'<>'100001' OR j->>'approximate'<>'true' THEN RAISE EXCEPTION 'approximate current failed'; END IF;
 IF scc.gps_mileage_finalize_v1()<>3 OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'non-idempotent finalize'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 WHERE share_id=s AND full_m=base AND full_gap_m=extra AND full_gap_intervals=1) OR EXISTS(SELECT 1 FROM scc.gps_mileage_round_v1 WHERE share_id=old_round AND full_gap_m IS NOT NULL) THEN RAISE EXCEPTION 'rollup split/legacy failed'; END IF;
 DELETE FROM scc."PersonalLocationPoint" WHERE "shareId" IN(s,restarted,old_round,long_round);
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '2 hours');
 IF result_m<>base+extra+extra2 THEN RAISE EXCEPTION 'gap lost after retention'; END IF;
 UPDATE scc.gps_gap_policy_v1 SET enabled=false WHERE singleton;
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '2 hours');
 IF result_m<>base THEN RAISE EXCEPTION 'rollback gate ignored after finalization'; END IF;
 DELETE FROM scc.gps_gap_policy_v1;
 SELECT meters INTO result_m FROM scc.gps_current_distance_v2(v,p,t-interval '2 hours');
 IF result_m<>base THEN RAISE EXCEPTION 'missing gate row changed ordinary mileage'; END IF;
 INSERT INTO scc.gps_gap_policy_v1(singleton,enabled) VALUES(true,false);
 UPDATE scc.gps_gap_policy_v1 SET enabled=true WHERE singleton;
 j:=scc.personal_usage(subject,session_id,v,jsonb_build_object('action','odometer','requestId',low_id,'occurredAt',to_char((t-interval '1 minute') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status'<>'ready' OR scc.gps_current_mileage_v2(subject,session_id,v,p,low_id)->>'estimatedKm'<>'100001' THEN RAISE EXCEPTION 'manual lower actual changed derived anchor'; END IF;
 j:=scc.personal_usage(subject,session_id,v,jsonb_build_object('action','odometer','requestId',high_id,'occurredAt',to_char((t-interval '1 second') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100002'));
 IF j->>'status'<>'ready' OR scc.gps_current_mileage_v2(subject,session_id,v,p,high_id)->>'estimatedKm'<>'100002' THEN RAISE EXCEPTION 'new actual anchor double counted'; END IF;
 IF (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"=v AND "periodId"=p)<>3 THEN RAISE EXCEPTION 'manual facts changed'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r WHERE
 has_table_privilege(r,'scc.gps_gap_policy_v1','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege(r,'scc.gps_mileage_recovery_v1(uuid,timestamptz,timestamptz)','EXECUTE')) THEN RAISE EXCEPTION 'private gate or helper ACL leak'; END IF;
END $test$;
ROLLBACK;
SELECT 'M97_SAME_SHARE_RECOVERY_GATE_ROLLUP_ANCHOR_PASS';
