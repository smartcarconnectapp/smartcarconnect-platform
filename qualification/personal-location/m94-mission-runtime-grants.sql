BEGIN;
GRANT EXECUTE ON FUNCTION scc.gps_mission_owner_v1(uuid,uuid,text,uuid,uuid,uuid,text,jsonb),scc.gps_mission_inbox_v1(uuid,uuid,uuid,text) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.gps_mission_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb,boolean),
 scc.gps_stop_push_owner_v1(uuid,uuid,text,text,text),scc.gps_stop_push_claim_v1(uuid,text),scc.gps_stop_push_recheck_v1(uuid,text),scc.gps_stop_push_finish_v1(uuid,text) TO scc_app_login;
COMMIT;