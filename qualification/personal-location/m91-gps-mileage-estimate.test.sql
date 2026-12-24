\set ON_ERROR_STOP on
BEGIN;
DO $t$
DECLARE t timestamptz:=clock_timestamp(); subj uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); period_id uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 share uuid:=gen_random_uuid(); share2 uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); b2 uuid:=gen_random_uuid(); r jsonb; meter bigint; n int;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sess,subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','isolated mileage',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(period_id,v,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,usr,repeat('a',64),t-interval '1 day',t+interval '1 day');
 -- Record all real-mileage fixture facts through the existing service writer.
 r:=scc.personal_usage(subj,sess,v,jsonb_build_object('action','odometer','requestId',b,'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF r->>'status'<>'ready' THEN RAISE EXCEPTION 'actual anchor failed: %',r; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(share,v,period_id,g,usr,d,t-interval '40 minutes',t-interval '30 minutes',t-interval '35 minutes'),
       (share2,v,period_id,g,usr,d,t-interval '20 minutes',t+interval '1 hour',NULL);
 INSERT INTO scc.gps_edge_share_consent VALUES(share,t-interval '40 minutes',1),(share2,t-interval '20 minutes',1);
 -- 0.001 degree latitude ~111m, one duplicate location (drift), one bad fix, one gap.
 FOR i IN 0..3 LOOP
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(share,gen_random_uuid(),t-interval '39 minutes'+i*interval '15 seconds',t-interval '38 minutes',t+interval '6 days',15.0+i*.001,100.0,5);
 END LOOP;
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(share,gen_random_uuid(),t-interval '38 minutes',t-interval '37 minutes',t+interval '6 days',15.00301,100.0,5),
       (share,gen_random_uuid(),t-interval '37 minutes 45 seconds',t-interval '37 minutes',t+interval '6 days',15.01,100.0,400),
       (share,gen_random_uuid(),t-interval '36 minutes',t-interval '35 minutes 30 seconds',t+interval '6 days',15.02,100.0,5);
 FOR i IN 0..3 LOOP
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(share2,gen_random_uuid(),t-interval '19 minutes'+i*interval '15 seconds',t-interval '18 minutes',t+interval '6 days',15.0+i*.002,100.0,5);
 END LOOP;
 SELECT meters,intervals INTO meter,n FROM scc.gps_mileage_measure_v1(share,t-interval '40 minutes',t-interval '35 minutes');
 IF meter NOT BETWEEN 332 AND 335 OR n<>4 THEN RAISE EXCEPTION 'bad distance/drift guard % %',meter,n; END IF;
 r:=scc.gps_mileage_estimate_v1(subj,sess,v,period_id,b);
 IF r->>'status'<>'ready' OR r->>'estimatedKm'<>'100001' OR (r->>'recordedDistanceKm')::numeric NOT BETWEEN 0.99 AND 1.01 THEN RAISE EXCEPTION 'before summary %',r; END IF;
 IF scc.gps_mileage_finalize_v1()<>1 OR scc.gps_mileage_finalize_v1()<>0 THEN RAISE EXCEPTION 'non-idempotent finalize'; END IF;
 r:=scc.gps_mileage_estimate_v1(subj,sess,v,period_id,b);
 IF r->>'status'<>'ready' OR r->>'estimatedKm'<>'100001' THEN RAISE EXCEPTION 'summary double count %',r; END IF;
 -- Raw purge of finalized round in isolated fixture. Numeric distance must remain.
 DELETE FROM scc."PersonalLocationPoint" WHERE "shareId"=share;
 r:=scc.gps_mileage_estimate_v1(subj,sess,v,period_id,b);
 IF r->>'status'<>'ready' OR r->>'estimatedKm'<>'100001' THEN RAISE EXCEPTION 'summary lost after raw purge %',r; END IF;
 -- A true new event inside the second share supersedes the prior baseline. No earlier distance is added.
 r:=scc.personal_services(subj,sess,v,jsonb_build_object('action','record','requestId',b2,'performedAt',to_char((t-interval '18 minutes 45 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','oil','odometerKm','100000','tasks','["ENGINE_OIL","TRANSMISSION_FLUID","BRAKE_FLUID","TIRE_REPLACEMENT"]'::jsonb,'nextIntervalsKm','{"ENGINE_OIL":"7000","TRANSMISSION_FLUID":"40000","BRAKE_FLUID":"50000","TIRE_REPLACEMENT":"80000"}'::jsonb));
 IF r->>'status'<>'ready' OR r#>>'{entries,0,nextIntervals,0,dueKm}'<>'150000' THEN RAISE EXCEPTION 'event actual linkage %',r; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r#>'{entries,0,nextIntervals}') q WHERE q->>'code'='TRANSMISSION_FLUID' AND q->>'dueKm'='140000')
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r#>'{entries,0,nextIntervals}') q WHERE q->>'code'='BRAKE_FLUID' AND q->>'dueKm'='150000')
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r#>'{entries,0,nextIntervals}') q WHERE q->>'code'='TIRE_REPLACEMENT' AND q->>'dueKm'='180000')
 THEN RAISE EXCEPTION 'user-defined service cycles %',r; END IF;
 SELECT "odometerRecordId" INTO b2 FROM scc."ServiceRecord" WHERE id=b2;
 -- Delayed pre-reading point is accepted into history, never the new mileage.
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(share2,gen_random_uuid(),t-interval '19 minutes 15 seconds',t-interval '17 minutes',t+interval '6 days',14.998,100.0,5);
 IF scc.gps_mileage_estimate_v1(subj,sess,v,period_id,b)->>'status'<>'unknown' THEN RAISE EXCEPTION 'old anchor permitted'; END IF;
 r:=scc.gps_mileage_estimate_v1(subj,sess,v,period_id,b2);
 IF r->>'status'<>'ready' OR r->>'baselineKm'<>'100000' OR (r->>'recordedDistanceKm')::numeric NOT BETWEEN .43 AND .45 THEN RAISE EXCEPTION 'new anchor / partial interval %',r; END IF;
 IF scc.gps_mileage_estimate_v1(gen_random_uuid(),sess,v,period_id,b2)->>'status'<>'denied' OR scc.gps_mileage_estimate_v1(subj,sess,v,gen_random_uuid(),b2)->>'status'<>'denied' THEN RAISE EXCEPTION 'scope leak'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role_name
 WHERE has_function_privilege(role_name,'scc.gps_mileage_finalize_v1()','EXECUTE') OR has_function_privilege(role_name,'scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid)','EXECUTE') OR has_table_privilege(role_name,'scc.gps_mileage_round_v1','SELECT')) THEN RAISE EXCEPTION 'closed ACL leak'; END IF;
 RAISE NOTICE 'M91 synthetic: drift, quality, per round, distance persists after raw purge, idempotent, actual anchor, service due, scope, closed ACL PASS';
END $t$;
ROLLBACK;