-- A14 provider boundary. Separate exact DEV admin authority required. Never execute as app role.
-- Prerequisite: private bucket created by Storage API/UI, restricted JPEG <= 524288 bytes.
-- This script installs policies and narrow read-only metadata functions, never writes/deletes storage metadata.
BEGIN;
DO $guard$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND (rolsuper OR rolbypassrls))
 OR to_regprocedure('scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)') IS NULL
 OR NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[])
 OR to_regprocedure('storage.allow_any_operation(text[])') IS NULL
 OR EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects')
 OR EXISTS(SELECT 1 FROM pg_namespace WHERE nspname='scc_evidence_access')
 THEN RAISE EXCEPTION 'A14 provider boundary prerequisites or unexpected existing policies'; END IF;
END $guard$;
CREATE SCHEMA scc_evidence_access AUTHORIZATION CURRENT_USER;
REVOKE ALL ON SCHEMA scc_evidence_access FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Only an operation-specific boolean, bound to the verified Storage request JWT.
CREATE FUNCTION scc_evidence_access.allowed(p_key text,p_op text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE claims jsonb; subject uuid; session_id uuid; u uuid; target uuid; a scc."Attachment"%ROWTYPE; state text; vehicle_status text;
BEGIN
 IF p_op NOT IN ('upload','read','delete') OR p_key IS NULL OR length(p_key)<>81 THEN RETURN false; END IF;
 BEGIN
  claims:=current_setting('request.jwt.claims',true)::jsonb;
  IF claims->>'role' IS DISTINCT FROM 'authenticated' THEN RETURN false; END IF;
  subject:=(claims->>'sub')::uuid;session_id:=(claims->>'session_id')::uuid;
 EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 IF NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT id INTO target FROM scc."Attachment" WHERE "storageObjectKey"=p_key AND "ownerUserId"=u AND "retentionClass"='ODOMETER_VERIFICATION_TEMP';
 IF NOT FOUND THEN RETURN false; END IF;
 -- Storage insert must serialize with reservation/cleanup changes. No update/upsert policy.
 IF p_op='upload' THEN SELECT * INTO a FROM scc."Attachment" WHERE id=target FOR SHARE;
 ELSE SELECT * INTO a FROM scc."Attachment" WHERE id=target; END IF;
 IF a.id IS NULL OR a.status<>'ACTIVE' OR a."storageObjectKey"<>p_key OR a."ownerUserId"<>u THEN RETURN false; END IF;
 SELECT ve.status::text INTO vehicle_status
 FROM scc."Vehicle" ve JOIN scc."Garage" ga ON ga.id=ve."garageId"
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op.id=a."periodId" AND op."endedAt" IS NULL
 JOIN scc."OdometerRecord" o ON o.id=a."odometerRecordId" AND o."vehicleId"=ve.id AND o."periodId"=op.id AND o."recordedById"=u
 WHERE ve.id=a."vehicleId" AND ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND o.source='MANUAL';
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false; END IF;
 state:=a."evidenceState";
 IF p_op='upload' THEN RETURN state='RESERVED' AND vehicle_status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE "correctionOfId"=a."odometerRecordId"); END IF;
 IF p_op='delete' THEN RETURN state IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE') AND vehicle_status IN ('ACTIVE','ARCHIVED'); END IF;
 -- SELECT is needed for actual deletion; block normal reads once pending cleanup.
 RETURN state IN ('RESERVED','READY') AND vehicle_status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE "correctionOfId"=a."odometerRecordId");
END $fn$;
REVOKE ALL ON FUNCTION scc_evidence_access.allowed(text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT USAGE ON SCHEMA scc_evidence_access TO authenticated;
GRANT EXECUTE ON FUNCTION scc_evidence_access.allowed(text,text) TO authenticated;
CREATE POLICY scc_a14_upload ON storage.objects FOR INSERT TO authenticated WITH CHECK (
 bucket_id='scc-temp-evidence' AND storage.allow_any_operation(ARRAY['storage.object.upload','object.upload']) AND scc_evidence_access.allowed(name,'upload'));
CREATE POLICY scc_a14_read ON storage.objects FOR SELECT TO authenticated USING (
 bucket_id='scc-temp-evidence' AND (
 (storage.allow_any_operation(ARRAY['storage.object.get_authenticated','object.get_authenticated']) AND scc_evidence_access.allowed(name,'read'))
 OR (storage.allow_any_operation(ARRAY['storage.object.delete_many','object.delete_many']) AND scc_evidence_access.allowed(name,'delete'))));
CREATE POLICY scc_a14_delete ON storage.objects FOR DELETE TO authenticated USING (
 bucket_id='scc-temp-evidence' AND storage.allow_any_operation(ARRAY['storage.object.delete_many','object.delete_many']) AND scc_evidence_access.allowed(name,'delete'));
-- The existing restricted function owner may query only a boolean-like result for
-- a fixed bucket/exact key; not available to browser, app login or Data API.
CREATE FUNCTION scc_auth_private.a14_object_state(p_key text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
 SELECT CASE WHEN p_key IS NULL OR NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[]) THEN 'UNAVAILABLE'
 WHEN EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='scc-temp-evidence' AND name=p_key) THEN 'PRESENT' ELSE 'ABSENT' END
$fn$;
REVOKE ALL ON FUNCTION scc_auth_private.a14_object_state(text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc_auth_private.a14_object_state(text) TO scc_migration_login;
COMMIT;
