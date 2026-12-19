BEGIN;
DO $test$
DECLARE t timestamptz(3):=date_trunc('milliseconds',clock_timestamp());
 os uuid:=gen_random_uuid(); ob uuid:=gen_random_uuid(); xs uuid:=gen_random_uuid(); xb uuid:=gen_random_uuid();
 o uuid:=gen_random_uuid(); x uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid();
 tr uuid:=gen_random_uuid(); device uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); next_w uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 d text:=repeat('a',64); h text:=repeat('b',64); proof text:=repeat('c',64);
 r jsonb; b jsonb; start_body jsonb; click_on uuid:=gen_random_uuid(); click_again uuid:=gen_random_uuid();
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(os),(xs);
 INSERT INTO auth.sessions(id,user_id) VALUES(ob,os),(xb,xs);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,os,t),(x,xs,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','fixture personal',o,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt")
  VALUES(gen_random_uuid(),g,o,'OWNER',t),(gen_random_uuid(),g,x,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt",nickname) VALUES(v,g,t,'fixture authorized vehicle');
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 IF jsonb_array_length(scc.b09_trial_account('vehicles',os,ob,NULL,NULL,NULL,NULL,NULL)->'vehicles') IS DISTINCT FROM 0
  THEN RAISE EXCEPTION 'default trial open'; END IF;
 INSERT INTO scc.b09_owner_trial(id,user_id,vehicle_id,period_id,ownership_id,scope_id,opens_at,closes_at)
  VALUES(tr,o,v,p,g,g,t-interval '1 min',t+interval '40 min');
 r:=scc.b09_trial_account('vehicles',os,ob,NULL,NULL,NULL,NULL,NULL);
 IF jsonb_array_length(r->'vehicles') IS DISTINCT FROM 1
  OR r#>>'{vehicles,0,vehicleId}' IS DISTINCT FROM v::text
  OR r#>>'{vehicles,0,scopeId}' IS DISTINCT FROM g::text
  OR r#>>'{vehicles,0,periodId}' IS DISTINCT FROM p::text
  OR jsonb_array_length(scc.b09_trial_account('vehicles',xs,xb,NULL,NULL,NULL,NULL,NULL)->'vehicles') IS DISTINCT FROM 0
  OR scc.b09_trial_account('issue',os,xb,tr,device,h,proof,NULL)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'trial owner scope failed'; END IF;
 IF scc.b09_trial_account('issue',os,ob,tr,device,h,proof,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'owner issue failed'; END IF;
 IF scc.b09_trial_account('redeem',NULL,NULL,tr,device,h,h,d)->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_trial_account('redeem',NULL,NULL,tr,device,h,proof,d)->>'status' IS DISTINCT FROM 'ready'
  OR scc.b09_trial_account('redeem',NULL,NULL,tr,device,h,proof,h)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'device binding failed'; END IF;
 r:=scc.b09_trial_account('latest',os,ob,tr,NULL,NULL,NULL,NULL);
 IF r->>'sharingState' IS DISTINCT FROM 'not_started' OR r->'latest' IS DISTINCT FROM 'null'::jsonb
 THEN RAISE EXCEPTION 'before Start must not expose a position or a sharing state'; END IF;
 r:=scc.b09_trial_work(device,tr,d,'verify','{}');
 IF r->>'vehicleLabel' IS DISTINCT FROM 'fixture authorized vehicle'
  OR scc.b09_trial_work(device,tr,h,'verify','{}') ? 'vehicleLabel'
 THEN RAISE EXCEPTION 'bound vehicle label exposed on wrong credential'; END IF;
 IF scc.b09_trial_account('switch_on',os,ob,tr,click_on,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'owner toggle not authorized'; END IF;
 start_body:=jsonb_build_object('sessionId',w,'permission',true,'consent',true,'controlRevision',1,'requestId',click_on);
 IF scc.b09_trial_work(device,tr,d,'permit',start_body)->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_trial_work(device,tr,d,'start',start_body||'{"consent":false}')->>'status' IS DISTINCT FROM 'consent_required'
  THEN RAISE EXCEPTION 'GPS not closed before consent'; END IF;
 r:=scc.b09_trial_work(device,tr,d,'start',start_body);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'intervalSeconds' IS DISTINCT FROM '300' THEN RAISE EXCEPTION 'owner start failed: %',r; END IF;
 b:=jsonb_build_object('sessionId',w,'eventId',e,'occurredAt',date_trunc('milliseconds',clock_timestamp()),'latitude',1,'longitude',2,'accuracyMeters',8);
 IF scc.b09_trial_work(device,tr,d,'ingest',b)->>'status' IS DISTINCT FROM 'ready'
  OR scc.b09_trial_work(device,tr,d,'ingest',b)->>'replayed' IS DISTINCT FROM 'true'
  OR scc.b09_trial_work(device,tr,d,'ingest',b||'{"latitude":9}')->>'status' IS DISTINCT FROM 'conflict'
  THEN RAISE EXCEPTION 'ingest or replay failed'; END IF;
 r:=scc.b09_trial_account('latest',os,ob,tr,NULL,NULL,NULL,NULL);
 IF r#>>'{latest,latitude}' IS DISTINCT FROM '1' OR r->>'sharingState' IS DISTINCT FROM 'sharing'
  OR scc.b09_trial_account('latest',xs,xb,tr,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'readback scope failed'; END IF;
 IF scc.b09_trial_work(device,tr,d,'stop',jsonb_build_object('sessionId',w,'controlRevision',2))->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'stop failed'; END IF;
 r:=scc.b09_trial_account('latest',os,ob,tr,NULL,NULL,NULL,NULL);
 IF r->>'sharingState' IS DISTINCT FROM 'stopped' OR r#>>'{latest,latitude}' IS DISTINCT FROM '1'
 THEN RAISE EXCEPTION 'stopped state and last accepted point must be distinguishable'; END IF;
 IF scc.b09_trial_work(device,tr,d,'ingest',b)->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_trial_work(device,tr,d,'start',start_body)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'stop fence failed'; END IF;
 IF scc.b09_trial_account('switch_on',os,ob,tr,click_again,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'owner second toggle not authorized'; END IF;
 r:=scc.b09_trial_work(device,tr,d,'start',start_body||jsonb_build_object('sessionId',next_w,'controlRevision',3,'requestId',click_again));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'restart failed: %',r; END IF;
 r:=scc.b09_trial_work(device,tr,d,'withdraw',jsonb_build_object('sessionId',next_w,'controlRevision',4));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'withdraw failed: %',r; END IF;
 r:=scc.b09_trial_work(device,tr,d,'verify','{}');
 IF r->>'status' IS DISTINCT FROM 'revoked' THEN RAISE EXCEPTION 'revocation not effective: %',r; END IF;
 r:=scc.b09_trial_account('latest',os,ob,tr,NULL,NULL,NULL,NULL);
 IF EXISTS (SELECT 1 FROM scc.b09_owner_sample) OR r->'latest' IS DISTINCT FROM 'null'::jsonb
  OR r->>'sharingState' IS DISTINCT FROM 'not_started'
 THEN RAISE EXCEPTION 'withdraw did not erase trial points and sharing state'; END IF;
 PERFORM scc.b09_trial_purge(tr);
 IF EXISTS (SELECT 1 FROM scc.b09_owner_phone) OR EXISTS(SELECT 1 FROM scc.b09_owner_trial)
 OR EXISTS (SELECT 1 FROM scc."TelemetryObservation") OR EXISTS (SELECT 1 FROM scc."FleetOrganization")
 OR has_table_privilege('scc_app_login','scc.b09_owner_sample','SELECT')
 OR has_function_privilege('authenticated','scc.b09_trial_account(text,uuid,uuid,uuid,uuid,text,text,text)','EXECUTE')
 THEN RAISE EXCEPTION 'purge or privacy boundary failed'; END IF;
END $test$;
ROLLBACK;
SELECT 'B09_OWNER_TRIAL_PG_PASS';
