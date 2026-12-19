-- Candidate only. Apply after durable Android enrollment + renewal under the existing restricted table owner.
-- No runtime grants here. This revokes an account's own handset, not a vehicle permission or location consent.
CREATE FUNCTION scc.b09_durable_android_revoke(p_subject uuid,p_session uuid,p_device uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
AS $revoke$
DECLARE match_device uuid;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR p_device IS NULL OR
    NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN false; END IF;
 SELECT d.id INTO match_device
 FROM scc."DurableAndroidDevice" d
 JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE d.id=p_device AND u."authSubject"=p_subject AND u.status='ACTIVE'
 FOR UPDATE OF d;
 IF NOT FOUND THEN RETURN false; END IF;
 UPDATE scc."DurableAndroidDevice" d SET "revokedAt"=greatest(clock_timestamp(),d."enrolledAt")
 WHERE d.id=match_device AND d."revokedAt" IS NULL;
 RETURN true;
END;
$revoke$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_revoke(uuid,uuid,uuid) FROM PUBLIC;
