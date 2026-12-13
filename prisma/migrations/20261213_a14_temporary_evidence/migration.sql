-- A14 temporary odometer evidence, additive after A13; paused A12 M19 is not included.
BEGIN;
ALTER TABLE scc."Attachment"
 ADD COLUMN "odometerRecordId" uuid,
 ADD COLUMN "evidenceState" text,
 ADD COLUMN "evidenceReviewerId" uuid,
 ADD COLUMN "evidenceReviewedAt" timestamptz(3),
 ADD COLUMN "evidenceReviewedKm" integer,
 ADD COLUMN "evidenceClearedAt" timestamptz(3),
 ADD CONSTRAINT "Attachment_odometer_evidence_fkey" FOREIGN KEY ("odometerRecordId","vehicleId","periodId") REFERENCES scc."OdometerRecord"(id,"vehicleId","periodId") ON DELETE RESTRICT ON UPDATE RESTRICT,
 ADD CONSTRAINT "Attachment_evidenceReviewerId_fkey" FOREIGN KEY ("evidenceReviewerId") REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 ADD CONSTRAINT attachment_temporary_evidence_state CHECK (
 ("retentionClass"<>'ODOMETER_VERIFICATION_TEMP' AND "odometerRecordId" IS NULL AND "evidenceState" IS NULL AND "evidenceReviewerId" IS NULL AND "evidenceReviewedAt" IS NULL AND "evidenceReviewedKm" IS NULL AND "evidenceClearedAt" IS NULL)
 OR ("retentionClass"='ODOMETER_VERIFICATION_TEMP' AND "odometerRecordId" IS NOT NULL AND "vehicleId" IS NOT NULL AND "periodId" IS NOT NULL
  AND "evidenceState" IS NOT NULL AND "evidenceState" IN ('RESERVED','READY','CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE','CONFIRMED_CLEARED','REMOVED')
  AND "storageObjectKey"='a14/'||"ownerUserId"::text||'/'||id::text||'.jpg'
  AND "contentType"='image/jpeg' AND "sizeBytes" BETWEEN 4 AND 524288 AND checksum IS NOT NULL AND checksum~'^[0-9a-f]{64}$'
  AND (( "evidenceState" IN ('CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED') AND "evidenceReviewerId" IS NOT NULL AND "evidenceReviewedAt" IS NOT NULL AND "evidenceReviewedKm" IS NOT NULL AND "evidenceReviewedKm" BETWEEN 0 AND 999999999)
       OR ("evidenceState" NOT IN ('CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED') AND "evidenceReviewerId" IS NULL AND "evidenceReviewedAt" IS NULL AND "evidenceReviewedKm" IS NULL))
  AND (("evidenceState" IN ('CONFIRMED_CLEARED','REMOVED') AND status='ARCHIVED' AND "evidenceClearedAt" IS NOT NULL)
       OR ("evidenceState" NOT IN ('CONFIRMED_CLEARED','REMOVED') AND status='ACTIVE' AND "evidenceClearedAt" IS NULL))));
CREATE UNIQUE INDEX a14_one_live_evidence_per_odometer ON scc."Attachment"("odometerRecordId") WHERE "retentionClass"='ODOMETER_VERIFICATION_TEMP' AND "evidenceState" <> 'REMOVED';

