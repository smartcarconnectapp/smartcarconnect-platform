BEGIN;
DO $g$ BEGIN IF current_user<>'scc_migration_login' THEN RAISE EXCEPTION 'restricted migration role required'; END IF; END $g$;
REVOKE EXECUTE ON FUNCTION scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid) FROM scc_app_login;
COMMIT;