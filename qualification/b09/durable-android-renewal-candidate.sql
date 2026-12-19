-- Candidate only. Append after durable-android-enrollment-candidate.sql.
-- Enrollment timestamp must remain stable across successful renewal.
ALTER TABLE scc."DurableAndroidDevice" DROP CONSTRAINT durable_android_device_initial_expiry,
 ADD COLUMN "renewedAt" timestamptz,
 ADD CHECK ("renewedAt" IS NULL OR "renewedAt">="enrolledAt"),
 ADD CHECK ("expiresAt">coalesce("renewedAt","enrolledAt") AND
            "expiresAt"<=coalesce("renewedAt","enrolledAt")+interval '30 days');

CREATE FUNCTION scc.b09_durable_android_credential(
  p_device uuid,p_current_digest text,p_action text,p_next_digest text
) RETURNS timestamptz LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog
AS $credential$
DECLARE row_device scc."DurableAndroidDevice"%ROWTYPE;
        n timestamptz;
BEGIN
 IF p_device IS NULL OR p_current_digest IS NULL OR p_current_digest !~ '^[0-9a-f]{64}$'
   OR p_action IS NULL OR p_action NOT IN ('verify','rotate')
   OR (p_action='verify' AND p_next_digest IS NOT NULL)
   OR (p_action='rotate' AND (p_next_digest IS NULL OR p_next_digest !~ '^[0-9a-f]{64}$'
                                 OR p_next_digest=p_current_digest)) THEN RETURN NULL; END IF;
 SELECT d.* INTO row_device FROM scc."DurableAndroidDevice" d
 JOIN scc."AppUser" u ON u.id=d."userId" AND u.status='ACTIVE'
 WHERE d.id=p_device AND d."credentialDigest"=p_current_digest AND d."revokedAt" IS NULL
 FOR UPDATE OF d FOR SHARE OF u;
 IF NOT FOUND THEN RETURN NULL; END IF;
 n:=clock_timestamp();
 IF n<row_device."enrolledAt" OR n>=row_device."expiresAt" THEN RETURN NULL; END IF;
 IF p_action='verify' THEN RETURN row_device."expiresAt"; END IF;
 -- A stale handset credential cannot be extended by replay.
 IF row_device."expiresAt">n+interval '7 days' THEN RETURN NULL; END IF;
 UPDATE scc."DurableAndroidDevice" d SET "credentialDigest"=p_next_digest,
   "renewedAt"=n,"expiresAt"=n+interval '30 days' WHERE d.id=p_device;
 RETURN n+interval '30 days';
EXCEPTION WHEN unique_violation THEN RETURN NULL;
END $credential$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_credential(uuid,text,text,text) FROM PUBLIC;
