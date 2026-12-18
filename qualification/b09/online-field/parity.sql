ALTER SCHEMA scc OWNER TO scc_migration_login;
DO $parity$ DECLARE q record; BEGIN
 FOR q IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP
  EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',q.relname);
 END LOOP;
 FOR q IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' LOOP
  EXECUTE format('ALTER TYPE scc.%I OWNER TO scc_migration_login',q.typname);
 END LOOP;
 FOR q IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f' LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',q.signature);
 END LOOP;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND NOT rolcanlogin AND NOT rolbypassrls)
 OR NOT has_function_privilege('scc_app_login','scc.b01_android_work(uuid,uuid,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Protected provision failed'; END IF;
END $parity$;
