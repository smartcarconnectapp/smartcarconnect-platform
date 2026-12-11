-- Actual isolated post-driver persistence, permission and dedupe verification.
DO $t$
BEGIN
 IF (SELECT count(*) FROM scc."NotificationDelivery" WHERE channel='IN_APP' AND status='SENT' AND attempt=1)<>1 THEN RAISE EXCEPTION 'expected exactly one acknowledged delivery';END IF;
 IF (SELECT count(*) FROM scc."Reminder" WHERE "dedupeKey" LIKE 'a07:IN_APP:INSPECTION:%' AND state='CANCELLED')<>1 THEN RAISE EXCEPTION 'expected exactly one cancelled superseded inspection reminder';END IF;
 IF EXISTS(SELECT 1 FROM scc."Reminder" WHERE "dedupeKey" LIKE 'a07:IN_APP:%' AND ("vehicleId" IS NULL OR "periodId" IS NULL OR num_nonnulls("scheduleId","expiryId")<>1)) THEN RAISE EXCEPTION 'invalid reminder scope';END IF;
 IF has_table_privilege('scc_app_login','scc."Reminder"','SELECT') OR has_table_privilege('scc_app_login','scc."Reminder"','INSERT') OR has_table_privilege('scc_app_login','scc."NotificationPreference"','UPDATE') OR has_table_privilege('scc_app_login','scc."NotificationDelivery"','INSERT') THEN RAISE EXCEPTION 'direct app grant';END IF;
 IF NOT has_function_privilege('scc_app_login','scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'native writer unavailable';END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(rolname,'scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE')) THEN RAISE EXCEPTION 'unwanted execution grant';END IF;
END $t$;
SELECT 'PASS A07 notification persistence: unique acknowledged delivery, renewal cancellation, scoped target and narrow grants' AS result;
