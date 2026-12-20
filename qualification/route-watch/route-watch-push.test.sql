\set ON_ERROR_STOP on
BEGIN;
ALTER TABLE scc."PersonalLocationPoint" ENABLE TRIGGER route_watch_after_accepted_fix;
DO $fixture$
DECLARE
 t timestamptz(3):=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 stranger uuid:=gen_random_uuid(); stranger_sid uuid:=gen_random_uuid(); stranger_id uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 sh uuid:=gen_random_uuid(); proof text:=repeat('b',64);
 e text:='https://fcm.googleapis.com/fcm/send/fixture-1'; e2 text:='https://fcm.googleapis.com/fcm/send/fixture-late';
 e3 text:='https://fcm.googleapis.com/fcm/send/fixture-revoked';
 claimed uuid; next_ticket uuid; j jsonb;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'loopback only';END IF;
 INSERT INTO auth.users(id) VALUES(subj),(stranger);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(stranger_sid,stranger);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(stranger_id,stranger,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','push test fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t),(gen_random_uuid(),g,stranger_id,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(v,g,'Fixture truck',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(d,usr,proof,t-interval '1 day',t+interval '1 day');
 IF scc.route_watch_push_owner(stranger,stranger_sid,'register',e)->>'status' IS DISTINCT FROM 'denied'
 OR scc.route_watch_push_owner(subj,sid,'register',e)->>'registered' IS DISTINCT FROM 'true'
 OR scc.route_watch_push_owner(subj,sid,'register',e3)->>'registered' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'permission or initial opt-in'; END IF;
 j:=scc.owner_route_watch(subj,sid,v,p,g,'PERSONAL','{"action":"configure","revision":0,"mode":"routine","route":[[15.700,100.100],[15.730,100.110]],"toleranceMeters":120}');
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'configure failed'; END IF;
 j:=scc.route_watch_start('personal',d,proof,sh,v,p,g,'{"consent":true,"permission":true,"watchPolicy":"OWNER_WATCH_V1"}');
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'start failed'; END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '12 minutes',"endsAt"=t+interval '1 hour' WHERE id=sh;
 UPDATE scc.route_watch_consent SET consented_at=t-interval '12 minutes' WHERE share_id=sh;
 INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 VALUES(sh,gen_random_uuid(),t-interval '6 minutes',t-interval '6 minutes',t+interval '23 hours',15.81,100.103,10),
 (sh,gen_random_uuid(),t-interval '1 minute',t-interval '1 minute',t+interval '23 hours',15.81,100.103,10);
 IF (SELECT count(*) FROM scc.route_watch_incident WHERE share_id=sh)<>1 THEN RAISE EXCEPTION 'no incident'; END IF;
 PERFORM scc.route_watch_push_owner(subj,sid,'register',e2);
 SELECT q.ticket INTO claimed FROM scc.route_watch_push_claim() q WHERE q.endpoint=e;
 IF claimed IS NULL OR (SELECT count(*) FROM scc.route_watch_delivery)<>2 OR EXISTS(SELECT 1 FROM scc.route_watch_push_claim())
  OR scc.route_watch_push_recheck(claimed) IS DISTINCT FROM e THEN RAISE EXCEPTION 'no scoped claim, wrong fanout or duplicate';END IF;
 PERFORM scc.route_watch_push_finish(claimed,'retry');
 IF EXISTS(SELECT 1 FROM scc.route_watch_push_claim()) THEN RAISE EXCEPTION 'no backoff';END IF;
 UPDATE scc.route_watch_delivery SET due=statement_timestamp()-interval '1 second' WHERE ticket=claimed;
 SELECT q.ticket INTO next_ticket FROM scc.route_watch_push_claim() q WHERE q.endpoint=e;
 IF next_ticket IS NULL OR next_ticket=claimed OR scc.route_watch_push_recheck(claimed) IS NOT NULL THEN RAISE EXCEPTION 'stale lease';END IF;
 PERFORM scc.route_watch_push_finish(next_ticket,'accepted');
 IF (SELECT state FROM scc.route_watch_delivery WHERE ticket=next_ticket) IS DISTINCT FROM 'accepted' THEN RAISE EXCEPTION 'not accepted';END IF;
 SELECT ticket INTO claimed FROM scc.route_watch_delivery dd JOIN scc.route_watch_subscription b ON b.id=dd.subscription WHERE b.endpoint=e3;
 IF scc.route_watch_push_recheck(claimed) IS DISTINCT FROM e3 THEN RAISE EXCEPTION 'expected second subscribed device';END IF;
 PERFORM scc.route_watch_push_owner(subj,sid,'revoke',e3);
 IF scc.route_watch_push_recheck(claimed) IS NOT NULL THEN RAISE EXCEPTION 'revocation not respected';END IF;
 j:=scc.route_watch_push_owner(subj,sid,'inbox',null);
 IF jsonb_array_length(j->'events')<>1 OR j->'events'->0?'endpoint' OR j->'events'->0?'latitude'
 OR scc.route_watch_push_owner(stranger,stranger_sid,'inbox',null)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'inbox leaked or missing';END IF;
 UPDATE scc."PersonalLocationShare" SET "stoppedAt"=clock_timestamp() WHERE id=sh;
 IF jsonb_array_length(scc.route_watch_push_owner(subj,sid,'inbox',null)->'events')<>0
 OR has_function_privilege('scc_app_login','scc.route_watch_push_claim()','EXECUTE')
 OR has_table_privilege('authenticated','scc.route_watch_subscription','SELECT')
 THEN RAISE EXCEPTION 'stop or closed ACL failed';END IF;
END $fixture$;
ROLLBACK;
SELECT 'OWNER_ROUTE_PUSH_OPT_IN_CLAIM_RETRY_REVOKE_INBOX_PASS';
