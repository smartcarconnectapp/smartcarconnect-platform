BEGIN;
GRANT EXECUTE ON FUNCTION scc.gps_speed_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean,uuid) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_permit_v1(text,uuid,text,uuid,uuid,uuid,uuid) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_push_owner_v1(uuid,uuid,text,text,text) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_push_claim_v1(uuid,text) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_push_recheck_v1(uuid,text) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_speed_push_finish_v1(uuid,text) TO scc_app_login;
COMMIT;