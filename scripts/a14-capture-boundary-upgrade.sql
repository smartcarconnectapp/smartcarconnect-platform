-- Run only after the exact capture-first migration and previously qualified read repair.
BEGIN;
DO $guard$ BEGIN
 IF to_regprocedure('scc.a14_pending_capture(uuid,uuid,uuid,jsonb)') IS NULL OR NOT scc_evidence_access.bucket_ok() OR (SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects')<>3 OR NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_read' AND qual LIKE '%object.get_authenticated_info%') THEN RAISE EXCEPTION 'capture prerequisites'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION scc_evidence_access.allowed(p_key text,p_op text)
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

SET LOCAL ROLE authenticated;
DO $guard$ BEGIN IF scc_evidence_access.allowed('a14/00000000-0000-4000-8000-000000000241/40000000-0000-4000-8000-000000000241.jpg','read') THEN RAISE EXCEPTION 'no-session read'; END IF; END $guard$;
RESET ROLE;
COMMIT;
