BEGIN;
DO $g$
BEGIN
 IF current_user<>'scc_migration_login' THEN RAISE EXCEPTION 'restricted migration role required'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['gps_edge_share_consent','gps_edge_archive_request']) n
 WHERE NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace
 WHERE s.nspname='scc' AND c.relname=n AND c.relrowsecurity AND c.relforcerowsecurity))
 THEN RAISE EXCEPTION 'edge archive schema/forced RLS missing'; END IF;
END $g$;
GRANT EXECUTE ON FUNCTION scc.gps_edge_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb),
 scc.gps_edge_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb),
 scc.gps_edge_owner_history_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,text,timestamptz,timestamptz),
 scc.gps_edge_archive_issue_v1(uuid,uuid,uuid,uuid,uuid,text,uuid),
 scc.gps_edge_archive_claim_v1(uuid,uuid,text) TO scc_app_login;
DO $g$
BEGIN
 IF EXISTS(SELECT FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='scc' AND p.proname IN ('gps_edge_start_v1','gps_edge_batch_v1','gps_edge_owner_history_v1','gps_edge_archive_issue_v1','gps_edge_archive_claim_v1')
 AND (NOT has_function_privilege('scc_app_login',p.oid,'EXECUTE') OR has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE')))
 OR EXISTS(SELECT FROM unnest(ARRAY['scc.gps_edge_share_consent','scc.gps_edge_archive_request']) n
 WHERE has_table_privilege('scc_app_login',n,'SELECT,INSERT,UPDATE,DELETE'))
 THEN RAISE EXCEPTION 'unexpected edge runtime ACL'; END IF;
END $g$;
COMMIT;
