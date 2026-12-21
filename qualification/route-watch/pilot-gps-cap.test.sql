\set ON_ERROR_STOP on
BEGIN;
-- Only the loopback qualification explicitly enables the watcher.
DO $check$
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'loopback only'; END IF;
 IF EXISTS(SELECT 1 FROM scc.route_watch_pilot_window) OR
   (SELECT tgenabled FROM pg_trigger WHERE tgname='route_watch_after_accepted_fix') IS DISTINCT FROM 'D' OR
   has_table_privilege('scc_app_login','scc.route_watch_pilot_window','SELECT') OR
   has_function_privilege('scc_app_login','scc.route_watch_push_claim()','EXECUTE')
 THEN RAISE EXCEPTION 'closed default or ACL drift'; END IF;
END $check$;
ALTER TABLE scc."PersonalLocationPoint" ENABLE TRIGGER route_watch_after_accepted_fix;
DO $fixture$
DECLARE
 t timestamptz(3):=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 other uuid:=gen_random_uuid(); os uuid:=gen_random_uuid(); ou uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 v2 uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid(); sh uuid:=gen_random_uuid();
 proof text:=repeat('b',64); e text:='https://fcm.googleapis.com/fcm/send/pilot-first';
 e2 text:='https://fcm.googleapis.com/fcm/send/pilot-second'; j jsonb; ticket_id uuid; fresh uuid; ordinary uuid:=gen_random_uuid(); public_cutoff timestamptz;
 start_payload jsonb:='{"consent":true,"permission":true,"watchPolicy":"OWNER_WATCH_V1"}';
