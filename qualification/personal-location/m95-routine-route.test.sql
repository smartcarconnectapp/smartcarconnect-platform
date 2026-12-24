BEGIN;
DO $test$
DECLARE t timestamptz:=date_trunc('milliseconds',clock_timestamp()); started timestamptz;
 owner_sub uuid:=gen_random_uuid(); owner_sid uuid:=gen_random_uuid(); viewer_sub uuid:=gen_random_uuid();viewer_sid uuid:=gen_random_uuid();
 u uuid:=gen_random_uuid();viewer uuid:=gen_random_uuid();g uuid:=gen_random_uuid();v uuid:=gen_random_uuid();p uuid:=gen_random_uuid();d uuid:=gen_random_uuid();
 edge uuid:=gen_random_uuid();legacy uuid:=gen_random_uuid();r jsonb; key text; snap timestamptz; cursor_at timestamptz; total int:=0;n int; i int; req uuid; another uuid; old_share uuid:=gen_random_uuid();gap_share uuid:=gen_random_uuid(); saved uuid; preview jsonb; live uuid:=gen_random_uuid(); m95_notice_id uuid; sample_time timestamptz; ev jsonb;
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
 started:=t-interval '1 hour';
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(edge,v,p,g,u,d,started,started+interval '8 hours',started+interval '5 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(edge,started,1);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT edge,gen_random_uuid(),started+tick*interval '15 seconds',started+tick*interval '15 seconds'+interval '1 second',t+interval '1 day',
 15+least(tick,10)*0.0005,100+greatest(0,tick-10)*0.0005,5 FROM generate_series(0,19) tick;
 r:=scc.gps_edge_owner_history_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,NULL,NULL,NULL);
 key:=r#>>'{rounds,0,roundKey}';
 preview:=scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','preview','roundKey',key));
 IF preview->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(preview->'alignment')<>3 THEN RAISE EXCEPTION 'observed corner not retained: %',preview; END IF;
 IF scc.gps_routine_route_owner_v1(viewer_sub,viewer_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','preview','roundKey',key))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'viewer allowed'; END IF;
 r:=scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','save','roundKey',key,'name','Test route','shapeChecksum',repeat('0',64)));
 IF r->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'unreviewed shape allowed'; END IF;
 r:=scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','save','roundKey',key,'name','Test route','shapeChecksum',preview->>'shapeChecksum'));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'save failed: %',r; END IF;
 saved:=(r#>>'{savedRoute,id}')::uuid;
 IF NOT EXISTS(SELECT FROM scc.gps_routine_verified_route WHERE draft_id=saved) THEN RAISE EXCEPTION 'no provenance';END IF;
 r:=scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','save','roundKey',key,'name','Test route','shapeChecksum',preview->>'shapeChecksum'));
 IF r->>'status' IS DISTINCT FROM 'name_exists' THEN RAISE EXCEPTION 'duplicate name permitted';END IF;
 DELETE FROM scc."PersonalLocationPoint" WHERE "shareId"=edge;
 r:=scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'routes')<>1 OR r#>>'{routes,0,id}' IS DISTINCT FROM saved::text THEN RAISE EXCEPTION 'saved template lost with raw points';END IF;
 IF scc.gps_routine_route_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','preview','roundKey',key))->>'status' IS DISTINCT FROM 'trip_incomplete' THEN RAISE EXCEPTION 'missing points accepted';END IF;
 -- Legacy shares have no new consent, and selecting a route does not start tracking.
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','set','routeId',saved,'toleranceMeters',200));
 IF r->>'status' IS DISTINCT FROM 'ready' OR EXISTS(SELECT FROM scc.gps_routine_share) THEN RAISE EXCEPTION 'policy setup started tracking';END IF;
 IF scc.gps_routine_policy_owner_v1(viewer_sub,viewer_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','set','routeId',saved,'toleranceMeters',200))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'viewer policy';END IF;
 r:=scc.gps_routine_start_v1('personal',d,repeat('c',64),live,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true,"routineNoticePolicy":"ROUTINE_ROUTE_V1"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT FROM scc.gps_routine_share WHERE share_id=live) THEN RAISE EXCEPTION 'consented start failed %',r;END IF;
 -- Isolated fixture time only: preserve normal authorization in actual batch.
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '5 minutes',"endsAt"=t+interval '7 hours' WHERE id=live;
 UPDATE scc.gps_routine_share SET consented_at=t-interval '5 minutes' WHERE share_id=live;
 ev:='[]';
 FOR i IN 0..3 LOOP
  sample_time:=t-interval '60 seconds'+i*interval '15 seconds';
  ev:=ev||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char(sample_time AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.005,'longitude',100.02,'accuracyMeters',5));
 END LOOP;
 r:=scc.gps_edge_batch_v1('personal',d,repeat('c',64),live,v,p,g,jsonb_build_object('events',ev));
 IF r->>'accepted' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'batch %',r;END IF;
 SELECT id INTO m95_notice_id FROM scc.gps_routine_notice WHERE share_id=live;
 IF m95_notice_id IS NULL OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=live)<>1 THEN RAISE EXCEPTION 'sustained excursion failed';END IF;
 r:=scc.gps_edge_batch_v1('personal',d,repeat('c',64),live,v,p,g,jsonb_build_object('events',ev));
 IF r->>'replayed' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=live)<>1 THEN RAISE EXCEPTION 'duplicate route notice';END IF;
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','ack','noticeId',m95_notice_id));
 IF r->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT FROM scc.gps_routine_notice_ack WHERE notice_id=m95_notice_id) THEN RAISE EXCEPTION 'ack failed';END IF;
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','set','routeId',NULL,'toleranceMeters',200));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'routeId' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'disable failed';END IF;
 IF scc.b09_personal_phone_location(d,repeat('c',64),'stop',live,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'explicit stop failed';END IF;
 IF has_function_privilege('scc_app_login','scc.gps_routine_route_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'premature runtime grant'; END IF;
 RAISE NOTICE 'M95 route preview, preserved corner, review checksum, owner scope, unique name, independent retention and closed ACL PASS';
END $test$;
ROLLBACK;