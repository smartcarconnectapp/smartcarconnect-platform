-- Separate activation; NOT a migration. Apply only when explicitly authorized for the relevant hosted target.
BEGIN;
GRANT EXECUTE ON FUNCTION
 scc.b09_m72_company_grant_android_download(uuid,uuid,uuid,uuid,uuid),
 scc.b09_m72_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text),
 scc.b09_m72_android_claim(uuid,text,uuid,text,boolean),
 scc.b09_m72_android_enrollment_status(uuid,uuid,uuid,boolean),
 scc.home_share_company_grant_context(uuid,uuid,uuid,uuid,uuid),
 scc.home_share_company_grant_issue(uuid,uuid,uuid,uuid,uuid,uuid,text,boolean),
 scc.home_share_company_grant_claim(uuid,uuid,text)
 TO scc_app_login;
COMMIT;
