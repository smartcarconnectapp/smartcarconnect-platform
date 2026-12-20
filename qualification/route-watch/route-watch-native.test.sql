\set ON_ERROR_STOP on
BEGIN;
ALTER TABLE scc."PersonalLocationPoint" ENABLE TRIGGER route_watch_after_accepted_fix;
DO $fixture$
DECLARE
 t timestamptz(3):=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 guest_subj uuid:=gen_random_uuid(); guest_sid uuid:=gen_random_uuid(); guest uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 legacy uuid:=gen_random_uuid(); share uuid:=gen_random_uuid(); free_share uuid:=gen_random_uuid(); proof text:=repeat('a',64);
 out_id uuid:=gen_random_uuid(); e uuid; j jsonb; hop integer;
 consent jsonb:='{"consent":true,"permission":true,"watchPolicy":"OWNER_WATCH_V1"}';
 setup jsonb:='{"action":"configure","revision":0,"mode":"routine","route":[[15.700,100.100],[15.730,100.110]],"toleranceMeters":120}';
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'loopback only';END IF;
 INSERT INTO auth.users(id) VALUES(subj),(guest_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(guest_sid,guest_subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(guest,guest_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','watch test fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t),(gen_random_uuid(),g,guest,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,usr,proof,t-interval '1 day',t+interval '1 day');
 IF scc.owner_route_watch(guest_subj,guest_sid,v,p,g,'PERSONAL',setup)->>'status' IS DISTINCT FROM 'denied'
  OR scc.owner_route_watch(subj,sid,v,p,g,'COMPANY',setup)->>'status' IS DISTINCT FROM 'denied'
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup||'{"route":[[15.7,100.1],[17,110]]}')->>'status' IS DISTINCT FROM 'invalid'
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup)->>'revision' IS DISTINCT FROM '1'
  OR scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup)->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'owner configuration or revision';END IF;
 IF scc.b09_personal_phone_location(d,proof,'start',legacy,v,p,g,consent-'watchPolicy')->>'status' IS DISTINCT FROM 'ready'
  OR EXISTS(SELECT 1 FROM scc.route_watch_run WHERE share_id=legacy)
  OR scc.b09_personal_phone_location(d,proof,'stop',legacy,v,p,g,'{}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'old APK activated a watch';END IF;
 j:=scc.route_watch_start('personal',d,proof,share,v,p,g,consent);
 IF j->>'status' IS DISTINCT FROM 'ready'
  OR (SELECT profile_revision FROM scc.route_watch_run WHERE share_id=share) IS DISTINCT FROM 1
 THEN RAISE EXCEPTION 'consented activation %, revision %',j,(SELECT profile_revision FROM scc.route_watch_run WHERE share_id=share);END IF;
 -- This fixture moves its own clock, not Production data or phone cadence.
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '30 minutes',"endsAt"=t+interval '60 minutes' WHERE id=share;
 UPDATE scc.route_watch_consent SET consented_at=t-interval '30 minutes' WHERE share_id=share;
 FOR hop IN 1..6 LOOP
  e:=CASE WHEN hop=2 THEN out_id ELSE gen_random_uuid() END;
  INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
   VALUES(share,e,t-make_interval(mins=>31-hop*5),t-make_interval(mins=>31-hop*5),t+interval '23 hours',
    CASE WHEN hop<5 THEN 15.81 ELSE 15.71 END,100.103,CASE WHEN hop=4 THEN 90 ELSE 10 END);
  IF hop=1 AND (SELECT state FROM scc.route_watch_run WHERE share_id=share)<>'verify' THEN RAISE EXCEPTION 'one sample opened incident';END IF;
  IF hop IN (2,3) AND ((SELECT state FROM scc.route_watch_run WHERE share_id=share)<>'incident'
   OR (SELECT count(*) FROM scc.route_watch_incident WHERE share_id=share)<>1) THEN RAISE EXCEPTION 'event missed or duplicated'; END IF;
  IF hop=4 AND (SELECT state FROM scc.route_watch_run WHERE share_id=share)<>'insufficient' THEN RAISE EXCEPTION 'poor accuracy not marked unknown';END IF;
 END LOOP;
 IF (SELECT state FROM scc.route_watch_run WHERE share_id=share)<>'within'
  OR (SELECT count(*) FROM scc.route_watch_incident WHERE share_id=share AND closed_at IS NOT NULL)<>1
 THEN RAISE EXCEPTION 'return to corridor did not close the incident';END IF;
 j:=scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"read"}');
 IF j->>'currentState' IS DISTINCT FROM 'within' OR j->'history' IS DISTINCT FROM '[]'::jsonb
  OR jsonb_array_length(j->'events')<>1 THEN RAISE EXCEPTION 'owner read or eager coordinate disclosure %', j; END IF;
 IF scc.owner_route_watch(guest_subj,guest_sid,v,p,g,'PERSONAL',jsonb_build_object('action','history','tripId',share))->>'status' IS DISTINCT FROM 'denied'
  OR jsonb_array_length(scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',jsonb_build_object('action','history','tripId',share))->'history')<>6
 THEN RAISE EXCEPTION 'history authorization';END IF;
 IF scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',setup||'{"revision":1,"mode":"free","route":[]}')->>'revision' IS DISTINCT FROM '2'
  OR (SELECT profile_revision FROM scc.route_watch_run WHERE share_id=share) IS DISTINCT FROM 1
 THEN RAISE EXCEPTION 'existing trip not immutable';END IF;
 j:=scc.b09_personal_phone_location(d,proof,'stop',share,v,p,g,'{}');
 IF j->>'status' IS DISTINCT FROM 'ready'
  OR scc.b09_personal_owner_guest_location(subj,sid,v,p,g)->>'sharingState' IS DISTINCT FROM 'stopped'
  OR jsonb_array_length(scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',jsonb_build_object('action','history','tripId',share))->'history')<>6
 THEN RAISE EXCEPTION 'stopped trip leaked into live map or approved history missing';END IF;
 IF scc.route_watch_start('personal',d,proof,free_share,v,p,g,consent)->>'status' IS DISTINCT FROM 'ready'
  OR EXISTS(SELECT 1 FROM scc.route_watch_run WHERE share_id=free_share)
 THEN RAISE EXCEPTION 'free trip should not run an off-route monitor';END IF;
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=clock_timestamp() WHERE id=d;
 IF scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL',jsonb_build_object('action','history','tripId',share))->>'status' IS DISTINCT FROM 'denied'
  OR has_function_privilege('scc_app_login','scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.route_watch_start(text,uuid,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
  OR has_table_privilege('authenticated','scc.route_watch_incident','SELECT')
 THEN RAISE EXCEPTION 'revoke or production-closed ACL';END IF;
END $fixture$;
ROLLBACK;
SELECT 'ROUTE_WATCH_CONSENT_CORRIDOR_DEDUPE_HISTORY_REVOKE_PASS';
