BEGIN;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); subject uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 v uuid; p uuid; sh uuid; i int; j int; at_time timestamptz; day0 date:=((clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)-150;
 eligible_shares uuid[]:='{}'; protected_share uuid; sparse_vehicle uuid; expected int; n int; before_mileage jsonb;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='scc.b09_expire_personal_location_points()'::regprocedure) IS DISTINCT FROM 'd59c98e99d1df84514d90fe61cd1ae77' THEN RAISE EXCEPTION 'M100 exact body mismatch'; END IF;
 IF scc.gps_raw_retention_enabled_v1() THEN RAISE EXCEPTION 'unexpected fixture policy'; END IF;
 INSERT INTO auth.users(id) VALUES(subject);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,subject,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','M100 synthetic',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt","renewedAt") VALUES(d,u,repeat('c',64),t-interval '160 days',t+interval '1 day',t);
 UPDATE scc.gps_raw_retention_policy_v1 SET enabled=true,activated_at=statement_timestamp() WHERE singleton;
 FOR i IN 1..4 LOOP
  v:=gen_random_uuid(); p:=gen_random_uuid();
  INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
  INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '160 days',t);
  IF i=4 THEN sparse_vehicle:=v; END IF;
  FOR j IN 0..(CASE WHEN i=4 THEN 6 ELSE 7 END) LOOP
   at_time:=((day0+j*10)::timestamp+interval '12 hours') AT TIME ZONE 'Asia/Bangkok'; sh:=gen_random_uuid();
   INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
    VALUES(sh,v,p,g,u,d,at_time,at_time+interval '8 hours',at_time+interval '5 hours');
   expected:=CASE WHEN j=0 AND i<3 THEN 5001 WHEN j=0 AND i=3 THEN 1001 ELSE 1 END;
   IF j=0 AND i<3 THEN eligible_shares:=array_append(eligible_shares,sh); END IF;
   IF j=0 AND i=3 THEN protected_share:=sh;INSERT INTO scc.gps_edge_share_consent VALUES(sh,at_time,1); END IF;
   INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
    SELECT sh,gen_random_uuid(),at_time+k*interval '1 second',at_time+k*interval '1 second'+interval '1 second',at_time+interval '1 day',15,100,8 FROM generate_series(0,expected-1) k;
  END LOOP;
  IF scc.gps_raw_cutoff_day_v1(v) IS DISTINCT FROM (CASE WHEN i=4 THEN day0 ELSE day0+10 END) THEN RAISE EXCEPTION 'M100 capture day policy'; END IF;
 END LOOP;
 SELECT jsonb_build_array((SELECT count(*) FROM scc.gps_mileage_round_v1),(SELECT count(*) FROM scc.gps_mileage_endpoint_v1),(SELECT count(*) FROM scc.gps_intershare_distance_v1)) INTO before_mileage;
 n:=scc.b09_expire_personal_location_points();IF n<>10000 THEN RAISE EXCEPTION 'M100 expected first cap got %',n;END IF;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=ANY(eligible_shares))<>2 THEN RAISE EXCEPTION 'M100 backlog remaining mismatch';END IF;
 n:=scc.b09_expire_personal_location_points();IF n<>2 THEN RAISE EXCEPTION 'M100 second batch %',n;END IF;
 n:=scc.b09_expire_personal_location_points();IF n<>0 THEN RAISE EXCEPTION 'M100 repeat %',n;END IF;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=protected_share)<>1001 OR (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE retention_vehicle_id=sparse_vehicle)<>7 THEN RAISE EXCEPTION 'M100 protected or sparse retention';END IF;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint")<>1029 THEN RAISE EXCEPTION 'M100 retained date count';END IF;
 IF before_mileage IS DISTINCT FROM jsonb_build_array((SELECT count(*) FROM scc.gps_mileage_round_v1),(SELECT count(*) FROM scc.gps_mileage_endpoint_v1),(SELECT count(*) FROM scc.gps_intershare_distance_v1)) THEN RAISE EXCEPTION 'M100 mileage changed';END IF;
 RAISE NOTICE 'M100 modern 10000 + 2 + 0; 1001 unfinalized retained; seven sparse dates kept; no mileage side effects PASS';
END $test$;
ROLLBACK;