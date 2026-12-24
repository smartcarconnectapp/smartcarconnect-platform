BEGIN;
DO $test$
DECLARE t timestamptz:=date_trunc('milliseconds',clock_timestamp()); started timestamptz;
 owner_sub uuid:=gen_random_uuid(); owner_sid uuid:=gen_random_uuid(); viewer_sub uuid:=gen_random_uuid();viewer_sid uuid:=gen_random_uuid();
 u uuid:=gen_random_uuid();viewer uuid:=gen_random_uuid();g uuid:=gen_random_uuid();v uuid:=gen_random_uuid();p uuid:=gen_random_uuid();d uuid:=gen_random_uuid();
 edge uuid:=gen_random_uuid();legacy uuid:=gen_random_uuid();r jsonb; key text; snap timestamptz; cursor_at timestamptz; total int:=0;n int; i int; req uuid; another uuid; old_share uuid:=gen_random_uuid();gap_share uuid:=gen_random_uuid(); saved uuid; preview jsonb; live uuid:=gen_random_uuid(); m95_notice_id uuid; sample_time timestamptz; ev jsonb; ticket uuid; request uuid:=gen_random_uuid(); endpoint text:='https://fcm.googleapis.com/fcm/send/routine-fixture'; vapid text:=repeat('A',87); legacy_live uuid:=gen_random_uuid(); rearm_live uuid:=gen_random_uuid();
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
 INSERT INTO scc.home_share_request(id,subject,browser_session,device_id,kind,vehicle_id,period_id,scope_id,action,issued_at,expires_at,consumed_at)
 VALUES(request,owner_sub,owner_sid,d,'PERSONAL',v,p,g,'start',t-interval '1 second',t+interval '89 seconds',statement_timestamp());
 IF NOT scc.gps_routine_claim_offer_v1(request,d,repeat('c',64)) OR scc.gps_routine_claim_offer_v1(request,d,repeat('d',64)) THEN RAISE EXCEPTION 'offer boundary';END IF;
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
 r:=scc.gps_routine_batch_v1('personal',d,repeat('c',64),live,v,p,g,jsonb_build_object('events',ev),false,false);
 IF r->>'accepted' IS DISTINCT FROM '4' OR r->>'routinePushPending' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'batch %',r;END IF;
 SELECT id INTO m95_notice_id FROM scc.gps_routine_notice WHERE share_id=live;
 IF m95_notice_id IS NULL OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=live)<>1 THEN RAISE EXCEPTION 'sustained excursion failed';END IF;
 r:=scc.gps_routine_batch_v1('personal',d,repeat('c',64),live,v,p,g,jsonb_build_object('events',ev),false,false);
 IF r->>'replayed' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=live)<>1 THEN RAISE EXCEPTION 'duplicate route notice';END IF;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(owner_sub,owner_sid,NULL)->'events')<>1 OR jsonb_array_length(scc.gps_routine_inbox_v1(viewer_sub,viewer_sid,NULL)->'events')<>0 THEN RAISE EXCEPTION 'inbox authorization';END IF;
 IF scc.gps_routine_inbox_v1(viewer_sub,viewer_sid,m95_notice_id)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'viewer acknowledged';END IF;
 IF scc.gps_routine_push_owner_v1(owner_sub,owner_sid,'register',endpoint,vapid)->>'registered' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'push subscription';END IF;
 IF scc.gps_routine_push_owner_v1(viewer_sub,viewer_sid,'register',endpoint,vapid)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'endpoint takeover';END IF;
 SELECT q.ticket INTO ticket FROM scc.gps_routine_push_claim_v1(live,vapid) q;
 IF ticket IS NULL OR scc.gps_routine_push_recheck_v1(ticket,vapid) IS DISTINCT FROM endpoint THEN RAISE EXCEPTION 'push claim/recheck';END IF;
 PERFORM scc.gps_routine_push_finish_v1(ticket,'accepted');
 IF EXISTS(SELECT FROM scc.gps_routine_push_claim_v1(live,vapid)) THEN RAISE EXCEPTION 'duplicate push';END IF;
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','ack','noticeId',m95_notice_id));
 IF r->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT FROM scc.gps_routine_notice_ack WHERE notice_id=m95_notice_id) THEN RAISE EXCEPTION 'ack failed';END IF;
 IF scc.gps_routine_inbox_v1(owner_sub,owner_sid,m95_notice_id)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'global ack replay';END IF;
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','set','routeId',NULL,'toleranceMeters',200));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'routeId' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'disable failed';END IF;
 IF scc.b09_personal_phone_location(d,repeat('c',64),'stop',live,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'explicit stop failed';END IF;
 -- Older APK start must never acquire route monitoring even if its request is replayed with opt-in.
 r:=scc.gps_routine_policy_owner_v1(owner_sub,owner_sid,v,p,g,'PERSONAL',false,jsonb_build_object('action','set','routeId',saved,'toleranceMeters',200));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'reselect route';END IF;
 r:=scc.gps_edge_start_v1('personal',d,repeat('c',64),legacy_live,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'ordinary start';END IF;
 PERFORM scc.gps_routine_start_v1('personal',d,repeat('c',64),legacy_live,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true,"routineNoticePolicy":"ROUTINE_ROUTE_V1"}');
 IF EXISTS(SELECT FROM scc.gps_routine_share WHERE share_id=legacy_live) THEN RAISE EXCEPTION 'retroactive consent';END IF;
 PERFORM scc.b09_personal_phone_location(d,repeat('c',64),'stop',legacy_live,v,p,g,'{}');
 r:=scc.gps_routine_start_v1('personal',d,repeat('c',64),rearm_live,v,p,g,'{"consent":true,"permission":true,"archiveConsent":true,"routineNoticePolicy":"ROUTINE_ROUTE_V1"}');
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'rearm start';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '10 minutes',"endsAt"=t+interval '7 hours' WHERE id=rearm_live;
 UPDATE scc.gps_routine_share SET consented_at=t-interval '10 minutes' WHERE share_id=rearm_live;
 -- Exercise the accepted-fix trigger with isolated historical timestamps only.
 FOR i IN 0..13 LOOP
  sample_time:=t-interval '9 minutes'+i*interval '15 seconds'+CASE WHEN i>=3 THEN interval '90 seconds' ELSE interval '0' END;
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(rearm_live,gen_random_uuid(),sample_time,sample_time+interval '1 second',t+interval '1 day',15.005,
   CASE WHEN i BETWEEN 7 AND 9 THEN 100.002 ELSE 100.02 END,CASE WHEN i IN (1,6) THEN 80 ELSE 5 END);
  IF i<=4 AND EXISTS(SELECT FROM scc.gps_routine_notice WHERE share_id=rearm_live) THEN RAISE EXCEPTION 'bad accuracy/gap false alert';END IF;
 END LOOP;
 IF (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=rearm_live)<>2 THEN RAISE EXCEPTION 'rearm first two independent excursions'; END IF;
 -- First confirmed inside then a second sustained outside produces exactly one new notice.
 FOR i IN 0..5 LOOP
  sample_time:=t-interval '3 minutes'+i*interval '15 seconds';
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(rearm_live,gen_random_uuid(),sample_time,sample_time+interval '1 second',t+interval '1 day',15.005,CASE WHEN i<3 THEN 100.002 ELSE 100.02 END,5);
 END LOOP;
 IF (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=rearm_live)<>3 THEN RAISE EXCEPTION 'verified rearm failed';END IF;
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=t WHERE id=d;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(owner_sub,owner_sid,NULL)->'events')<>0 THEN RAISE EXCEPTION 'revoked reporter visible';END IF;
 IF has_function_privilege('scc_app_login','scc.gps_routine_route_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'premature runtime grant'; END IF;
 RAISE NOTICE 'M95 route preview, preserved corner, review checksum, owner scope, unique name, independent retention and closed ACL PASS';
END $test$;
ROLLBACK;