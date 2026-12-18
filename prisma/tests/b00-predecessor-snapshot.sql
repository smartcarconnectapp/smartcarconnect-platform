-- Snapshot existing scc table contents and security metadata; excludes only the nine newly added B00 tables.
CREATE TEMP TABLE b00_snapshot(name text, rows bigint, digest text, owner_name text, rls boolean, acl text);
DO $$ DECLARE x record; n bigint; h text; BEGIN
 FOR x IN SELECT c.relname, c.relowner::regrole::text AS owner_name,c.relrowsecurity,c.relacl::text AS acl FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace WHERE ns.nspname='scc' AND c.relkind='r' AND c.relname NOT IN ('TelemetryHardwareApproval','TelemetrySource','TelemetryCredential','TelemetryBinding','TrackingPolicyRevision','TrackingWorkWindow','MobileTrackingSession','TelemetryObservation','HardwareTrackingWindow') ORDER BY c.relname LOOP
  EXECUTE format('SELECT count(*),md5(coalesce(string_agg(to_jsonb(t)::text,''|'' ORDER BY to_jsonb(t)::text),'''')) FROM scc.%I t',x.relname) INTO n,h;
  INSERT INTO b00_snapshot VALUES(x.relname,n,h,x.owner_name,x.relrowsecurity,x.acl);
 END LOOP;
 IF (SELECT count(*) FROM b00_snapshot)<>132 THEN RAISE EXCEPTION 'predecessor table inventory mismatch'; END IF;
END $$;
SELECT row_to_json(s)::text FROM b00_snapshot s ORDER BY name;
