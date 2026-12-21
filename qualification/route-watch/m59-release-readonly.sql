\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $check$
DECLARE n integer; live integer; phase text; digest text; ledger_hash text; flag "char";
BEGIN
 SELECT count(*) FILTER(WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL),
        count(*) FILTER(WHERE finished_at IS NULL AND rolled_back_at IS NULL)
 INTO n,live FROM scc_migration._prisma_migrations;
 IF live<>0 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE migration_name LIKE '%m45_%' AND rolled_back_at IS NULL) THEN
  RAISE EXCEPTION 'Unexpected migration ledger state'; END IF;
 SELECT encode(sha256(convert_to(string_agg(migration_name||':'||checksum,chr(10)
      ORDER BY migration_name COLLATE "C"),'UTF8')),'hex') INTO ledger_hash
 FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL;
 IF (n=64 AND ledger_hash IS DISTINCT FROM '9cc0739340b16377151256f2b2510d785a6e4cca00c77466c5be120c77e88b36') OR (n=65 AND ledger_hash IS DISTINCT FROM '6d827f747c4df20c214c4ffe0eca1de3579ffd3e3df0e9192b1294e7ab15ca00') THEN
  RAISE EXCEPTION 'Applied migration ledger checksum drift'; END IF;
 SELECT t.tgenabled INTO flag FROM pg_trigger t
 WHERE t.tgrelid='scc."PersonalLocationPoint"'::regclass AND t.tgname='route_watch_after_accepted_fix';
 IF flag IS DISTINCT FROM 'D'
 OR has_function_privilege('scc_app_login','scc.route_watch_start(text,uuid,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.route_watch_push_owner(uuid,uuid,text,text)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.route_watch_push_claim()','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.route_watch_push_recheck(uuid)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.route_watch_push_finish(uuid,text)','EXECUTE')
 OR (SELECT rolcanlogin FROM pg_roles WHERE rolname='scc_migration_login') IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'Route or restricted-login guard not closed'; END IF;
 IF n=64 AND to_regclass('scc.route_watch_pilot_window') IS NULL
 AND EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE migration_name='20261221_m58_owner_route_shape_budget'
  AND checksum='bc9b8dff98f064cfb027c8565900ae9bff9d3d575858744261dc7bf2ae02520b' AND finished_at IS NOT NULL AND rolled_back_at IS NULL)
 THEN phase:='PRE';
 ELSIF n=65 AND to_regclass('scc.route_watch_pilot_window') IS NOT NULL THEN
  SELECT checksum INTO digest FROM scc_migration._prisma_migrations
  WHERE migration_name='20261221_m59_owner_route_pilot_window' AND finished_at IS NOT NULL AND rolled_back_at IS NULL;
  IF digest IS DISTINCT FROM 'def1602f7d9424d70e358672623c13f7fa75916f595702480090a79bec17b1bd'
  OR EXISTS(SELECT 1 FROM scc.route_watch_pilot_window)
  OR EXISTS(SELECT 1 FROM scc.route_watch_pilot_profile)
  OR has_table_privilege('scc_app_login','scc.route_watch_pilot_window','SELECT')
  OR has_table_privilege('authenticated','scc.route_watch_pilot_profile','SELECT')
  THEN RAISE EXCEPTION 'Post-release content or pilot ACL mismatch'; END IF;
  phase:='POST';
 ELSE RAISE EXCEPTION 'Not the approved M58/M59 boundary'; END IF;
 RAISE NOTICE 'SCC_M59_CLOSED_% migrations=% pending=0',phase,n;
END $check$;
ROLLBACK;
