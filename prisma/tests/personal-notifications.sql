-- Actual isolated post-driver persistence, permission and dedupe verification.
DO $t$
BEGIN
 IF (SELECT count(*) FROM scc."NotificationDelivery" WHERE channel='IN_APP' AND status='SENT' AND attempt=1)<>1 THEN RAISE EXCEPTION 'expected exactly one acknowledged delivery';END IF;
 IF (SELECT count(*) FROM scc."Reminder" WHERE "dedupeKey" LIKE 'a07:IN_APP:INSPECTION:%' AND state='CANCELLED')<>1 THEN RAISE EXCEPTION 'expected exactly one cancelled superseded inspection reminder';END IF;
 IF EXISTS(SELECT 1 FROM scc."Reminder" WHERE "dedupeKey" LIKE 'a07:IN_APP:%' AND ("vehicleId" IS NULL OR "periodId" IS NULL OR num_nonnulls("scheduleId","expiryId","warrantyId")<>1)) THEN RAISE EXCEPTION 'invalid reminder scope';END IF;
 IF has_table_privilege('scc_app_login','scc."Reminder"','SELECT') OR has_table_privilege('scc_app_login','scc."Reminder"','INSERT') OR has_table_privilege('scc_app_login','scc."NotificationPreference"','UPDATE') OR has_table_privilege('scc_app_login','scc."NotificationDelivery"','INSERT') THEN RAISE EXCEPTION 'direct app grant';END IF;
 IF NOT has_function_privilege('scc_app_login','scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'native writer unavailable';END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(rolname,'scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE')) THEN RAISE EXCEPTION 'unwanted execution grant';END IF;
END $t$;
SELECT 'PASS A07 notification persistence: unique acknowledged delivery, renewal cancellation, scoped target and narrow grants' AS result;

-- Verify canonical read parity and private sender grant boundary on the actual isolated database.
BEGIN;
DO $t$
DECLARE source jsonb; fresh jsonb; v uuid:='20000000-0000-4000-8000-000000000004'; pid uuid;
BEGIN
 source:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',v,'{"action":"list"}');
 IF source->>'status'<>'ready' THEN RAISE EXCEPTION 'canonical fixture not ready';END IF;
 pid:=(source->>'periodId')::uuid;
 SELECT jsonb_agg(j-'ruleId'-'lastServiceId' ORDER BY ord) INTO fresh FROM jsonb_array_elements(scc.a07_read_maintenance(v,pid)->'items') WITH ORDINALITY a(j,ord);
 IF fresh IS DISTINCT FROM source->'items' THEN RAISE EXCEPTION 'read-only calculation parity failure';END IF;
 IF has_function_privilege('scc_app_login','scc.a07_push_next()','EXECUTE') OR has_function_privilege('scc_notification_worker','scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_notification_worker','scc.a07_read_maintenance(uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'worker scope crossed';END IF;
 IF EXISTS(SELECT 1 FROM pg_tables WHERE schemaname='scc' AND (has_table_privilege('scc_notification_worker',format('%I.%I',schemaname,tablename),'SELECT') OR has_table_privilege('scc_notification_worker',format('%I.%I',schemaname,tablename),'INSERT') OR has_table_privilege('scc_notification_worker',format('%I.%I',schemaname,tablename),'UPDATE'))) THEN RAISE EXCEPTION 'worker has direct table grant';END IF;
END $t$;
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE a jsonb; v uuid:='20000000-0000-4000-8000-000000000004'; s uuid:='00000000-0000-4000-8000-000000000004'; sess uuid:='10000000-0000-4000-8000-000000000004';
BEGIN
 a:=scc.personal_notifications(s,sess,v,'{"action":"setPush","endpoint":"https://127.0.0.1/private","expectedRevision":0}');
 IF a->>'status'<>'invalid' THEN RAISE EXCEPTION 'endpoint validation failed';END IF;
 a:=scc.personal_notifications(s,sess,v,'{"action":"setPush","endpoint":"https://fcm.googleapis.com/fcm/send/fixture","expectedRevision":0}');
 IF a->>'status'<>'ready' OR NOT (a->'pushDevice'->>'enabled')::boolean OR a::text LIKE '%fcm.googleapis.com%' THEN RAISE EXCEPTION 'device registration or private endpoint boundary failed';END IF;
END $t$;
SET LOCAL ROLE scc_notification_worker;
DO $t$
DECLARE a jsonb; b jsonb; id uuid;
BEGIN
 a:=scc.a07_push_next();IF a->>'status'<>'claimed' THEN RAISE EXCEPTION 'expected fresh due push claim %',a->>'status';END IF;
 id:=(a->>'deliveryId')::uuid;
 IF a?'endpoint' THEN RAISE EXCEPTION 'claim exposed endpoint';END IF;
 b:=scc.a07_push_authorize(id);IF b->>'status'<>'ready' OR b->>'endpoint'<>'https://fcm.googleapis.com/fcm/send/fixture' THEN RAISE EXCEPTION 'worker authorization failed';END IF;
 b:=scc.a07_push_finish(id,201);IF b->>'outcome'<>'PROVIDER_ACCEPTED' THEN RAISE EXCEPTION 'provider receipt failed';END IF;
 IF scc.a07_push_finish(id,201)->>'status'<>'denied' OR scc.a07_push_next()->>'status'<>'empty' THEN RAISE EXCEPTION 'duplicate worker effect';END IF;
END $t$;
RESET ROLE;
DO $t$
BEGIN
 IF (SELECT count(*) FROM scc."NotificationDelivery" WHERE channel='WEB_PUSH' AND status='SENT' AND outcome='PROVIDER_ACCEPTED' AND "providerStatus"=201)<>1 THEN RAISE EXCEPTION 'expected one provider receipt';END IF;
 UPDATE scc."NotificationPreference" SET "pushLastScanAt"=NULL WHERE category='DEVICE';
END $t$;
-- A changed lead-time milestone must not resend the same due occurrence.
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE a jsonb;
BEGIN
 a:=scc.personal_notifications('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"setPreference","category":"MAINTENANCE","channel":"WEB_PUSH","enabled":true,"daysBefore":[30],"quietStart":null,"quietEnd":null,"expectedRevision":1}');
 IF a->>'status'<>'ready' THEN RAISE EXCEPTION 'lead-time change failed';END IF;
END $t$;
SET LOCAL ROLE scc_notification_worker;
DO $t$
BEGIN
 IF scc.a07_push_next()->>'status'<>'idle' THEN RAISE EXCEPTION 'replayed accepted milestone';END IF;
END $t$;
RESET ROLE;
-- Make a new due target, claim it, then revoke consent before authorization.
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE a jsonb; v uuid:='20000000-0000-4000-8000-000000000004'; s uuid:='00000000-0000-4000-8000-000000000004'; sess uuid:='10000000-0000-4000-8000-000000000004';
BEGIN
 a:=scc.personal_maintenance(s,sess,v,jsonb_build_object('action','setPlan','requestId','30000000-0000-4000-8000-000000000114','taskCode','AIR_FILTER','expectedRevision','1','nextDate',((statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date+2)::text));
 IF a->>'status'<>'ready' THEN RAISE EXCEPTION 'target update failed';END IF;
END $t$;
RESET ROLE;
UPDATE scc."NotificationPreference" SET "pushLastScanAt"=NULL WHERE category='DEVICE';
SET LOCAL ROLE scc_notification_worker;
SELECT scc.a07_push_next()->>'deliveryId' AS claimed_id \gset
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE a jsonb;
BEGIN
 a:=scc.personal_notifications('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"disablePush","expectedRevision":1}');
 IF a->>'status'<>'ready' OR (a->'pushDevice'->>'enabled')::boolean THEN RAISE EXCEPTION 'disable failed';END IF;
END $t$;
SET LOCAL ROLE scc_notification_worker;
SELECT scc.a07_push_authorize(:'claimed_id'::uuid)->>'status'='denied' AS revoked \gset
\if :revoked
\else
 \echo revoked consent was not denied
 \quit 1
\endif
RESET ROLE;
DO $t$
BEGIN
 IF (SELECT count(*) FROM scc."NotificationDelivery" WHERE channel='WEB_PUSH' AND outcome='CANCELLED')<>1 THEN RAISE EXCEPTION 'missing cancelled receipt';END IF;
END $t$;
ROLLBACK;
SELECT 'PASS A07 worker: canonical calculation parity, opt-in, no direct grants, endpoint validation, dedupe, provider receipt and consent revocation (isolated, no provider call)' AS result;
