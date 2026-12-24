BEGIN;
REVOKE EXECUTE ON FUNCTION scc.gps_edge_start_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb),
 scc.gps_edge_batch_v1(text,uuid,text,uuid,uuid,uuid,uuid,jsonb),
 scc.gps_edge_owner_history_v1(uuid,uuid,uuid,uuid,uuid,text,boolean,text,timestamptz,timestamptz),
 scc.gps_edge_archive_issue_v1(uuid,uuid,uuid,uuid,uuid,text,uuid),
 scc.gps_edge_archive_claim_v1(uuid,uuid,text) FROM scc_app_login;
COMMIT;
