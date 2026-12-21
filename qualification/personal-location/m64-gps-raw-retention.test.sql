-- Loopback-only standalone fixture. Never run against a shared database.
BEGIN;
INSERT INTO scc."PersonalLocationPoint" ("shareId","eventId","receivedAt","expiresAt") VALUES
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',now()-interval '31 days',now()-interval '30 days'),
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003',now()-interval '29 days',now()-interval '28 days'),
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000004',now()-interval '2 days',now()-interval '1 day'),
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000005',now()-interval '2 hours',now()+interval '22 hours');
DO $test$
DECLARE removed integer; kept integer;
BEGIN
 SELECT scc.b09_expire_personal_location_points() INTO removed;
 SELECT count(*) INTO kept FROM scc."PersonalLocationPoint";
 IF removed <> 1 OR kept <> 3 THEN
  RAISE EXCEPTION 'Expected only the 31-day point to be removed (removed %, kept %)',removed,kept;
 END IF;
 IF (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "expiresAt">now())<>1 THEN
  RAISE EXCEPTION '24-hour visibility changed';
 END IF;
 IF scc.b09_expire_personal_location_points() <> 0 THEN RAISE EXCEPTION 'Unexpected repeat deletion'; END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) role_name
    WHERE has_function_privilege(role_name,'scc.b09_expire_personal_location_points()','EXECUTE')) THEN
  RAISE EXCEPTION 'The cleanup must remain unavailable through API roles';
 END IF;
END $test$;
ROLLBACK;