-- The backend alone calls this wrapper. markReady and markCleared are trusted
-- storage-adapter transitions, NEVER direct client actions. The photo itself is
-- an object in a private bucket, not SQL metadata, and is not deleted with SQL.
CREATE FUNCTION scc.a14_odometer_evidence(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pid uuid; act text; aid uuid; oid uuid; expected_km int; o scc."OdometerRecord"%ROWTYPE; a scc."Attachment"%ROWTYPE; now_at timestamptz:=date_trunc('milliseconds',clock_timestamp()); sz bigint; digest text;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p_payload->>'action';
 IF act IS NULL OR act NOT IN ('list','reserve','markReady','confirm','remove','markCleared') OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>ALL(CASE act WHEN 'list' THEN ARRAY['action','recordId'] WHEN 'reserve' THEN ARRAY['action','recordId','attachmentId','sizeBytes','checksum'] WHEN 'confirm' THEN ARRAY['action','recordId','attachmentId','reviewedKm'] ELSE ARRAY['action','recordId','attachmentId'] END) OR jsonb_typeof(j.value)<>'string') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF coalesce(p_payload->>'recordId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid'); END IF;
 oid:=(p_payload->>'recordId')::uuid;
 IF act<>'list' THEN
  IF coalesce(p_payload->>'attachmentId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid'); END IF;
  aid:=(p_payload->>'attachmentId')::uuid;
 END IF;
 -- Same ownership and lock ordering as the canonical personal usage writer.
 SELECT op.id INTO pid FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 JOIN scc."Vehicle" ve ON ve."garageId"=ga.id JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle
 AND (ve.status='ACTIVE' OR (act IN ('list','remove','markCleared') AND ve.status='ARCHIVED'))
 FOR SHARE OF gm,op FOR UPDATE OF ve;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO o FROM scc."OdometerRecord" WHERE id=oid AND "vehicleId"=p_vehicle AND "periodId"=pid AND "recordedById"=u AND source='MANUAL' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act IN ('reserve','markReady','confirm') AND (o."verificationStatus"='REJECTED' OR EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE "correctionOfId"=oid)) THEN RETURN jsonb_build_object('status','conflict'); END IF;
 IF act='list' THEN
  SELECT * INTO a FROM scc."Attachment" WHERE "odometerRecordId"=oid AND "ownerUserId"=u AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='ODOMETER_VERIFICATION_TEMP' AND "evidenceState"<>'REMOVED' ORDER BY "createdAt" DESC,id LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','ready','evidence',NULL); END IF;
 ELSE
  SELECT * INTO a FROM scc."Attachment" WHERE id=aid AND "odometerRecordId"=oid AND "ownerUserId"=u AND "vehicleId"=p_vehicle AND "periodId"=pid AND "retentionClass"='ODOMETER_VERIFICATION_TEMP' FOR UPDATE;
  IF act IN ('reserve','markReady','confirm') AND a.id IS NOT NULL AND ((a."evidenceState"='RESERVED' AND a."createdAt"<=now_at-interval '24 hours') OR (a."evidenceState"='READY' AND a."updatedAt"<=now_at-interval '7 days')) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF act='reserve' THEN
   IF coalesce(p_payload->>'sizeBytes','')!~'^[0-9]{1,6}$' OR coalesce(p_payload->>'checksum','')!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   sz:=(p_payload->>'sizeBytes')::bigint;digest:=p_payload->>'checksum';
   IF sz NOT BETWEEN 4 AND 524288 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF a.id IS NOT NULL THEN
    IF a."sizeBytes"<>sz OR a.checksum<>digest THEN RETURN jsonb_build_object('status','conflict'); END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."Attachment" WHERE id=aid OR ("odometerRecordId"=oid AND "evidenceState"<>'REMOVED')) THEN RETURN jsonb_build_object('status','conflict'); END IF;
    -- A bounded per-owner temporary inventory. AppUser lock serializes reservations.
    IF (SELECT count(*) FROM scc."Attachment" WHERE "ownerUserId"=u AND "retentionClass"='ODOMETER_VERIFICATION_TEMP' AND status='ACTIVE')>=10 THEN RETURN jsonb_build_object('status','limit'); END IF;
    -- Global pilot cap: 256 reserved/active objects, serialized across accounts.
    PERFORM pg_advisory_xact_lock(141400,1);
    IF (SELECT count(*) FROM scc."Attachment" WHERE "retentionClass"='ODOMETER_VERIFICATION_TEMP' AND status='ACTIVE')>=256 THEN RETURN jsonb_build_object('status','limit'); END IF;
    INSERT INTO scc."Attachment"(id,"ownerUserId","vehicleId","periodId","odometerRecordId","storageObjectKey","contentType","sizeBytes",checksum,"retentionClass","evidenceState","updatedAt")
    VALUES(aid,u,p_vehicle,pid,oid,'a14/'||u::text||'/'||aid::text||'.jpg','image/jpeg',sz,digest,'ODOMETER_VERIFICATION_TEMP','RESERVED',now_at) RETURNING * INTO a;
   END IF;
  ELSE
   IF a.id IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF act='markReady' THEN
    IF a."evidenceState" NOT IN ('RESERVED','READY') THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF a."evidenceState"='RESERVED' AND (to_regprocedure('scc_auth_private.a14_object_state(text)') IS NULL) THEN RETURN jsonb_build_object('status','unavailable'); END IF;
    IF a."evidenceState"='RESERVED' AND scc_auth_private.a14_object_state(a."storageObjectKey") IS DISTINCT FROM 'PRESENT' THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF a."evidenceState"='RESERVED' THEN UPDATE scc."Attachment" SET "evidenceState"='READY',"updatedAt"=now_at WHERE id=aid RETURNING * INTO a; END IF;
   ELSIF act='confirm' THEN
    IF coalesce(p_payload->>'reviewedKm','')!~'^[0-9]{1,9}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    expected_km:=(p_payload->>'reviewedKm')::int;
    IF o."valueKm"<>expected_km OR a."evidenceState" NOT IN ('READY','CONFIRMED_PENDING_DELETE','CONFIRMED_CLEARED') THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF a."evidenceState"='READY' THEN
     UPDATE scc."Attachment" SET "evidenceState"='CONFIRMED_PENDING_DELETE',"evidenceReviewerId"=u,"evidenceReviewedKm"=expected_km,"evidenceReviewedAt"=now_at,"updatedAt"=now_at WHERE id=aid RETURNING * INTO a;
     INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
      VALUES(gen_random_uuid(),u,'A14_PERSONAL_EVIDENCE_CONFIRMED','OdometerRecord',oid::text,now_at,aid::text,jsonb_build_object('vehicleId',p_vehicle,'periodId',pid,'valueKm',expected_km,'attachmentId',aid),now_at);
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
 END IF;
 RETURN jsonb_build_object('status','ready','evidence',jsonb_build_object('id',a.id,'recordId',oid,'state',a."evidenceState",'reviewedKm',a."evidenceReviewedKm",'reviewedAt',a."evidenceReviewedAt",'clearedAt',a."evidenceClearedAt",'sizeBytes',a."sizeBytes",'checksum',a.checksum,'objectKey',a."storageObjectKey",'recordKm',o."valueKm",'superseded',EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE "correctionOfId"=oid)));
END $fn$;
REVOKE ALL ON FUNCTION scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
