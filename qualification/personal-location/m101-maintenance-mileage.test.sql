\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only';END IF;END $guard$;
CREATE TEMP TABLE m101_fixture AS SELECT gen_random_uuid() subj,gen_random_uuid() sess,gen_random_uuid() usr,gen_random_uuid() g,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() d,gen_random_uuid() share,gen_random_uuid() high,gen_random_uuid() service,gen_random_uuid() other_subj,gen_random_uuid() other_sess,gen_random_uuid() other_usr;
GRANT SELECT ON m101_fixture TO scc_app_login;
DO $closed$ BEGIN
 IF scc.maintenance_mileage_scan_batch_v1(16)<>0 OR scc.maintenance_mileage_enabled_v1() THEN RAISE EXCEPTION 'migration not closed';END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r WHERE has_function_privilege(r,'scc.maintenance_mileage_scan_batch_v1(integer)','EXECUTE') OR has_table_privilege(r,'scc.maintenance_mileage_notice_v1','SELECT')) THEN RAISE EXCEPTION 'closed ACL leak';END IF;
END $closed$;
DO $seed$
DECLARE i m101_fixture%ROWTYPE;t timestamptz:=statement_timestamp();j jsonb;x jsonb;
BEGIN
 SELECT * INTO i FROM m101_fixture;
 INSERT INTO auth.users(id) VALUES(i.subj),(i.other_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.sess,i.subj),(i.other_sess,i.other_subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.usr,i.subj,t),(i.other_usr,i.other_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'PERSONAL','isolated M101',i.usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),i.g,i.usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(i.v,i.g,'fixture vehicle',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(i.d,i.usr,repeat('a',64),t-interval '1 day',t+interval '1 day');
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','odometer','requestId',i.high,'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','108999'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'anchor %',j;END IF;
 j:=scc.personal_services(i.subj,i.sess,i.v,jsonb_build_object('action','record','requestId',i.service,'performedAt',to_char((t-interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','engine oil','odometerKm','100000','tasks','["ENGINE_OIL"]'::jsonb,'nextIntervalsKm','{"ENGINE_OIL":"10000"}'::jsonb));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'service %',j;END IF;
 j:=scc.personal_maintenance(i.subj,i.sess,i.v,'{"action":"list"}');
 SELECT z INTO x FROM jsonb_array_elements(j->'items') z WHERE z->>'code'='ENGINE_OIL';
 IF x->>'dueKm' IS DISTINCT FROM '110000' THEN RAISE EXCEPTION 'canonical UI target mismatch %',x;END IF;
 IF NOT EXISTS(SELECT FROM scc.maintenance_mileage_due_v1(i.v,i.p) d WHERE d.work_key='ENGINE_OIL' AND d.due_km=110000 AND d.current_km=108999 AND NOT d.approximate) THEN RAISE EXCEPTION 'before threshold / UI parity';END IF;
END $seed$;
UPDATE scc.maintenance_mileage_gate_v1 SET enabled=true WHERE singleton;
GRANT EXECUTE ON FUNCTION scc.maintenance_mileage_scan_batch_v1(integer),scc.maintenance_mileage_push_owner_v1(uuid,uuid,text,text,text,uuid),scc.maintenance_mileage_push_claim_v1(text),scc.maintenance_mileage_push_recheck_v1(uuid,text),scc.maintenance_mileage_push_finish_v1(uuid,text) TO scc_app_login;
SET LOCAL ROLE scc_app_login;
DO $register$
DECLARE i m101_fixture%ROWTYPE;j jsonb;
BEGIN
 SELECT * INTO i FROM m101_fixture;
 j:=scc.maintenance_mileage_push_owner_v1(i.subj,i.sess,'register','https://fcm.googleapis.com/fcm/send/m101-fixture',repeat('A',87),NULL);
 IF j->>'registered'<>'true' THEN RAISE EXCEPTION 'register %',j;END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.other_subj,i.other_sess,'register','https://fcm.googleapis.com/fcm/send/m101-fixture',repeat('A',87),NULL);
 IF j->>'status'<>'conflict' THEN RAISE EXCEPTION 'stolen endpoint %',j;END IF;
 IF scc.maintenance_mileage_scan_batch_v1(16)<>1 THEN RAISE EXCEPTION 'bounded scan';END IF;
END $register$;
RESET ROLE;
DO $before$ BEGIN IF EXISTS(SELECT FROM scc.maintenance_mileage_notice_v1) THEN RAISE EXCEPTION 'false at 1001 km';END IF;END $before$;
DO $gps$
DECLARE i m101_fixture%ROWTYPE;t timestamptz:=statement_timestamp();
BEGIN
 SELECT * INTO i FROM m101_fixture;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(i.share,i.v,i.p,i.g,i.usr,i.d,t-interval '40 minutes',t-interval '30 minutes',t-interval '35 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(i.share,t-interval '40 minutes',1);
 FOR k IN 0..3 LOOP
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(i.share,gen_random_uuid(),t-interval '39 minutes'+k*interval '15 seconds',t-interval '38 minutes',t+interval '6 days',15.0+k*.002,100.0,5);
 END LOOP;
 IF NOT EXISTS(SELECT FROM scc.maintenance_mileage_due_v1(i.v,i.p) d WHERE d.work_key='ENGINE_OIL' AND d.due_km=110000 AND d.current_km=109000 AND d.approximate) THEN RAISE EXCEPTION 'GPS threshold';END IF;
 UPDATE scc.maintenance_mileage_scan_v1 SET checked_at=statement_timestamp()-interval '6 minutes';
END $gps$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
DO $dedupe$ BEGIN
 IF (SELECT count(*) FROM scc.maintenance_mileage_notice_v1)<>1 THEN RAISE EXCEPTION '1000 km should create one';END IF;
 UPDATE scc.maintenance_mileage_scan_v1 SET checked_at=statement_timestamp()-interval '6 minutes';
END $dedupe$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
UPDATE scc.maintenance_mileage_push_sub_v1 SET registered_at=clock_timestamp() WHERE revoked_at IS NULL;
DO $claim$
DECLARE i m101_fixture%ROWTYPE;id uuid;ticket uuid;j jsonb;
BEGIN
 SELECT * INTO i FROM m101_fixture;
 SELECT n.id INTO id FROM scc.maintenance_mileage_notice_v1 n;
 IF (SELECT count(*) FROM scc.maintenance_mileage_notice_v1)<>1 THEN RAISE EXCEPTION 'duplicate same cycle';END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.other_subj,i.other_sess,'inbox',NULL,repeat('A',87),NULL);
 IF jsonb_array_length(j->'events')<>0 THEN RAISE EXCEPTION 'foreign notice visible';END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.other_subj,i.other_sess,'ack',NULL,repeat('A',87),id);
 IF j->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign ack allowed';END IF;
 SELECT c.ticket INTO ticket FROM scc.maintenance_mileage_push_claim_v1(repeat('A',87)) c;
 IF ticket IS NULL OR scc.maintenance_mileage_push_recheck_v1(ticket,repeat('A',87)) IS NULL THEN RAISE EXCEPTION 'no eligible ticket';END IF;
 PERFORM scc.maintenance_mileage_push_finish_v1(ticket,'accepted');
 IF EXISTS(SELECT FROM scc.maintenance_mileage_push_claim_v1(repeat('A',87))) THEN RAISE EXCEPTION 'accepted duplicated';END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.subj,i.sess,'inbox',NULL,repeat('A',87),NULL);
 IF jsonb_array_length(j->'events')<>1 OR j#>>'{events,0,approximate}'<>'true' THEN RAISE EXCEPTION 'owner inbox %',j;END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.subj,i.sess,'ack',NULL,repeat('A',87),id);
 IF j->>'acknowledgedAt' IS NULL THEN RAISE EXCEPTION 'ack %',j;END IF;
END $claim$;
DO $service$
DECLARE i m101_fixture%ROWTYPE;t timestamptz:=statement_timestamp();j jsonb;
BEGIN
 SELECT * INTO i FROM m101_fixture;
 j:=scc.personal_services(i.subj,i.sess,i.v,jsonb_build_object('action','record','requestId',gen_random_uuid(),'performedAt',to_char((t-interval '1 minute') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','engine oil','odometerKm','109100','tasks','["ENGINE_OIL"]'::jsonb,'nextIntervalsKm','{"ENGINE_OIL":"1000"}'::jsonb));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'new cycle %',j;END IF;
 UPDATE scc.maintenance_mileage_scan_v1 SET checked_at=statement_timestamp()-interval '6 minutes';
END $service$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
DO $finish$
DECLARE i m101_fixture%ROWTYPE;ticket uuid;
BEGIN
 SELECT * INTO i FROM m101_fixture;
 IF (SELECT count(*) FROM scc.maintenance_mileage_notice_v1)<>2 OR (SELECT count(*) FROM scc.maintenance_mileage_notice_v1 WHERE resolved_at IS NULL)<>1 THEN RAISE EXCEPTION 'new cycle not independent';END IF;
 SELECT c.ticket INTO ticket FROM scc.maintenance_mileage_push_claim_v1(repeat('A',87)) c;
 IF ticket IS NULL THEN RAISE EXCEPTION 'new cycle no ticket';END IF;
 -- Revocation after claim must block dispatch, neither a driver nor a new owner can inherit old notices.
 PERFORM scc.maintenance_mileage_push_owner_v1(i.subj,i.sess,'revoke','https://fcm.googleapis.com/fcm/send/m101-fixture',repeat('A',87),NULL);
 IF scc.maintenance_mileage_push_recheck_v1(ticket,repeat('A',87)) IS NOT NULL THEN RAISE EXCEPTION 'revoked endpoint used';END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r WHERE has_function_privilege(r,'scc.maintenance_mileage_due_v1(uuid,uuid)','EXECUTE') OR has_table_privilege(r,'scc.maintenance_mileage_notice_v1','SELECT')) THEN RAISE EXCEPTION 'internal ACL leak';END IF;
END $finish$;
ROLLBACK;
SELECT 'M101_MAINTENANCE_MILEAGE_REMINDER_PASS';
