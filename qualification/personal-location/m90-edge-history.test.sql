BEGIN;
DO $test$
DECLARE t timestamptz:=date_trunc('milliseconds',clock_timestamp()); started timestamptz;
 owner_sub uuid:=gen_random_uuid(); owner_sid uuid:=gen_random_uuid(); viewer_sub uuid:=gen_random_uuid();viewer_sid uuid:=gen_random_uuid();
 u uuid:=gen_random_uuid();viewer uuid:=gen_random_uuid();g uuid:=gen_random_uuid();v uuid:=gen_random_uuid();p uuid:=gen_random_uuid();d uuid:=gen_random_uuid();
 edge uuid:=gen_random_uuid();legacy uuid:=gen_random_uuid();r jsonb; key text; snap timestamptz; cursor_at timestamptz; total int:=0;n int; i int; req uuid; another uuid; old_share uuid:=gen_random_uuid();gap_share uuid:=gen_random_uuid();
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(owner_sub),(viewer_sub);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_sid,owner_sub),(viewer_sid,viewer_sub);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,owner_sub,t),(viewer,viewer_sub,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','history fixture',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t),(gen_random_uuid(),g,viewer,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '10 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,u,repeat('c',64),t-interval '10 days',t+interval '1 day');
 started:=t-interval '2 days';
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(edge,v,p,g,u,d,started,started+interval '8 hours',started+interval '8 hours'-interval '1 second'),
 (legacy,v,p,g,u,d,t-interval '3 days',t-interval '3 days'+interval '1 hour',t-interval '3 days'+interval '59 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(edge,started,1);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT edge,gen_random_uuid(),started+series.tick*interval '15 seconds',started+series.tick*interval '15 seconds'+interval '1 second', started+series.tick*interval '15 seconds'+interval '1 day',15,100,8 FROM generate_series(0,1919) AS series(tick);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(legacy,gen_random_uuid(),t-interval '3 days',t-interval '3 days',t-interval '2 days',14,100,8);
 r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,NULL,NULL,NULL);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'rounds')<>1 OR jsonb_array_length(r->'points')<>0 THEN RAISE EXCEPTION 'catalog or legacy visibility'; END IF;
 key:=r#>>'{rounds,0,roundKey}';snap:=(r->>'snapshotAt')::timestamptz;
 FOR i IN 1..4 LOOP
  r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,key,cursor_at,snap);
  n:=jsonb_array_length(r->'points');total:=total+n;
  IF r->>'status'<>'ready' OR n<>(CASE WHEN i<4 THEN 500 ELSE 420 END) OR (r->>'hasMore')::boolean IS DISTINCT FROM (i<4)
  THEN RAISE EXCEPTION 'page % length or hasMore',i; END IF;
  cursor_at:=(r->>'nextAfter')::timestamptz;
 END LOOP;
 IF total<>1920 THEN RAISE EXCEPTION 'lost round points'; END IF;
 IF scc.gps_edge_owner_history_v1(viewer_sub,viewer_sid,v,p,g,'PERSONAL',false,key,NULL,snap)->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_owner_history_v1(owner_sub,viewer_sid,v,p,g,'PERSONAL',false,key,NULL,snap)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'foreign session or viewer allowed'; END IF;
 IF scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,repeat('0',64),NULL,snap)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'wrong round key'; END IF;
 -- Confirm bounded seven-day raw deletion independently of 24-hour historical access.
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(old_share,v,p,g,u,d,t-interval '8 days',t-interval '8 days'+interval '5 hours',t-interval '8 days'+interval '5 hours'-interval '1 second');
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT old_share,gen_random_uuid(),t-interval '8 days'+series.tick*interval '15 seconds',t-interval '8 days'+series.tick*interval '15 seconds'+interval '1 second',t-interval '7 days',15,100,8
 FROM generate_series(0,1000) AS series(tick);
 IF scc.b09_expire_personal_location_points()<>1000 OR scc.b09_expire_personal_location_points()<>1
 OR (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=edge)<>1920 THEN RAISE EXCEPTION 'raw seven-day purge exceeded bound or lost retained history'; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt")
 VALUES(gap_share,v,p,g,u,d,t-interval '30 minutes',t+interval '7 hours');
 INSERT INTO scc.gps_edge_share_consent VALUES(gap_share,t-interval '30 minutes',1);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(gap_share,gen_random_uuid(),t-interval '25 minutes',t-interval '16 minutes',t+interval '1 day',15,100,10);
 PERFORM scc.stationary_scan_signal_gaps();
 IF NOT EXISTS(SELECT FROM scc.location_gap_notice WHERE share_id=gap_share AND observed_minutes>=24) THEN RAISE EXCEPTION 'late batch hid actual measured gap'; END IF;
 UPDATE scc."PersonalLocationShare" SET "stoppedAt"=t WHERE id=gap_share;
 r:=scc.gps_edge_archive_issue_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',NULL);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'archive issue'; END IF;
 req:=(r->>'requestId')::uuid;
 IF scc.gps_edge_archive_issue_v1(viewer_sub,viewer_sid,v,p,g,'PERSONAL',NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_archive_claim_v1(req,gen_random_uuid(),repeat('c',64))->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_archive_claim_v1(req,d,repeat('b',64))->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'archive incorrect owner/device permitted'; END IF;
 r:=scc.gps_edge_archive_claim_v1(req,d,repeat('c',64));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r#>>'{scope,vehicleId}' IS DISTINCT FROM v::text OR
 scc.gps_edge_archive_claim_v1(req,d,repeat('c',64))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'archive claim or replay'; END IF;
 r:=scc.gps_edge_archive_issue_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',d);another:=(r->>'requestId')::uuid;
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=clock_timestamp() WHERE id=d;
 IF scc.gps_edge_archive_claim_v1(another,d,repeat('c',64))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked device archive allowed'; END IF;
 IF scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,key,NULL,snap)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'revoked device history exposed'; END IF;
 RAISE NOTICE 'M90 history 1920 points in 4 pages at 2 days, legacy 24h, current owner/session, revoked scope PASS';
END $test$;
ROLLBACK;
