\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $closed$
DECLARE r text; f text; t text; n bigint;
BEGIN
 IF NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid='scc."PersonalLocationPoint"'::regclass
   AND tgname='route_watch_after_accepted_fix' AND tgenabled='D' AND NOT tgisinternal)
 THEN RAISE EXCEPTION 'M57 monitoring trigger is not closed'; END IF;
 FOREACH r IN ARRAY ARRAY['scc_app_login','anon','authenticated','service_role'] LOOP
  FOREACH f IN ARRAY ARRAY[
   'scc.route_watch_start(text,uuid,text,uuid,uuid,uuid,uuid,jsonb)',
   'scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb)',
   'scc.route_watch_on_fix()', 'scc.route_watch_expire()',
   'scc.route_watch_push_owner(uuid,uuid,text,text)', 'scc.route_watch_push_claim()',
   'scc.route_watch_push_recheck(uuid)', 'scc.route_watch_push_finish(uuid,text)'] LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'M57 runtime execute access: %',r; END IF;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['route_watch_profile','route_watch_run','route_watch_incident','route_watch_consent','route_watch_subscription','route_watch_delivery','route_watch_push_context'] LOOP
   IF has_table_privilege(r,'scc.'||t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
   THEN RAISE EXCEPTION 'M57 runtime table access: % %',r,t; END IF;
  END LOOP;
 END LOOP;
 FOREACH t IN ARRAY ARRAY['route_watch_profile','route_watch_run','route_watch_incident','route_watch_consent','route_watch_subscription','route_watch_delivery'] LOOP
  IF NOT EXISTS (SELECT FROM pg_class c JOIN pg_namespace s ON s.oid=c.relnamespace WHERE s.nspname='scc' AND c.relname=t AND c.relrowsecurity)
   THEN RAISE EXCEPTION 'M57 RLS missing: %',t; END IF;
  EXECUTE format('SELECT count(*) FROM scc.%I',t) INTO n;
  IF n<>0 THEN RAISE EXCEPTION 'M57 closed stage contains route-monitoring data: %',t; END IF;
 END LOOP;
END $closed$;
ROLLBACK;
SELECT 'M57_DATABASE_CLOSED_NO_DATA_NO_RUNTIME_GRANTS';
