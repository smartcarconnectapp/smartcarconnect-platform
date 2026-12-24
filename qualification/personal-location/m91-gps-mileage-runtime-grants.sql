BEGIN;
DO $g$ BEGIN
 IF current_user<>'scc_migration_login' THEN RAISE EXCEPTION 'restricted migration role required'; END IF;
 IF NOT EXISTS(SELECT FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relname='gps_mileage_round_v1' AND c.relrowsecurity AND c.relforcerowsecurity) THEN RAISE EXCEPTION 'mileage rollup forced RLS missing'; END IF;
END $g$;
GRANT EXECUTE ON FUNCTION scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid) TO scc_app_login;
DO $g$ BEGIN
 IF NOT has_function_privilege('scc_app_login','scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role']) r WHERE has_function_privilege(r,'scc.gps_mileage_estimate_v1(uuid,uuid,uuid,uuid,uuid)','EXECUTE'))
 OR EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r WHERE has_function_privilege(r,'scc.gps_mileage_finalize_v1()','EXECUTE') OR has_function_privilege(r,'scc.gps_mileage_measure_v1(uuid,timestamptz,timestamptz)','EXECUTE') OR has_function_privilege(r,'scc.gps_mileage_actual_v1(uuid,uuid)','EXECUTE') OR has_table_privilege(r,'scc.gps_mileage_round_v1','SELECT,INSERT,UPDATE,DELETE'))
 THEN RAISE EXCEPTION 'unexpected mileage runtime ACL'; END IF;
END $g$;
COMMIT;