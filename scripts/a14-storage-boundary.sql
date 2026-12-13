-- A14 provider boundary. Separate exact DEV admin authority required. Never execute as app role.
-- Prerequisite: new empty private bucket, JPEG <= 524288 bytes, versioning NEVER enabled.
-- Cleanup role and technical Auth principal are separate DEV admin effects; no login or worker activation here.
-- This script installs policies and narrow read-only metadata functions, never writes/deletes storage metadata.
BEGIN;
DO $guard$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND (rolsuper OR rolbypassrls))
 OR to_regprocedure('scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)') IS NULL
 OR NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[] AND versioning_status='DISABLED')
 OR EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='scc-temp-evidence')
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_a14_cleanup_login')
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND (rolsuper OR rolcreaterole))
 OR to_regprocedure('storage.allow_any_operation(text[])') IS NULL
 OR EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects')
 OR EXISTS(SELECT 1 FROM pg_namespace WHERE nspname='scc_evidence_access')
 THEN RAISE EXCEPTION 'A14 provider boundary prerequisites or unexpected existing policies'; END IF;
END $guard$;
CREATE SCHEMA scc_evidence_access AUTHORIZATION CURRENT_USER;
REVOKE ALL ON SCHEMA scc_evidence_access FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE ROLE scc_a14_cleanup_login NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS NOREPLICATION;
-- Only the fixed private bucket is eligible. DISABLED means versioning has never been enabled.
CREATE FUNCTION scc_evidence_access.bucket_ok() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
 SELECT EXISTS(SELECT 1 FROM storage.buckets WHERE id='scc-temp-evidence' AND public=false AND file_size_limit=524288 AND allowed_mime_types=ARRAY['image/jpeg']::text[] AND versioning_status='DISABLED')
$fn$;
REVOKE ALL ON FUNCTION scc_evidence_access.bucket_ok() FROM PUBLIC,anon,authenticated,service_role,scc_app_login,scc_a14_cleanup_login;
-- One admin-provisioned, non-product Auth principal. Never trust user_metadata or a JWT flag.
CREATE FUNCTION scc_evidence_access.worker_subject() RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
 SELECT CASE WHEN count(*)=1 THEN min(u.id::text)::uuid ELSE NULL END
 FROM auth.users u WHERE u.raw_app_meta_data->>'scc_a14_cleanup'='true'
 AND u.deleted_at IS NULL AND NOT u.is_anonymous
 AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp())
 AND NOT EXISTS(SELECT 1 FROM scc."AppUser" a WHERE a."authSubject"=u.id)
$fn$;
REVOKE ALL ON FUNCTION scc_evidence_access.worker_subject() FROM PUBLIC,anon,authenticated,service_role,scc_app_login,scc_a14_cleanup_login;
-- Only an operation-specific boolean, bound to the verified Storage request JWT.
CREATE FUNCTION scc_evidence_access.allowed(p_key text,p_op text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE claims jsonb; subject uuid; session_id uuid; u uuid; target uuid; a scc."Attachment"%ROWTYPE; state text; vehicle_status text;
BEGIN
 IF p_op NOT IN ('upload','read','delete') OR p_key IS NULL OR length(p_key)<>81 OR NOT scc_evidence_access.bucket_ok() THEN RETURN false; END IF;
 BEGIN
  claims:=current_setting('request.jwt.claims',true)::jsonb;
  IF claims->>'role' IS DISTINCT FROM 'authenticated' THEN RETURN false; END IF;
  subject:=(claims->>'sub')::uuid;session_id:=(claims->>'session_id')::uuid;
 EXCEPTION WHEN invalid_text_representation THEN RETURN false; END;
 IF NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false; END IF;
 -- Technical identity may only delete exact durable pending objects, even after an owner session ends.
 IF subject=scc_evidence_access.worker_subject() THEN
  RETURN p_op='delete' AND EXISTS(SELECT 1 FROM scc."Attachment" t WHERE t."storageObjectKey"=p_key AND t."retentionClass"='ODOMETER_VERIFICATION_TEMP' AND t.status='ACTIVE' AND t."evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE'));
 END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=subject AND status='ACTIVE';
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT id INTO target FROM scc."Attachment" WHERE "storageObjectKey"=p_key AND "ownerUserId"=u AND "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP');
 IF NOT FOUND THEN RETURN false; END IF;
 -- Storage insert must serialize with reservation/cleanup changes. No update/upsert policy.
 IF p_op='upload' THEN SELECT * INTO a FROM scc."Attachment" WHERE id=target FOR SHARE;
 ELSE SELECT * INTO a FROM scc."Attachment" WHERE id=target; END IF;
 IF a.id IS NULL OR a.status<>'ACTIVE' OR a."storageObjectKey"<>p_key OR a."ownerUserId"<>u THEN RETURN false; END IF;
 SELECT ve.status::text INTO vehicle_status
 FROM scc."Vehicle" ve JOIN scc."Garage" ga ON ga.id=ve."garageId"
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op.id=a."periodId" AND op."endedAt" IS NULL
 WHERE ve.id=a."vehicleId" AND ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 AND (a."retentionClass"='CAPTURE_VERIFICATION_TEMP' OR EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o.id=a."odometerRecordId" AND o."vehicleId"=ve.id AND o."periodId"=op.id AND o."recordedById"=u AND o.source='MANUAL'));
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false; END IF;
 state:=a."evidenceState";
 -- Only abandoned reservations expire. READY evidence remains private until explicit review/removal.
 -- Pending deletions remain durable until verified.
 IF a."retentionClass"='ODOMETER_VERIFICATION_TEMP' AND p_op<>'delete' AND (state='RESERVED' AND a."createdAt"<=statement_timestamp()-interval '24 hours') THEN RETURN false; END IF;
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
 (storage.allow_any_operation(ARRAY['storage.object.get_authenticated','object.get_authenticated','storage.object.get_authenticated_info','object.get_authenticated_info']) AND scc_evidence_access.allowed(name,'read'))
 OR (storage.allow_any_operation(ARRAY['storage.object.delete_many','object.delete_many']) AND scc_evidence_access.allowed(name,'delete'))));
