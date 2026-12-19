-- Candidate-only wrappers. Install as the restricted owner of the enrollment tables.
-- The web role receives ONLY these scoped entrypoints at approved DEV qualification.
CREATE FUNCTION scc.b09_durable_android_issue_scope(
 subj uuid,sid uuid,vehicle uuid,p_scope_kind text,scope_ref uuid,period uuid,fleet_use uuid,attempt uuid,proof text
) RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
AS $body$
DECLARE garage uuid;
BEGIN
 IF p_scope_kind='PERSONAL' AND fleet_use IS NULL THEN garage:=scope_ref;
 ELSIF p_scope_kind='COMPANY' THEN
   SELECT o."garageId" INTO garage FROM scc."FleetOrganization" o WHERE o.id=scope_ref AND o.status='ACTIVE';
 ELSE RETURN false; END IF;
 IF garage IS NULL OR NOT EXISTS(
   SELECT 1 FROM scc."AppUser" u
   CROSS JOIN LATERAL scc.b09_vehicle_drive_admission(u.id,vehicle,garage) a
   WHERE u."authSubject"=subj AND u.status='ACTIVE' AND a.scope_kind=p_scope_kind
     AND a.period_id=period AND a.fleet_use_id IS NOT DISTINCT FROM fleet_use
 ) THEN RETURN false; END IF;
 RETURN coalesce(scc.b09_durable_android_issue(subj,sid,vehicle,garage,period,attempt,proof),false);
END $body$;
CREATE FUNCTION scc.b09_durable_android_claim_route(attempt uuid,proof text,device uuid,credential text)
RETURNS uuid LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT scc.b09_durable_android_claim(attempt,proof,device,credential);
$body$;
CREATE FUNCTION scc.b09_durable_android_enrollment_status(subj uuid,sid uuid,attempt uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT CASE
 WHEN c."expiresAt"<=statement_timestamp() THEN 'expired'
 WHEN d.id IS NOT NULL AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp() THEN 'linked'
 WHEN c."consumedAt" IS NULL THEN 'pending' ELSE 'denied' END
 FROM scc."DurableAndroidEnrollmentChallenge" c
 LEFT JOIN scc."DurableAndroidDevice" d ON d.id=c."deviceId"
 WHERE c.id=attempt AND c."authSubject"=subj AND c."browserSession"=sid
   AND scc_auth_private.is_live_session(subj,sid);
$body$;
CREATE FUNCTION scc.b09_durable_android_credential_route(device uuid,current_digest text,action text,next_digest text)
RETURNS timestamptz LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $body$
 SELECT scc.b09_durable_android_credential(device,current_digest,action,next_digest);
$body$;
REVOKE ALL ON FUNCTION scc.b09_durable_android_issue_scope(uuid,uuid,uuid,text,uuid,uuid,uuid,uuid,text),
 scc.b09_durable_android_claim_route(uuid,text,uuid,text),scc.b09_durable_android_enrollment_status(uuid,uuid,uuid),
 scc.b09_durable_android_credential_route(uuid,text,text,text) FROM PUBLIC;
-- No grants to runtime or direct table access in this candidate.
