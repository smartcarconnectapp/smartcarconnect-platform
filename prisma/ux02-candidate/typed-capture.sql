-- UX02 #70: candidate SQL, not a registered migration or permission to apply.
-- Derived from published M29 exact source. Integrate only after schema/migration ownership,
-- predecessor ordering, restricted-owner rehearsal, and applicable pre-effect approval.
ALTER TABLE scc."Attachment" ADD COLUMN "captureActivity" text;
ALTER TABLE scc."Attachment" ADD CONSTRAINT attachment_capture_activity_check
 CHECK ("captureActivity" IS NULL OR ("retentionClass"='CAPTURE_VERIFICATION_TEMP'
 AND "captureActivity" IN ('odometer','energy','expense','service','tax','insurance')));

CREATE OR REPLACE FUNCTION scc.a14_pending_capture(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pid uuid; fleet_use uuid; owner_review boolean:=false; act text; scope_role text:='PERSONAL'; driver_assignment uuid; aid uuid; a scc."Attachment"%ROWTYPE; fact jsonb; expected jsonb; tid uuid; k text; sz bigint; digest text; activity text;
 now_at timestamptz:=date_trunc('milliseconds',clock_timestamp());
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF p_payload?'fleetUseId' OR p_payload?'ownerReviewUseId' THEN
  IF (p_payload?'fleetUseId' AND p_payload?'ownerReviewUseId') OR coalesce(p_payload->>'fleetUseId',p_payload->>'ownerReviewUseId','')!~*uuid_pattern OR jsonb_typeof(coalesce(p_payload->'fleetUseId',p_payload->'ownerReviewUseId')) IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
  owner_review:=p_payload?'ownerReviewUseId';fleet_use:=coalesce(p_payload->>'fleetUseId',p_payload->>'ownerReviewUseId')::uuid;
  p_payload:=p_payload-'fleetUseId'-'ownerReviewUseId';
 END IF;
 act:=p_payload->>'action';
 IF act IS NULL OR act NOT IN ('list','targets','get','reserve','markReady','confirm','remove','markCleared') OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>ALL(CASE act WHEN 'list' THEN ARRAY['action'] WHEN 'targets' THEN ARRAY['action','attachmentId'] WHEN 'reserve' THEN ARRAY['action','attachmentId','sizeBytes','checksum','captureActivity'] WHEN 'confirm' THEN ARRAY['action','attachmentId','fact'] ELSE ARRAY['action','attachmentId'] END) OR jsonb_typeof(j.value)<>'string') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF fleet_use IS NOT NULL THEN
  IF owner_review THEN
   SELECT op.id INTO pid FROM scc."Vehicle" ve JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ve."garageId" AND op."endedAt" IS NULL
    JOIN scc."FleetVehicleUse" fu ON fu.id=fleet_use AND fu."vehicleId"=ve.id AND fu."periodId"=op.id AND fu."ownerUserId"=u
    WHERE ve.id=p_vehicle AND ve.status='ACTIVE' AND scc.a17_vehicle_owner_admission(ve."garageId",u) FOR UPDATE OF ve FOR SHARE OF op,fu;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   scope_role:='FLEET_OWNER';
  ELSE
   SELECT s.period_id,s.fleet_role,s.assignment_id INTO pid,scope_role,driver_assignment FROM scc.a17_mixed_record_scope(u,p_vehicle,fleet_use) s;
   IF NOT FOUND OR scope_role NOT IN ('DRIVER','FLEET_OWNER','FLEET_FINANCE') THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
 ELSE
 SELECT op.id INTO pid FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 JOIN scc."Vehicle" ve ON ve."garageId"=ga.id JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle
 AND (ve.status='ACTIVE' OR (act IN ('list','get','remove','markCleared') AND ve.status='ARCHIVED'))
 FOR SHARE OF gm,op FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.period_id,s.fleet_role,s.assignment_id INTO pid,scope_role,driver_assignment FROM scc.a17_record_scope(u,p_vehicle) s;
  IF NOT FOUND OR scope_role NOT IN ('DRIVER','FLEET_OWNER','FLEET_FINANCE') THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role='DRIVER' AND act NOT IN ('list','get','reserve','markReady') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND act='reserve' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='list' THEN
  RETURN jsonb_build_object('status','ready','items',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'state',"evidenceState",'capturedAt',"createdAt",'captureActivity',"captureActivity",'verifiedFact',"captureVerifiedFact",'reviewedAt',"evidenceReviewedAt",'clearedAt',"evidenceClearedAt") ORDER BY "createdAt" DESC,id) FROM (SELECT * FROM scc."Attachment" WHERE ((scope_role='PERSONAL' AND "ownerUserId"=u AND "driverAssignmentId" IS NULL) OR (scope_role='DRIVER' AND "ownerUserId"=u AND "driverAssignmentId"=driver_assignment) OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" d WHERE d.id="Attachment"."driverAssignmentId" AND d."vehicleId"=p_vehicle AND d."periodId"=pid AND d."fleetUseId" IS NOT DISTINCT FROM fleet_use))) AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND (status='ACTIVE' OR "evidenceState"='CONFIRMED_CLEARED') ORDER BY (status='ACTIVE') DESC,"createdAt" DESC,id LIMIT 20) q),'[]'::jsonb));
 END IF;
 IF act='targets' AND scope_role='PERSONAL' THEN RETURN jsonb_build_object('status','ready','targets',scc.a14_capture_targets(u,p_vehicle,pid)); END IF;
 IF coalesce(p_payload->>'attachmentId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid'); END IF;
 aid:=(p_payload->>'attachmentId')::uuid;
 SELECT * INTO a FROM scc."Attachment" WHERE id=aid AND ((scope_role='PERSONAL' AND "ownerUserId"=u AND "driverAssignmentId" IS NULL) OR (scope_role='DRIVER' AND "ownerUserId"=u AND "driverAssignmentId"=driver_assignment) OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" d WHERE d.id="Attachment"."driverAssignmentId" AND d."vehicleId"=p_vehicle AND d."periodId"=pid AND d."fleetUseId" IS NOT DISTINCT FROM fleet_use))) AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' FOR UPDATE;
 IF act='targets' THEN
  IF a.id IS NULL OR a."evidenceState"<>'READY' THEN RETURN jsonb_build_object('status','denied'); END IF;
  RETURN jsonb_build_object('status','ready','targets',scc.a17_capture_targets(a."ownerUserId",p_vehicle,pid,a."driverAssignmentId"));
 END IF;
 IF act='reserve' THEN
  activity:=p_payload->>'captureActivity';
  IF activity IS NOT NULL AND activity NOT IN ('odometer','energy','expense','service','tax','insurance') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF scope_role='DRIVER' AND activity IN ('tax','insurance') THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF coalesce(p_payload->>'sizeBytes','')!~'^[0-9]{1,6}$' OR coalesce(p_payload->>'checksum','')!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  sz:=(p_payload->>'sizeBytes')::bigint;digest:=p_payload->>'checksum';
  IF sz NOT BETWEEN 4 AND 524288 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF a.id IS NOT NULL THEN
   IF a."sizeBytes"<>sz OR a.checksum<>digest OR a."captureActivity" IS DISTINCT FROM activity THEN RETURN jsonb_build_object('status','conflict'); END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM scc."Attachment" WHERE id=aid) THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF (SELECT count(*) FROM scc."Attachment" WHERE "ownerUserId"=u AND "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP') AND status='ACTIVE')>=10 THEN RETURN jsonb_build_object('status','limit'); END IF;
   PERFORM pg_advisory_xact_lock(141400,1);
   IF (SELECT count(*) FROM scc."Attachment" WHERE "retentionClass" IN ('ODOMETER_VERIFICATION_TEMP','CAPTURE_VERIFICATION_TEMP') AND status='ACTIVE')>=256 THEN RETURN jsonb_build_object('status','limit'); END IF;
   INSERT INTO scc."Attachment"(id,"ownerUserId","vehicleId","periodId","storageObjectKey","contentType","sizeBytes",checksum,"retentionClass","evidenceState","updatedAt","driverAssignmentId","createdAt","captureActivity")
    VALUES(aid,u,p_vehicle,pid,'a14/'||u::text||'/'||aid::text||'.jpg','image/jpeg',sz,digest,'CAPTURE_VERIFICATION_TEMP','RESERVED',now_at,driver_assignment,now_at,activity) RETURNING * INTO a;
  END IF;
 ELSE
  IF a.id IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='markReady' THEN
   IF a."evidenceState" NOT IN ('RESERVED','READY') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState"='RESERVED' THEN
    IF to_regprocedure('scc_auth_private.a14_object_state(text)') IS NULL THEN RETURN jsonb_build_object('status','unavailable'); END IF;
    IF scc_auth_private.a14_object_state(a."storageObjectKey") IS DISTINCT FROM 'PRESENT' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."Attachment" SET "evidenceState"='READY',"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
   END IF;
  ELSIF act='confirm' THEN
   BEGIN expected:=(p_payload->>'fact')::jsonb; EXCEPTION WHEN invalid_text_representation THEN RETURN jsonb_build_object('status','invalid'); END;
   IF expected IS NULL OR jsonb_typeof(expected)<>'object' OR coalesce(expected->>'id','')!~*uuid_pattern OR coalesce(expected->>'kind','') NOT IN ('odometer','expense','service','compliance') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED') THEN
    IF a."captureVerifiedFact" IS DISTINCT FROM expected THEN RETURN jsonb_build_object('status','conflict'); END IF;
   ELSE
    IF a."evidenceState"<>'READY' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    SELECT x INTO fact FROM jsonb_array_elements(CASE WHEN scope_role='PERSONAL' THEN scc.a14_capture_targets(u,p_vehicle,pid) ELSE scc.a17_capture_targets(a."ownerUserId",p_vehicle,pid,a."driverAssignmentId") END) x WHERE x=expected;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    k:=fact->>'kind';tid:=(fact->>'id')::uuid;
    -- The stored activity is a user-selected intent, never a new authorization grant.
    IF a."captureActivity" IS NOT NULL AND NOT coalesce(CASE a."captureActivity"
      WHEN 'odometer' THEN k='odometer'
      WHEN 'energy' THEN k='expense' AND fact->>'type' IN ('FUEL','CHARGING')
      WHEN 'expense' THEN k='expense' AND coalesce(fact->>'type','') NOT IN ('FUEL','CHARGING')
      WHEN 'service' THEN k='service'
      WHEN 'tax' THEN k='compliance' AND fact->>'value' IN ('ROAD_TAX','COMPULSORY_INSURANCE','INSPECTION','OTHER')
      WHEN 'insurance' THEN k='compliance' AND fact->>'value'='VOLUNTARY_INSURANCE'
      ELSE false END,false) THEN RETURN jsonb_build_object('status','conflict'); END IF;
    -- Canonical writer scope and AppUser/Vehicle locks are held. Insert typed association once.
    IF k='expense' THEN INSERT INTO scc."ExpenseAttachment"(id,"vehicleId","periodId","expenseId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at);
    ELSIF k='service' THEN INSERT INTO scc."ServiceAttachment"(id,"vehicleId","periodId","serviceRecordId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at);
    ELSIF k='compliance' THEN INSERT INTO scc."VehicleComplianceAttachment"(id,"vehicleId","periodId","expiryId","attachmentId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,tid,aid,now_at); END IF;
    UPDATE scc."Attachment" SET "evidenceState"='CONFIRMED_PENDING_DELETE',"captureVerifiedFact"=fact,"odometerRecordId"=CASE WHEN k='odometer' THEN tid ELSE NULL END,
     "evidenceReviewedKm"=CASE WHEN k='odometer' THEN (fact->>'value')::int ELSE NULL END,"evidenceReviewerId"=u,"evidenceReviewedAt"=now_at,"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
    INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
     VALUES(gen_random_uuid(),u,'A14_CAPTURE_CONFIRMED','Attachment',aid::text,now_at,aid::text,jsonb_build_object('vehicleId',p_vehicle,'periodId',pid,'targetId',tid,'kind',k),now_at);
   END IF;
  ELSIF act='remove' THEN
   IF a."evidenceState" NOT IN ('RESERVED','READY','REMOVAL_PENDING_DELETE','REMOVED') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState" IN ('RESERVED','READY') THEN UPDATE scc."Attachment" SET "evidenceState"='REMOVAL_PENDING_DELETE',"updatedAt"=now_at WHERE id=aid RETURNING * INTO a; END IF;
  ELSIF act='markCleared' THEN
   IF a."evidenceState" NOT IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE','CONFIRMED_CLEARED','REMOVED') THEN RETURN jsonb_build_object('status','conflict'); END IF;
   IF a."evidenceState" IN ('CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE') THEN
    IF to_regprocedure('scc_auth_private.a14_object_state(text)') IS NULL THEN RETURN jsonb_build_object('status','unavailable'); END IF;
    IF scc_auth_private.a14_object_state(a."storageObjectKey") IS DISTINCT FROM 'ABSENT' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."Attachment" SET "evidenceState"=CASE a."evidenceState" WHEN 'CONFIRMED_PENDING_DELETE' THEN 'CONFIRMED_CLEARED' ELSE 'REMOVED' END,status='ARCHIVED',"evidenceClearedAt"=now_at,"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
   END IF;
  END IF;
 END IF;
 RETURN jsonb_build_object('status','ready','capture',jsonb_build_object('id',a.id,'state',a."evidenceState",'capturedAt',a."createdAt",'captureActivity',a."captureActivity",'sizeBytes',a."sizeBytes",'checksum',a.checksum,'objectKey',a."storageObjectKey",'verifiedFact',a."captureVerifiedFact",'reviewedAt',a."evidenceReviewedAt",'clearedAt',a."evidenceClearedAt"));
END $fn$;
REVOKE ALL ON FUNCTION scc.a14_pending_capture(uuid,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION scc.a14_pending_capture(uuid,uuid,uuid,jsonb) TO scc_app_login;
