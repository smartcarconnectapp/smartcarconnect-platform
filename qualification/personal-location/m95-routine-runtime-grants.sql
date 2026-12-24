BEGIN;
GRANT EXECUTE ON FUNCTION scc.gps_routine_route_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_routine_policy_owner_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,jsonb) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_routine_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