BEGIN
 INSERT INTO auth.users(id) VALUES(subj),(other);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(os,other);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(ou,other,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','pilot fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t),(gen_random_uuid(),g,ou,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(v,g,'Pilot truck',t),(v2,g,'Other truck',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t),(p2,v2,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,usr,proof,t-interval '1 day',t+interval '1 day'),(d2,usr,repeat('c',64),t-interval '1 day',t+interval '1 day');
 IF scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_start('personal',d,proof,sh,v,p,g,start_payload)->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_push_owner(subj,sid,'register',e)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'missing pilot admitted'; END IF;
 BEGIN
  INSERT INTO scc.route_watch_pilot_window(owner_subject,vehicle_id,period_id,scope_id,device_id,starts_at,expires_at)
  VALUES(subj,v,p,g,d,t,t+interval '31 minutes');
  RAISE EXCEPTION 'oversized window admitted';
 EXCEPTION WHEN check_violation THEN NULL; END;
 INSERT INTO scc.route_watch_pilot_window(owner_subject,vehicle_id,period_id,scope_id,device_id,starts_at,expires_at)
 VALUES(subj,v,p,g,d,t-interval '9 minutes',t+interval '20 minutes');
 IF scc.owner_route_watch(subj,sid,v2,p2,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_route_watch(other,os,v,p,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_route_watch(subj,sid,v,p,g,'COMPANY','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_route_watch(subj,os,v,p,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_push_owner(other,os,'register',e)->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_start('personal',d2,repeat('c',64),sh,v,p,g,start_payload)->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_start('personal',d,proof,sh,v2,p2,g,start_payload)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'scope isolation failed'; END IF;
 INSERT INTO scc.route_watch_profile(vehicle_id,period_id,revision,mode,route,tolerance_m)
 VALUES(v,p,7,'free','[]',180);
 j:=scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"configure","revision":0,"mode":"routine","route":[[15.700,100.100],[15.730,100.110]],"toleranceMeters":120}');
 IF j->>'status' IS DISTINCT FROM 'ready' OR j->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'pilot configuration failed'; END IF;
 IF scc.route_watch_push_owner(subj,sid,'register',e)->>'registered' IS DISTINCT FROM 'true'
 OR scc.route_watch_push_owner(subj,sid,'register',e2)->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'one pilot receiver not enforced'; END IF;
 j:=scc.b09_personal_phone_location(d,proof,'start',ordinary,v,p,g,'{"consent":true,"permission":true}');
 IF j->>'status' IS DISTINCT FROM 'ready' OR
  scc.route_watch_start('personal',d,proof,ordinary,v,p,g,start_payload)->>'status' IS DISTINCT FROM 'conflict'
 OR (SELECT "endsAt" FROM scc."PersonalLocationShare" WHERE id=ordinary)<t+interval '7 hours'
 THEN RAISE EXCEPTION 'ordinary share was blocked or converted'; END IF;
 PERFORM scc.b09_personal_phone_location(d,proof,'stop',ordinary,v,p,g,'{}');
 j:=scc.route_watch_start('personal',d,proof,sh,v,p,g,start_payload);
 SELECT date_trunc('milliseconds',expires_at) INTO public_cutoff FROM scc.route_watch_pilot_window;
 IF j->>'status' IS DISTINCT FROM 'ready' OR (j->>'endsAt')::timestamptz IS DISTINCT FROM public_cutoff
 OR (SELECT "endsAt" FROM scc."PersonalLocationShare" WHERE id=sh) IS DISTINCT FROM public_cutoff
 OR (scc.b09_personal_phone_location(d,proof,'permit',sh,v,p,g,'{}')->>'endsAt')::timestamptz IS DISTINCT FROM public_cutoff
 THEN RAISE EXCEPTION 'pilot start or permit fails to cap GPS'; END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '8 minutes' WHERE id=sh;
 UPDATE scc.route_watch_consent SET consented_at=t-interval '8 minutes' WHERE share_id=sh;
 INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(sh,gen_random_uuid(),t-interval '6 minutes',t-interval '6 minutes',t+interval '23 hours',15.81,100.103,10),
 (sh,gen_random_uuid(),t-interval '1 minute',t-interval '1 minute',t+interval '23 hours',15.81,100.103,10);
 SELECT q.ticket INTO ticket_id FROM scc.route_watch_push_claim() q WHERE q.endpoint=e;
 IF ticket_id IS NULL OR (SELECT count(*) FROM scc.route_watch_incident WHERE share_id=sh)<>1
 OR (SELECT count(*) FROM scc.route_watch_delivery)<>1 OR scc.route_watch_push_recheck(ticket_id) IS DISTINCT FROM e
 THEN RAISE EXCEPTION 'same incident should yield one opted-in notification'; END IF;
 UPDATE scc.route_watch_pilot_window SET revoked_at=clock_timestamp();
 IF (SELECT "stoppedAt" FROM scc."PersonalLocationShare" WHERE id=sh) IS NULL
 OR scc.b09_personal_phone_location(d,proof,'permit',sh,v,p,g,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_phone_location(d,proof,'ingest',sh,v,p,g,jsonb_build_object(
  'eventId',gen_random_uuid(),'occurredAt',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
  'latitude',15.80,'longitude',100.103,'accuracyMeters',10))->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'pilot permit or position leaked after revoke'; END IF;
 IF scc.route_watch_push_recheck(ticket_id) IS NOT NULL OR EXISTS(SELECT 1 FROM scc.route_watch_push_claim())
 OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'revoked lease was used'; END IF;
 UPDATE scc.route_watch_pilot_window SET revoked_at=NULL,expires_at=t-interval '1 second';
 IF scc.route_watch_push_recheck(ticket_id) IS NOT NULL OR EXISTS(SELECT 1 FROM scc.route_watch_push_claim())
 OR scc.route_watch_push_owner(subj,sid,'inbox',NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'expired lease was used'; END IF;
 INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(sh,gen_random_uuid(),t,t,t+interval '23 hours',15.81,100.103,10);
 IF (SELECT sample_at FROM scc.route_watch_run WHERE share_id=sh) IS DISTINCT FROM t-interval '1 minute'
 THEN RAISE EXCEPTION 'watch still processed fixes after expiry'; END IF;
 IF (SELECT revision FROM scc.route_watch_profile WHERE vehicle_id=v AND period_id=p) IS DISTINCT FROM 7
 THEN RAISE EXCEPTION 'ordinary route profile was mutated'; END IF;
 fresh:=gen_random_uuid();
 UPDATE scc.route_watch_pilot_window SET id=fresh,starts_at=t,expires_at=t+interval '20 minutes';
 j:=scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}');
 IF j->>'revision' IS DISTINCT FROM '0' OR jsonb_array_length(j->'trips')<>0 OR jsonb_array_length(j->'events')<>0
 OR scc.route_watch_push_recheck(ticket_id) IS NOT NULL
 OR scc.route_watch_push_owner(subj,sid,'status',e)->>'registered' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'new pilot reused data or opt-in'; END IF;
END $fixture$;
\if :{?position_only_pilot}
DO $position$
DECLARE
 w scc.route_watch_pilot_window%ROWTYPE; sh uuid:=gen_random_uuid(); j jsonb;
 t timestamptz(3); digest text:=repeat('b',64);
 pos jsonb:='{"consent":true,"permission":true,"watchPolicy":"OWNER_POSITION_ONLY_V1"}';
BEGIN
 SELECT * INTO STRICT w FROM scc.route_watch_pilot_window;
 IF scc.route_watch_start('personal',w.device_id,digest,sh,w.vehicle_id,w.period_id,w.scope_id,pos)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'route pilot accepted position-only start'; END IF;
 UPDATE scc.route_watch_pilot_window SET purpose='position' RETURNING * INTO w;
 IF scc.route_watch_start('personal',w.device_id,digest,sh,w.vehicle_id,w.period_id,w.scope_id,pos||'{"watchPolicy":"OWNER_WATCH_V1"}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'position pilot accepted monitoring start'; END IF;
 INSERT INTO scc.route_watch_pilot_profile(vehicle_id,period_id,revision,mode,route,tolerance_m,pilot_window_id)
 VALUES(w.vehicle_id,w.period_id,1,'routine','[[15.700,100.100],[15.730,100.110]]',120,w.id);
 j:=scc.route_watch_start('personal',w.device_id,digest,sh,w.vehicle_id,w.period_id,w.scope_id,pos);
 IF j->>'status' IS DISTINCT FROM 'ready'
 OR (j->>'endsAt')::timestamptz IS DISTINCT FROM date_trunc('milliseconds',w.expires_at)
 OR EXISTS(SELECT FROM scc.route_watch_run WHERE share_id=sh)
 THEN RAISE EXCEPTION 'position-only start failed to cap or created a monitoring run: %',j->>'status'; END IF;
 t:=clock_timestamp();
 j:=scc.b09_personal_phone_location(w.device_id,digest,'ingest',sh,w.vehicle_id,w.period_id,w.scope_id,jsonb_build_object(
 'eventId',gen_random_uuid(),'occurredAt',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
 'latitude',15.810,'longitude',100.103,'accuracyMeters',10));
 IF j->>'status' IS DISTINCT FROM 'ready' OR NOT EXISTS(SELECT FROM scc."PersonalLocationPoint" WHERE "shareId"=sh)
 OR EXISTS(SELECT FROM scc.route_watch_incident WHERE share_id=sh)
 THEN RAISE EXCEPTION 'ordinary point was not stored independently: %',j->>'status'; END IF;
 j:=scc.b09_owner_location_with_personal(w.owner_subject,
   (SELECT id FROM auth.sessions WHERE user_id=w.owner_subject LIMIT 1),
   w.vehicle_id,w.period_id,w.scope_id);
 IF j->>'status' IS DISTINCT FROM 'ready' OR (j#>>'{latest,latitude}')::numeric IS DISTINCT FROM 15.810
 OR (j#>>'{latest,longitude}')::numeric IS DISTINCT FROM 100.103
 THEN RAISE EXCEPTION 'owner map snapshot did not contain the saved fix'; END IF;
 UPDATE scc.route_watch_pilot_window SET revoked_at=clock_timestamp() WHERE id=w.id;
 IF (SELECT "stoppedAt" FROM scc."PersonalLocationShare" WHERE id=sh) IS NULL
 OR scc.b09_personal_phone_location(w.device_id,digest,'permit',sh,w.vehicle_id,w.period_id,w.scope_id,'{}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'position-only pilot survived revocation'; END IF;
END $position$;
SELECT 'POSITION_ONLY_SAVED_NO_MONITORING_RUN_AND_REVOKED_NATIVE_PASS';
\endif
ROLLBACK;
SELECT 'PILOT_GPS_HARD_CAP_AND_REVOKE_NATIVE_PASS';
