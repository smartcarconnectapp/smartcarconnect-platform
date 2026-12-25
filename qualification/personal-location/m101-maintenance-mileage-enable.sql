-- Apply only after Owner's explicit M101 publication approval.
BEGIN;
GRANT EXECUTE ON FUNCTION scc.maintenance_mileage_scan_batch_v1(integer),
 scc.maintenance_mileage_push_owner_v1(uuid,uuid,text,text,text,uuid),
 scc.maintenance_mileage_push_claim_v1(text),scc.maintenance_mileage_push_recheck_v1(uuid,text),
 scc.maintenance_mileage_push_finish_v1(uuid,text) TO scc_app_login;
UPDATE scc.maintenance_mileage_gate_v1 SET enabled=true WHERE singleton;
COMMIT;