CREATE POLICY scc_a14_delete ON storage.objects FOR DELETE TO authenticated USING (
 bucket_id='scc-temp-evidence' AND storage.allow_any_operation(ARRAY['storage.object.delete_many','object.delete_many']) AND scc_evidence_access.allowed(name,'delete'));
-- The existing restricted function owner may query only a boolean-like result for
-- a fixed bucket/exact key; not available to browser, app login or Data API.
CREATE FUNCTION scc_auth_private.a14_object_state(p_key text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
 SELECT CASE WHEN p_key IS NULL OR NOT scc_evidence_access.bucket_ok() THEN 'UNAVAILABLE'
 WHEN EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='scc-temp-evidence' AND name=p_key) THEN 'PRESENT' ELSE 'ABSENT' END
$fn$;
REVOKE ALL ON FUNCTION scc_auth_private.a14_object_state(text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc_auth_private.a14_object_state(text) TO scc_migration_login;

-- Private worker contract: only a bounded list of exact pending keys and an absence-gated acknowledgement.
-- No access to image bytes, user details, raw table DML, review decisions or other buckets.
CREATE FUNCTION scc_evidence_access.cleanup_batch() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE items jsonb; principal uuid;
BEGIN
 principal:=scc_evidence_access.worker_subject();
 IF principal IS NULL OR NOT scc_evidence_access.bucket_ok() THEN RAISE EXCEPTION 'A14 cleanup boundary unavailable'; END IF;
 WITH selected AS (
  SELECT id FROM scc."Attachment" WHERE "retentionClass"='ODOMETER_VERIFICATION_TEMP' AND status='ACTIVE'
  AND ("evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE')
  OR ("evidenceState"='RESERVED' AND "createdAt"<=statement_timestamp()-interval '24 hours') )
  ORDER BY "updatedAt",id LIMIT 32 FOR UPDATE SKIP LOCKED
 ), claimed AS (
  UPDATE scc."Attachment" a SET "evidenceState"=CASE WHEN a."evidenceState"='RESERVED' THEN 'REMOVAL_PENDING_DELETE' ELSE a."evidenceState" END,
  "updatedAt"=date_trunc('milliseconds',clock_timestamp()) FROM selected s WHERE a.id=s.id
  RETURNING a.id,a."storageObjectKey"
 ) SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'key',"storageObjectKey")),'[]'::jsonb) INTO items FROM claimed;
 RETURN jsonb_build_object('subject',principal,'items',items);
END $fn$;
CREATE FUNCTION scc_evidence_access.cleanup_complete(p_id uuid,p_key text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE a scc."Attachment"%ROWTYPE; cleared_at timestamptz:=date_trunc('milliseconds',clock_timestamp());
BEGIN
 IF scc_evidence_access.worker_subject() IS NULL OR NOT scc_evidence_access.bucket_ok() THEN RETURN false; END IF;
 SELECT * INTO a FROM scc."Attachment" WHERE id=p_id AND "storageObjectKey"=p_key AND "retentionClass"='ODOMETER_VERIFICATION_TEMP' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.a14_object_state(p_key) IS DISTINCT FROM 'ABSENT' THEN RETURN false; END IF;
 IF a."evidenceState" IN ('CONFIRMED_CLEARED','REMOVED') THEN RETURN true; END IF;
 IF a."evidenceState" NOT IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE') THEN RETURN false; END IF;
 UPDATE scc."Attachment" SET "evidenceState"=CASE a."evidenceState" WHEN 'CONFIRMED_PENDING_DELETE' THEN 'CONFIRMED_CLEARED' ELSE 'REMOVED' END,status='ARCHIVED',"evidenceClearedAt"=cleared_at,"updatedAt"=cleared_at WHERE id=p_id;
 RETURN true;
END $fn$;
REVOKE ALL ON FUNCTION scc_evidence_access.cleanup_batch(),scc_evidence_access.cleanup_complete(uuid,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT USAGE ON SCHEMA scc_evidence_access TO scc_a14_cleanup_login;
GRANT EXECUTE ON FUNCTION scc_evidence_access.cleanup_batch(),scc_evidence_access.cleanup_complete(uuid,text) TO scc_a14_cleanup_login;
DO $guard$ BEGIN
 IF has_schema_privilege('scc_a14_cleanup_login','scc','USAGE') OR has_schema_privilege('scc_a14_cleanup_login','scc_auth_private','USAGE')
 OR has_table_privilege('scc_a14_cleanup_login','scc."Attachment"','SELECT,INSERT,UPDATE,DELETE')
 OR pg_has_role('scc_a14_cleanup_login','authenticated','MEMBER') OR pg_has_role('scc_a14_cleanup_login','service_role','MEMBER')
 THEN RAISE EXCEPTION 'A14 cleanup role has unexpected privileges'; END IF;
END $guard$;
COMMIT;
