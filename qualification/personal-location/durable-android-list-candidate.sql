-- Staging candidate: account-only device overview. No direct access or runtime EXECUTE grant.
CREATE FUNCTION scc.b09_durable_android_list(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog
AS $body$
 SELECT CASE WHEN p_subject IS NOT NULL AND p_session IS NOT NULL AND scc_auth_private.is_live_session(p_subject,p_session)
 AND EXISTS(SELECT FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE') THEN coalesce((
 SELECT jsonb_agg(jsonb_build_object('id',x.id,'enrolledAt',x."enrolledAt",'expiresAt',x."expiresAt") ORDER BY x."enrolledAt" DESC,x.id)
 FROM (SELECT d.id,d."enrolledAt",d."expiresAt" FROM scc."DurableAndroidDevice" d JOIN scc."AppUser" u ON u.id=d."userId"
 WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp()
 ORDER BY d."enrolledAt" DESC,d.id LIMIT 20) x
 ),'[]'::jsonb) ELSE NULL END;
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_list(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
