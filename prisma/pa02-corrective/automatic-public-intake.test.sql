-- Actual restricted-owner native ACL and consent lifecycle on disposable CI, rollback only.
BEGIN;
DO $t$ BEGIN
 IF has_function_privilege('scc_app_login','scc.pa02_auto_capture(uuid,text,timestamptz,boolean)','EXECUTE') OR has_function_privilege('anon','scc.pa02_listing_permission(uuid,text,timestamptz,timestamptz)','EXECUTE') OR has_table_privilege('scc_app_login','scc."Consent"','SELECT') THEN RAISE EXCEPTION 'PA02 private helper ACL';END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND (p.proname LIKE 'pa02_auto_%' OR p.proname='pa02_listing_permission') AND p.proowner<>'scc_migration_login'::regrole) THEN RAISE EXCEPTION 'PA02 owner parity';END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity)<>131 THEN RAISE EXCEPTION 'PA02 RLS inventory';END IF;
END $t$;
ROLLBACK;
