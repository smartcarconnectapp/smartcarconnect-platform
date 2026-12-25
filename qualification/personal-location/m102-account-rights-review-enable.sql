-- Restricted runtime read-only wrapper; activate only with scoped Owner approval.
BEGIN;
GRANT EXECUTE ON FUNCTION scc.a19_account_rights_prepare_review_v1(uuid,uuid,text,uuid) TO scc_app_login;
COMMIT;