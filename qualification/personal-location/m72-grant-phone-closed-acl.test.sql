DO $m72_closed$
DECLARE found_count integer;
BEGIN
 SELECT count(*) INTO found_count FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='scc' AND p.proname=ANY(ARRAY['b09_m72_company_grant_android_download',
  'b09_m72_company_driver_issue_scope','b09_m72_android_claim','b09_m72_android_enrollment_status',
  'home_share_company_grant_context','home_share_company_grant_issue','home_share_company_grant_claim'])
 AND p.prosecdef AND NOT has_function_privilege('scc_app_login',p.oid,'EXECUTE')
 AND NOT has_function_privilege('anon',p.oid,'EXECUTE') AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
 AND NOT has_function_privilege('service_role',p.oid,'EXECUTE');
 IF found_count<>7 THEN RAISE EXCEPTION 'M72 new runtime functions were not all closed'; END IF;
END $m72_closed$;
SELECT 'SCC_M72_CLOSED_ACL_PASS';
