-- Candidate only. Do not grant runtime access until staged qualification and an exact scoped deployment.
-- Keep the enrolled handset identity separate from its short-lived transport credential.
CREATE FUNCTION scc.b09_durable_android_recover_route(
 attempt uuid, proof text, device uuid, current_digest text, replacement_digest text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $body$
DECLARE c scc."DurableAndroidEnrollmentChallenge"%ROWTYPE;
        owner_id uuid;
        changed_id uuid;
        n timestamptz;
BEGIN
 IF attempt IS NULL OR device IS NULL OR proof IS NULL OR current_digest IS NULL OR replacement_digest IS NULL OR
    proof !~ '^[0-9a-f]{64}$' OR current_digest !~ '^[0-9a-f]{64}$' OR replacement_digest !~ '^[0-9a-f]{64}$'
    OR current_digest=replacement_digest OR proof IN (current_digest,replacement_digest) THEN RETURN NULL; END IF;
 SELECT * INTO c FROM scc."DurableAndroidEnrollmentChallenge" q WHERE q.id=attempt FOR UPDATE;
 IF NOT FOUND OR c."proofDigest" IS DISTINCT FROM proof OR c."consumedAt" IS NOT NULL THEN RETURN NULL; END IF;
 n:=clock_timestamp();
 IF n>=c."expiresAt" OR NOT EXISTS(SELECT 1 FROM scc.b09_durable_gps_admission(c."authSubject",c."browserSession",c."vehicleId",c."scopeId",c."periodId") a WHERE a.may_enroll)
 THEN RETURN NULL; END IF;
 SELECT u.id INTO owner_id FROM scc."AppUser" u WHERE u."authSubject"=c."authSubject" AND u.status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 UPDATE scc."DurableAndroidDevice" d
 SET "credentialDigest"=replacement_digest,"renewedAt"=n,"expiresAt"=n+interval '30 days'
 WHERE d.id=device AND d."userId"=owner_id AND d."credentialDigest"=current_digest
 AND d."revokedAt" IS NULL AND d."expiresAt"<=n AND d."enrolledAt"<=n
 RETURNING d.id INTO changed_id;
 IF changed_id IS NULL THEN RETURN NULL; END IF;
 UPDATE scc."DurableAndroidEnrollmentChallenge" q SET "consumedAt"=n,"deviceId"=changed_id WHERE q.id=attempt;
 RETURN changed_id;
EXCEPTION WHEN unique_violation THEN RETURN NULL;
END
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_recover_route(uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Staging candidate: account-only device overview. No direct access or runtime EXECUTE grant.
CREATE OR REPLACE FUNCTION scc.b09_durable_android_list(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog
AS $body$
 SELECT CASE WHEN p_subject IS NOT NULL AND p_session IS NOT NULL AND scc_auth_private.is_live_session(p_subject,p_session)
 AND EXISTS(SELECT FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE') THEN coalesce((
 SELECT jsonb_agg(jsonb_build_object('id',x.id,'enrolledAt',x."enrolledAt",'expiresAt',x."expiresAt") ORDER BY x."enrolledAt" DESC,x.id)
 FROM (SELECT d.id,d."enrolledAt",d."expiresAt" FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND d."revokedAt" IS NULL
 ORDER BY d."enrolledAt" DESC,d.id LIMIT 20) x
 ),'[]'::jsonb) ELSE NULL END;
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_list(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

