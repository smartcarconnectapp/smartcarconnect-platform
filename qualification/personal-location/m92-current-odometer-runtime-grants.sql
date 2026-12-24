BEGIN;
DO $g$ BEGIN
 IF current_user<>'scc_migration_login' THEN RAISE EXCEPTION 'restricted migration role required'; END IF;
 IF NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relname='gps_current_odometer_v2' AND c.relrowsecurity AND c.relforcerowsecurity) THEN RAISE EXCEPTION 'm92 forced RLS missing'; END IF;
END $g$;
GRANT EXECUTE ON FUNCTION scc.gps_current_mileage_v2(uuid,uuid,uuid,uuid,uuid) TO scc_app_login;
COMMIT;
