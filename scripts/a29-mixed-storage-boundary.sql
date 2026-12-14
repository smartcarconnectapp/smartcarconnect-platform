-- M29 mixed-use extension: separate restricted DEV provider-admin authorization and isolated rehearsal required. Preserve the applied M27 script.
-- Extends only the existing operation-specific authenticated predicate. No bucket/policy/role creation, no storage metadata writes or file deletion.
BEGIN;
DO $guard$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND (rolsuper OR rolbypassrls))
 OR NOT scc_evidence_access.bucket_ok()
 OR NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='scc' AND table_name='Attachment' AND column_name='driverAssignmentId')
 OR NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='scc' AND table_name='FleetDriverAssignment' AND column_name='fleetUseId')
 OR pg_get_functiondef('scc_evidence_access.allowed(text,text)'::regprocedure) NOT LIKE '%FleetDriverAssignment%'
 OR (SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects')<>3
 OR NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_read' AND qual LIKE '%object.get_authenticated_info%')
 OR NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_upload' AND with_check LIKE '%scc_evidence_access.allowed%')
 OR NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND policyname='scc_a14_delete' AND qual LIKE '%scc_evidence_access.allowed%')
 OR pg_get_functiondef('scc_evidence_access.allowed(text,text)'::regprocedure) NOT LIKE '%CAPTURE_VERIFICATION_TEMP%'
 THEN RAISE EXCEPTION 'A17 storage prerequisites changed'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION scc_evidence_access.allowed(p_key text,p_op text)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE claims jsonb; subject uuid; session_id uuid; u uuid; target uuid; a scc."Attachment"%ROWTYPE; state text; vehicle_status text; company_role text; company_g uuid; mixed_use uuid; assignment_ref uuid; grant_owner uuid; vehicle_g uuid; owner_direct boolean:=false;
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
 -- Fleet branch uses the existing verified JWT and fixed bucket, not service-role impersonation.
 SELECT * INTO a FROM scc."Attachment" WHERE "storageObjectKey"=p_key AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND "driverAssignmentId" IS NOT NULL;
 IF FOUND THEN
  target:=a.id;assignment_ref:=a."driverAssignmentId";
  SELECT d."fleetUseId",d."garageId" INTO mixed_use,company_g FROM scc."FleetDriverAssignment" d
   WHERE d.id=assignment_ref AND d."vehicleId"=a."vehicleId" AND d."periodId"=a."periodId" AND d."userId"=a."ownerUserId";
  IF NOT FOUND THEN RETURN false;END IF;
  IF mixed_use IS NOT NULL THEN
   -- Lock in the same order as mixed-use admission. Actual owner review is independent of company revocation.
   PERFORM 1 FROM scc."FleetOrganization" f WHERE f."garageId"=company_g FOR SHARE;
   IF NOT FOUND THEN RETURN false;END IF;
   SELECT ve."garageId",fu."ownerUserId" INTO vehicle_g,grant_owner
    FROM scc."Vehicle" ve JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ve."garageId" AND op.id=a."periodId" AND op."endedAt" IS NULL
    JOIN scc."FleetVehicleUse" fu ON fu.id=mixed_use AND fu."garageId"=company_g AND fu."vehicleId"=ve.id AND fu."periodId"=op.id
    WHERE ve.id=a."vehicleId" AND ve.status='ACTIVE' FOR SHARE OF ve,op,fu;
   IF NOT FOUND THEN RETURN false;END IF;
   owner_direct:=grant_owner=u AND scc.a17_vehicle_owner_admission(vehicle_g,u);
   IF owner_direct THEN company_role:='OWNER';
   ELSE
    IF NOT scc.a17_use_current(mixed_use,company_g,a."vehicleId",a."periodId") THEN RETURN false;END IF;
    SELECT m.role::text INTO company_role FROM scc."FleetMembership" m WHERE m."garageId"=company_g AND m."userId"=u AND m.status='ACTIVE' AND m."revokedAt" IS NULL FOR SHARE;
    IF NOT FOUND OR company_role NOT IN ('DRIVER','OWNER','FINANCE') THEN RETURN false;END IF;
   END IF;
   SELECT * INTO a FROM scc."Attachment" WHERE id=target AND "storageObjectKey"=p_key AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND "driverAssignmentId"=assignment_ref AND status='ACTIVE' FOR SHARE;
   IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false;END IF;
   IF company_role='DRIVER' THEN
    IF a."ownerUserId"<>u OR NOT EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" d JOIN scc."FleetMembership" m ON m.id=d."membershipId" AND m."garageId"=d."garageId" AND m."userId"=u AND m.role='DRIVER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL
     WHERE d.id=assignment_ref AND d."fleetUseId"=mixed_use AND d."garageId"=company_g AND d."vehicleId"=a."vehicleId" AND d."periodId"=a."periodId" AND d."userId"=u AND d."revokedAt" IS NULL AND d."startsAt"<=clock_timestamp() AND (d."endsAt" IS NULL OR d."endsAt">clock_timestamp())) THEN RETURN false;END IF;
    RETURN (p_op='upload' AND a."evidenceState"='RESERVED') OR (p_op='read' AND a."evidenceState" IN ('RESERVED','READY'));
   END IF;
   RETURN (p_op='read' AND a."evidenceState" IN ('RESERVED','READY')) OR (p_op='delete' AND a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE'));
  END IF;
  SELECT f."garageId" INTO company_g FROM scc."FleetOrganization" f JOIN scc."Vehicle" ve ON ve."garageId"=f."garageId" WHERE ve.id=a."vehicleId" AND f.status='ACTIVE' FOR SHARE OF f;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT m.role::text,ve.status::text INTO company_role,vehicle_status
  FROM scc."FleetMembership" m JOIN scc."Vehicle" ve ON ve."garageId"=m."garageId"
  JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=m."garageId" AND op.id=a."periodId" AND op."endedAt" IS NULL
  WHERE m."garageId"=company_g AND m."userId"=u AND m.status='ACTIVE' AND m."revokedAt" IS NULL AND ve.id=a."vehicleId" AND ve.status='ACTIVE'
  FOR SHARE OF m,ve,op;
  IF NOT FOUND OR company_role NOT IN ('DRIVER','OWNER','FINANCE') THEN RETURN false; END IF;
  SELECT * INTO a FROM scc."Attachment" WHERE id=target AND "storageObjectKey"=p_key AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND "driverAssignmentId" IS NOT NULL AND status='ACTIVE' FOR SHARE;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(subject,session_id),false) THEN RETURN false; END IF;
  IF company_role='DRIVER' THEN
   IF a."ownerUserId"<>u OR NOT EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" d JOIN scc."FleetMembership" fm ON fm.id=d."membershipId" AND fm."garageId"=d."garageId" AND fm."userId"=u AND fm.role='DRIVER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL WHERE d.id=a."driverAssignmentId" AND d."garageId"=company_g AND d."vehicleId"=a."vehicleId" AND d."periodId"=a."periodId" AND d."userId"=u AND d."revokedAt" IS NULL AND d."startsAt"<=clock_timestamp() AND (d."endsAt" IS NULL OR d."endsAt">clock_timestamp())) THEN RETURN false; END IF;
   RETURN (p_op='upload' AND a."evidenceState"='RESERVED') OR (p_op='read' AND a."evidenceState" IN ('RESERVED','READY'));
  END IF;
  RETURN (p_op='read' AND a."evidenceState" IN ('RESERVED','READY')) OR (p_op='delete' AND a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE'));
 END IF;
 SELECT id INTO target FROM scc."Attachment" WHERE "storageObjectKey"=p_key AND "ownerUserId"=u AND "driverAssignmentId" IS NULL AND "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP');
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
DO $check$ BEGIN
 IF scc_evidence_access.allowed('a14/00000000-0000-4000-8000-000000000241/40000000-0000-4000-8000-000000000241.jpg','read') THEN RAISE EXCEPTION 'no-session access'; END IF;
END $check$;
RESET ROLE;
COMMIT;
