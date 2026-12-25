BEGIN;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); owner_sub uuid:=gen_random_uuid(); viewer_sub uuid:=gen_random_uuid();
 owner_sid uuid:=gen_random_uuid();viewer_sid uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();viewer uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid();v uuid:=gen_random_uuid();v2 uuid:=gen_random_uuid();p uuid:=gen_random_uuid();p2 uuid:=gen_random_uuid();p3 uuid:=gen_random_uuid();
 d uuid:=gen_random_uuid(); sh uuid; oldest uuid; newest uuid; extra uuid; ids uuid[]:='{}'; day0 date:=((clock_timestamp() AT TIME ZONE 'Asia/Bangkok')::date)-100;
 at_time timestamptz; r jsonb; k text;snap timestamptz;bad boolean; i integer; n integer; again integer; measured integer; checked boolean;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 UPDATE scc.gps_raw_retention_policy_v1 SET enabled=true,activated_at=statement_timestamp() WHERE singleton;
 UPDATE scc.gps_gap_policy_v1 SET endpoint_enabled=true,cross_enabled=true WHERE singleton;
 INSERT INTO auth.users(id) VALUES(owner_sub),(viewer_sub);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_sid,owner_sub),(viewer_sid,viewer_sub);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,owner_sub,t),(viewer,viewer_sub,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','day fixture',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t),(gen_random_uuid(),g,viewer,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t),(v2,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '110 days',t),(p2,v2,g,t-interval '110 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt","renewedAt") VALUES(d,u,repeat('c',64),t-interval '110 days',t+interval '1 day',t-interval '1 day');
 FOR i IN 0..6 LOOP
  sh:=gen_random_uuid();ids:=array_append(ids,sh);
  at_time:=((day0+i*10)::timestamp+interval '12 hours') AT TIME ZONE 'Asia/Bangkok';
  INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
  VALUES(sh,v,p,g,u,d,at_time,at_time+interval '8 hours',at_time+interval '5 hours');
  INSERT INTO scc.gps_edge_share_consent VALUES(sh,at_time,1);
  IF i=0 THEN
   oldest:=sh;
   INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
   SELECT sh,gen_random_uuid(),at_time+series.tick*interval '12 seconds',at_time+series.tick*interval '12 seconds'+interval '1 second',at_time+interval '1 day',15,100,8 FROM generate_series(0,1000) series(tick);
  ELSE
   INSERT INTO scc."PersonalLocationPoint" VALUES(sh,gen_random_uuid(),at_time,at_time,at_time+interval '1 day',15,100,8);
  END IF;
 END LOOP;
 IF scc.gps_raw_cutoff_day_v1(v) IS DISTINCT FROM day0 OR scc.b09_expire_personal_location_points()<>0 THEN RAISE EXCEPTION 'sparse parked retention wrong'; END IF;
 r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,NULL,NULL,NULL);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'rounds')<>7 THEN RAISE EXCEPTION 'sparse history hidden %',r; END IF;
 k:=r#>>'{rounds,6,roundKey}';snap:=(r->>'snapshotAt')::timestamptz;
 r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,k,NULL,snap);
 IF jsonb_array_length(r->'points')<>500 OR (r->>'hasMore')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'paged retained history'; END IF;
 IF scc.gps_edge_owner_history_v1(viewer_sub,viewer_sid,v,p,g,'PERSONAL',false,k,NULL,snap)->>'status'<>'denied' THEN RAISE EXCEPTION 'viewer read'; END IF;
 -- Boundary: two points on opposite sides of Thai midnight, separate vehicle.
 extra:=gen_random_uuid();at_time:=((day0+2)::timestamp AT TIME ZONE 'Asia/Bangkok')-interval '1 minute';
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(extra,v2,p2,g,u,d,at_time,at_time+interval '1 hour',at_time+interval '59 minutes');
 INSERT INTO scc."PersonalLocationPoint" VALUES(extra,gen_random_uuid(),at_time,at_time,at_time+interval '1 day',15,100,8),
 (extra,gen_random_uuid(),at_time+interval '2 minutes',at_time+interval '2 minutes',at_time+interval '1 day',15,100,8);
 IF (SELECT array_agg(DISTINCT capture_day ORDER BY capture_day) FROM scc."PersonalLocationPoint" WHERE retention_vehicle_id=v2) IS DISTINCT FROM ARRAY[day0+1,day0+2] THEN RAISE EXCEPTION 'Thai day boundary'; END IF;
 bad:=false;
 BEGIN
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters",retention_vehicle_id)
  VALUES(extra,gen_random_uuid(),at_time,at_time,at_time+interval '1 day',15,100,8,v);
 EXCEPTION WHEN raise_exception THEN bad:=true; END;
 IF NOT bad THEN RAISE EXCEPTION 'forged vehicle accepted'; END IF;
 -- Eighth date; old history hidden immediately before maintenance catches up.
 newest:=gen_random_uuid();at_time:=((day0+70)::timestamp+interval '12 hours') AT TIME ZONE 'Asia/Bangkok';
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(newest,v,p,g,u,d,at_time,at_time+interval '1 hour',at_time+interval '59 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(newest,at_time,1);
 INSERT INTO scc."PersonalLocationPoint" VALUES(newest,gen_random_uuid(),at_time,at_time,at_time+interval '1 day',15,100,8);
 IF scc.gps_raw_cutoff_day_v1(v) IS DISTINCT FROM day0+10 THEN RAISE EXCEPTION '8th date cutoff'; END IF;
 r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,k,NULL,snap);
 IF r->>'status'<>'denied' THEN RAISE EXCEPTION 'old snapshot bypassed retention'; END IF;
 IF scc.b09_expire_personal_location_points()<>0 THEN RAISE EXCEPTION 'unfinalized raw distance lost'; END IF;
 IF (SELECT intervals FROM scc.gps_current_distance_v2(v,p,(day0-1)::timestamp AT TIME ZONE 'Asia/Bangkok'))<>1000 THEN RAISE EXCEPTION 'old retained raw not available to current mileage'; END IF;
 n:=scc.gps_mileage_finalize_v1(); again:=scc.gps_mileage_finalize_v1(); SELECT full_intervals,endpoint_checked INTO measured,checked FROM scc.gps_mileage_round_v1 WHERE share_id=oldest; IF n<>8 OR again<>0 OR measured IS DISTINCT FROM 1000 OR checked IS DISTINCT FROM true THEN RAISE EXCEPTION 'sparse raw mileage finalization n %, again %, measured %, checked %',n,again,measured,checked; END IF;
 IF (SELECT count(*) FROM scc.gps_intershare_distance_v1 WHERE vehicle_id=v)<>7 OR NOT EXISTS(SELECT FROM scc.gps_mileage_endpoint_v1 WHERE vehicle_id=v AND share_id=newest) THEN RAISE EXCEPTION 'retained old raw bridge or latest endpoint lost'; END IF;
 IF scc.b09_expire_personal_location_points()<>1000 OR scc.b09_expire_personal_location_points()<>1 OR scc.b09_expire_personal_location_points()<>0 THEN RAISE EXCEPTION '1000 bound/no repeat'; END IF;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE retention_vehicle_id=v2)<>2 THEN RAISE EXCEPTION 'foreign vehicle removed'; END IF;
 -- Late older capture received today never evicts a newer captured date.
 at_time:=((day0-1)::timestamp+interval '12 hours') AT TIME ZONE 'Asia/Bangkok';sh:=gen_random_uuid();
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES(sh,v,p,g,u,d,at_time,at_time+interval '1 hour',at_time+interval '59 minutes');
 INSERT INTO scc."PersonalLocationPoint" VALUES(sh,gen_random_uuid(),at_time,t,t+interval '1 day',15,100,8);
 IF scc.gps_raw_cutoff_day_v1(v) IS DISTINCT FROM day0+10 OR scc.b09_expire_personal_location_points()<>1 THEN RAISE EXCEPTION 'late capture kept by receive date'; END IF;
 -- Rights-driven point/share deletion removes empty dates automatically.
 DELETE FROM scc."PersonalLocationPoint" WHERE "shareId"=newest;
 DELETE FROM scc.gps_edge_share_consent WHERE share_id=newest;
 DELETE FROM scc."PersonalLocationShare" WHERE id=newest;
 IF scc.gps_raw_cutoff_day_v1(v) IS NOT NULL THEN RAISE EXCEPTION 'stale deleted date'; END IF;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=date_trunc('milliseconds',statement_timestamp()) WHERE id=p;
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p3,v,g,date_trunc('milliseconds',statement_timestamp()),t);
 IF scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,NULL,NULL,NULL)->>'status'<>'denied' OR jsonb_array_length(scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p3,g,'PERSONAL',false,NULL,NULL,NULL)->'rounds') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'old period read'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) roles(role_name) WHERE has_function_privilege(role_name,'scc.gps_raw_cutoff_day_v1(uuid)','EXECUTE') OR has_function_privilege(role_name,'scc.b09_expire_personal_location_points()','EXECUTE') OR has_table_privilege(role_name,'scc."PersonalLocationPoint"','SELECT,INSERT,UPDATE,DELETE')) THEN RAISE EXCEPTION 'private ACL change'; END IF;
 bad:=false; BEGIN UPDATE scc.gps_raw_retention_policy_v1 SET enabled=false,activated_at=NULL WHERE singleton; EXCEPTION WHEN raise_exception THEN bad:=true; END; IF NOT bad THEN RAISE EXCEPTION 'unsafe elapsed TTL rollback'; END IF;
 RAISE NOTICE 'M99 captured sparse dates, Thai midnight, scope, paging, bounded purge, late arrival, deletion and ACL PASS';
END $test$;
ROLLBACK;
