-- B00 native closed-baseline assertions; execute on disposable exact-main+candidate PG only.
BEGIN;
DO $$
DECLARE t text; r text; oid_t oid; roles text[]:=ARRAY['anon','authenticated','service_role','scc_app_login','scc_runtime'];
BEGIN
 FOREACH t IN ARRAY ARRAY['TelemetryHardwareApproval','TelemetrySource','TelemetryCredential','TelemetryBinding','TrackingPolicyRevision','TrackingWorkWindow','MobileTrackingSession','TelemetryObservation','HardwareTrackingWindow'] LOOP
  SELECT c.oid INTO STRICT oid_t FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relname=t AND c.relrowsecurity;
  IF EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=oid_t) THEN RAISE EXCEPTION 'unexpected active B00 policy: %',t; END IF;
  IF EXISTS(SELECT 1 FROM aclexplode(COALESCE((SELECT relacl FROM pg_class WHERE oid=oid_t),acldefault('r',(SELECT relowner FROM pg_class WHERE oid=oid_t)))) a WHERE a.grantee=0) THEN RAISE EXCEPTION 'unexpected public table grant: %',t; END IF;
  FOREACH r IN ARRAY roles LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
    IF has_table_privilege(r,oid_t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'unexpected B00 table grant: % %',r,t; END IF;
   END IF;
  END LOOP;
 END LOOP;
 IF (SELECT count(*) FROM pg_tables WHERE schemaname='scc')<>141 THEN RAISE EXCEPTION 'unexpected schema inventory'; END IF;
 IF EXISTS(SELECT 1 FROM scc."TelemetryObservation") THEN RAISE EXCEPTION 'baseline must not seed telemetry'; END IF;
 FOREACH r IN ARRAY roles LOOP
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
   IF has_function_privilege(r,'scc.b00_check_observation_scope()','EXECUTE') THEN RAISE EXCEPTION 'unexpected B00 function grant'; END IF;
  END IF;
 END LOOP;
END $$;
ROLLBACK;
