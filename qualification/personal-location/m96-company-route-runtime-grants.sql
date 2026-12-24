BEGIN;
GRANT EXECUTE ON FUNCTION scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb) TO scc_app_login;
COMMIT;
