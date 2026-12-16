-- UX02 #70 additive recording; M30 belongs to Commerce. Isolated branch qualification only until predecessor reconciliation.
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


ALTER TABLE scc."Expense" ADD COLUMN "odometerRecordId" uuid;
ALTER TABLE scc."Expense" ADD CONSTRAINT expense_odometer_scope_fkey
 FOREIGN KEY ("odometerRecordId","vehicleId","periodId") REFERENCES scc."OdometerRecord"(id,"vehicleId","periodId")
 ON DELETE RESTRICT ON UPDATE RESTRICT;

CREATE OR REPLACE FUNCTION scc.personal_expenses(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE fleet_use uuid; driver_assignment uuid; assignment_end timestamptz; scope_role text:='OWNER'; u uuid; g uuid; pid uuid; started timestamptz; op text; period_text text; scope_text text; first_at timestamptz; end_at timestamptz; when_at timestamptz; event_id uuid; idem text; amt numeric; odo_km int; cat uuid; note_text text; category_code text; old_exp scc."Expense"%ROWTYPE; replayed boolean:=false; result jsonb; categories jsonb;
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload ? 'fleetUseId' THEN
  IF jsonb_typeof(p_payload->'fleetUseId') IS DISTINCT FROM 'string' OR coalesce(p_payload->>'fleetUseId','')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  fleet_use:=(p_payload->>'fleetUseId')::uuid;
  SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role,s.assignment_id,s.assignment_end INTO g,pid,started,scope_role,driver_assignment,assignment_end FROM scc.a17_mixed_record_scope(u,p_vehicle,fleet_use) s;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
  p_payload:=p_payload-'fleetUseId';
 ELSE
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role,s.assignment_id,s.assignment_end INTO g,pid,started,scope_role,driver_assignment,assignment_end FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
 END IF;
 END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF scope_role='VIEWER' AND p_payload->>'action' IS DISTINCT FROM 'list' THEN RETURN jsonb_build_object('status','denied'); END IF;
 op:=p_payload->>'action'; period_text:=p_payload->>'period';scope_text:=p_payload->>'scope';
 IF fleet_use IS NOT NULL AND scope_text='all' AND scope_role NOT IN ('FLEET_OWNER','FLEET_FINANCE') THEN RETURN jsonb_build_object('status','denied');END IF;
 IF scope_role='DRIVER' AND (op IS DISTINCT FROM 'record' OR scope_text IS DISTINCT FROM 'vehicle') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role LIKE 'FLEET_%' AND NOT (scope_role='FLEET_OWNER' AND (op='list' OR (op='record' AND scope_text='vehicle')) OR scope_role='FLEET_FINANCE' AND op='list') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER','FLEET_FINANCE') AND scope_text IS DISTINCT FROM 'vehicle' THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR period_text IS NULL OR period_text!~'^(19[0-9]{2}|20[0-9]{2}|21[0-9]{2})(-(0[1-9]|1[0-2]))?$' OR scope_text IS NULL OR scope_text NOT IN ('vehicle','all') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action','period','scope'] ELSE ARRAY['action','period','scope','requestId','occurredAt','amount','category','note','odometerKm'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 first_at:=make_date(left(period_text,4)::int,CASE WHEN length(period_text)=7 THEN right(period_text,2)::int ELSE 1 END,1)::timestamp AT TIME ZONE 'Asia/Bangkok';
 end_at:=CASE WHEN length(period_text)=7 THEN ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 month') AT TIME ZONE 'Asia/Bangkok' ELSE ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 year') AT TIME ZONE 'Asia/Bangkok' END;
 IF op='record' THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'amount') IS DISTINCT FROM 'string' OR (p_payload->>'amount')!~'^[0-9]{1,16}(\.[0-9]{1,2})?$' OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt')!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$' OR (p_payload?'note' AND jsonb_typeof(p_payload->'note') NOT IN ('string','null')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p_payload?'odometerKm' AND jsonb_typeof(p_payload->'odometerKm') NOT IN ('string','null') THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF p_payload->>'odometerKm' IS NOT NULL THEN
   IF p_payload->>'odometerKm'!~'^[0-9]{1,9}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   odo_km:=(p_payload->>'odometerKm')::int;
  END IF;
  event_id:=(p_payload->>'requestId')::uuid; amt:=(p_payload->>'amount')::numeric;
  BEGIN when_at:=(p_payload->>'occurredAt')::timestamptz; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid'); END;
  note_text:=nullif(btrim(p_payload->>'note'),'');category_code:=p_payload->>'category';
  IF amt<=0 OR when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR length(coalesce(note_text,''))>240 OR category_code IS NULL OR category_code NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER') OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF scope_role='FLEET_OWNER' AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF scope_role='DRIVER' AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end) OR category_code NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','CAR_WASH','ACCESSORIES','OTHER')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=category_code AND status='ACTIVE';
  IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid'); END IF;
  idem:='a04:'||event_id::text||':'||encode(sha256(convert_to(jsonb_build_object('vehicle',p_vehicle,'period',pid,'at',when_at,'amount',amt,'category',category_code,'note',note_text)::text,'UTF8')),'hex');
  IF odo_km IS NOT NULL THEN idem:=idem||':odo:'||odo_km::text;END IF;
  SELECT * INTO old_exp FROM scc."Expense" WHERE id=event_id;
  IF FOUND THEN
   IF old_exp."vehicleId"<>p_vehicle OR old_exp."periodId"<>pid OR old_exp."recordedById"<>u OR old_exp."driverAssignmentId" IS DISTINCT FROM driver_assignment OR old_exp."idempotencyKey" IS DISTINCT FROM idem OR old_exp.kind<>'GENERAL' OR old_exp.status<>'ACTIVE'
    OR old_exp."odometerRecordId" IS DISTINCT FROM (CASE WHEN odo_km IS NOT NULL THEN event_id ELSE NULL END)
    THEN RETURN jsonb_build_object('status','invalid'); END IF;
   replayed:=true;
  ELSE
   BEGIN
    IF odo_km IS NOT NULL THEN
     INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt","driverAssignmentId")
     VALUES(event_id,p_vehicle,pid,when_at,odo_km,'MANUAL',u,idem,statement_timestamp(),driver_assignment);
    END IF;
    INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt","driverAssignmentId","odometerRecordId") VALUES(event_id,p_vehicle,pid,cat,when_at,amt,'THB','GENERAL',note_text,u,idem,statement_timestamp(),driver_assignment,CASE WHEN odo_km IS NOT NULL THEN event_id ELSE NULL END);
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid'); END;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO categories FROM scc."ExpenseCategory" WHERE status='ACTIVE' AND code IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER');
 IF scope_role='DRIVER' THEN
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'period',period_text,'scope','vehicle','replayed',replayed,'categories','[]'::jsonb,'count',0,'truncated',false,'entries','[]'::jsonb,'totals','[]'::jsonb,'byCategory','[]'::jsonb,'byVehicle','[]'::jsonb,'cashPerKm',NULL,'economicTco',NULL);
 END IF;
 -- Scope through original ownership periods, never through current vehicle assignment alone.
 WITH eligible AS MATERIALIZED (
  SELECT e.id,e."vehicleId" AS vehicle_id,e."periodId" AS period_id,e."occurredAt" AS at,e.amount,e.currency,e.kind,CASE WHEN scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND p."garageId"<>g THEN NULL ELSE e.note END AS note,c.code,c.name,
   CASE WHEN e."recordedById"=u THEN 'ฉัน' WHEN scope_role IN ('OWNER','FLEET_OWNER','FLEET_FINANCE') THEN coalesce(nullif(btrim((SELECT au."displayName" FROM scc."AppUser" au WHERE au.id=e."recordedById")),''),CASE WHEN e."driverAssignmentId" IS NOT NULL THEN 'พนักงานขับรถ' ELSE 'ผู้บันทึกไม่ระบุชื่อ' END) ELSE NULL END AS recorder_name,
   CASE WHEN v."garageId"=g OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x."garageId"=g AND x."vehicleId"=e."vehicleId" AND x."periodId"=e."periodId" AND scc.a17_use_current(x.id,g,x."vehicleId",x."periodId"))) THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถยนต์') ELSE 'รถในประวัติการครอบครอง' END AS vehicle_name
  FROM scc."Expense" e JOIN scc."VehicleOwnershipPeriod" p ON p.id=e."periodId" AND p."vehicleId"=e."vehicleId"
  JOIN scc."Vehicle" v ON v.id=e."vehicleId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
  WHERE ((p."garageId"=g AND (scope_role IN ('OWNER','FLEET_OWNER','FLEET_FINANCE') OR p.id=pid)) OR (scope_role IN ('FLEET_OWNER','FLEET_FINANCE') AND EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x."garageId"=g AND x."vehicleId"=e."vehicleId" AND x."periodId"=e."periodId" AND scc.a17_use_current(x.id,g,x."vehicleId",x."periodId")))) AND (scope_text='all' OR e."vehicleId"=p_vehicle) AND e.status='ACTIVE' AND e."occurredAt">=first_at AND e."occurredAt"<end_at
 ), ledger AS (SELECT * FROM eligible ORDER BY at DESC,id DESC LIMIT 2000),
 by_cat AS (SELECT code,name,currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY code,name,currency),
 by_car AS (SELECT vehicle_id,vehicle_name,currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY vehicle_id,vehicle_name,currency),
 by_currency AS (SELECT currency,sum(amount) AS amount,count(*) AS n FROM eligible GROUP BY currency),
 actual AS (
 SELECT o."occurredAt" AS at,o."valueKm" AS km,o."resetReason" AS reset_reason
 FROM scc."OdometerRecord" o
 WHERE scope_text='vehicle' AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt">=first_at AND o."occurredAt"<end_at AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id)
 ), bounds AS (SELECT (SELECT at FROM actual ORDER BY at,km LIMIT 1) AS lo,(SELECT at FROM actual ORDER BY at DESC,km DESC LIMIT 1) AS hi,(SELECT km FROM actual ORDER BY at,km LIMIT 1) AS lo_km,(SELECT km FROM actual ORDER BY at DESC,km DESC LIMIT 1) AS hi_km),
 metric AS (
 SELECT CASE WHEN b.hi>b.lo AND b.hi_km>b.lo_km AND NOT EXISTS(SELECT 1 FROM actual WHERE at>b.lo AND at<=b.hi AND reset_reason IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM actual GROUP BY at HAVING count(DISTINCT km)>1)
 AND NOT EXISTS(SELECT 1 FROM (SELECT km,lag(km) OVER(ORDER BY at,km) previous_km FROM actual) readings WHERE km<previous_km)
 AND NOT EXISTS(SELECT 1 FROM eligible WHERE period_id=pid AND at>b.lo AND at<=b.hi AND currency<>'THB')
 THEN jsonb_build_object('from',b.lo,'to',b.hi,'distanceKm',b.hi_km-b.lo_km,'cashPerKm',round(coalesce((SELECT sum(amount) FROM eligible WHERE period_id=pid AND at>b.lo AND at<=b.hi AND currency='THB'),0)/(b.hi_km-b.lo_km),2)::text) ELSE NULL END AS value FROM bounds b
 )
 SELECT jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'period',period_text,'scope',scope_text,'replayed',replayed,'categories',categories,
 'count',(SELECT count(*) FROM eligible),'truncated',(SELECT count(*)>2000 FROM eligible),
 'entries',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'vehicleId',vehicle_id,'vehicleName',vehicle_name,'occurredAt',at,'amount',amount::text,'currency',currency,'kind',kind,'category',code,'categoryName',name,'note',note,'recordedByName',recorder_name) ORDER BY at DESC,id DESC) FROM ledger),'[]'::jsonb),
 'totals',coalesce((SELECT jsonb_agg(jsonb_build_object('currency',currency,'amount',amount::text,'count',n) ORDER BY currency) FROM by_currency),'[]'::jsonb),
 'byCategory',coalesce((SELECT jsonb_agg(jsonb_build_object('code',code,'name',name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,code) FROM by_cat),'[]'::jsonb),
 'byVehicle',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicleId',vehicle_id,'vehicleName',vehicle_name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,vehicle_id) FROM by_car),'[]'::jsonb),
 'cashPerKm',(SELECT value FROM metric),'economicTco',NULL) INTO result;
 RETURN result;
END $fn$;



ALTER TABLE scc."VehicleDocumentExpiry" ADD COLUMN "odometerRecordId" uuid;
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT compliance_odometer_scope_fkey
 FOREIGN KEY ("odometerRecordId","vehicleId","periodId") REFERENCES scc."OdometerRecord"(id,"vehicleId","periodId")
 ON DELETE RESTRICT ON UPDATE RESTRICT;

CREATE OR REPLACE FUNCTION scc.a16_maintenance_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE fleet_use uuid; provider_location uuid; provider_name text; scope_role text:='OWNER';u uuid;g uuid;pid uuid;started timestamptz;op text;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 variant_id uuid;task_row scc."MaintenanceTask"%ROWTYPE;rule_row scc."MaintenanceRule"%ROWTYPE;rule_count int;last_service scc."ServiceRecord"%ROWTYPE;anchor_odo scc."OdometerRecord"%ROWTYPE;latest_odo scc."OdometerRecord"%ROWTYPE;safe_km int;anchor_km int;assessment jsonb;items jsonb:='[]'::jsonb;reason text;doc_id uuid;old_doc scc."VehicleDocumentExpiry"%ROWTYPE;prev uuid;doc_type scc."VehicleComplianceType";expiry date;effective date;event_date date;note_text text;provider text;plan text;tax_year int;outcome scc."VehicleInspectionOutcome";payment_id uuid;category_id uuid;payment_amount numeric;amount_text text;payment_time timestamptz;category_code text;existing_payment scc."Expense"%ROWTYPE;insured numeric;deductible_value numeric;eligible jsonb;doc_rows jsonb;warranty_rows jsonb;payload_hash text;old_hash text;replayed boolean:=false; odo_km int; odo_at timestamptz; odo_id uuid;
 personal scc."VehicleMaintenanceSchedule"%ROWTYPE;target_task uuid;expected_revision int;plan_req uuid;plan_km int;plan_month int;next_km int;next_date date;plan_hash text;personal_mode text;plan_trigger scc."MaintenanceTrigger";current_actual int;plan_state text;plan_missing boolean;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';date_pattern constant text:='^[0-9]{4}-[0-9]{2}-[0-9]{2}$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload?'fleetUseId' THEN
  IF p_link IS NOT NULL OR jsonb_typeof(p_payload->'fleetUseId') IS DISTINCT FROM 'string' OR coalesce(p_payload->>'fleetUseId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  fleet_use:=(p_payload->>'fleetUseId')::uuid;
  SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role INTO g,pid,started,scope_role FROM scc.a17_mixed_record_scope(u,p_vehicle,fleet_use) s;
  IF NOT FOUND OR scope_role NOT IN ('FLEET_OWNER','FLEET_FLEET_MANAGER') OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
  -- A full care writer is available only to the actual personal vehicle owner, never a company role alone.
  IF scope_role='FLEET_OWNER' AND EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x.id=fleet_use AND x."ownerUserId"=u) THEN
   SELECT op."garageId",op."startedAt" INTO g,started FROM scc."VehicleOwnershipPeriod" op WHERE op.id=pid AND op."vehicleId"=p_vehicle AND op."endedAt" IS NULL FOR SHARE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   scope_role:='OWNER';
  ELSE
   scope_role:='MIXED_CARE';
  END IF;
  p_payload:=p_payload-'fleetUseId';
 ELSIF p_link IS NOT NULL THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.location_id,s.provider_name INTO g,pid,started,provider_location,provider_name FROM scc.a16_write_scope(u,p_vehicle,p_link,'COMPLIANCE') s;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  scope_role:='PROVIDER';
 ELSE
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,opd FOR UPDATE OF ve;
 IF NOT FOUND THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.share_role INTO g,pid,started,scope_role FROM scc.a13_shared_scope(u,p_vehicle) s;
  IF NOT FOUND THEN
   SELECT s.garage_id,s.period_id,s.started_at,s.fleet_role INTO g,pid,started,scope_role FROM scc.a17_record_scope(u,p_vehicle) s;
   IF NOT FOUND OR scope_role NOT IN ('FLEET_OWNER','FLEET_FLEET_MANAGER') OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  END IF;
 END IF;
 END IF;
 IF p_link IS NOT NULL AND (p_payload->>'action' IS DISTINCT FROM 'record' OR jsonb_typeof(p_payload)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(ARRAY['action','requestId','type','expiresOn','effectiveFrom','eventDate','supersedesId'])) OR p_payload->>'type' NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') OR p_payload->>'expiresOn' IS NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','PROVIDER','FLEET_OWNER') AND (p_payload IS DISTINCT FROM '{"action":"list"}'::jsonb) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;


 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','record','setPlan') OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>ALL(CASE WHEN op='list' THEN ARRAY['action'] WHEN op='setPlan' THEN ARRAY['action','requestId','taskCode','expectedRevision','kmInterval','monthInterval','nextKm','nextDate'] ELSE ARRAY['action','requestId','type','expiresOn','effectiveFrom','eventDate','note','provider','plan','taxYear','outcome','supersedesId','amount','paidOn','existingExpenseId','insuredAmount','deductible','coverageNotes','odometerKm','odometerObservedAt'] END) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='setPlan' THEN
  BEGIN
   IF coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'expectedRevision','')!~'^[0-9]{1,9}$' THEN RAISE EXCEPTION 'invalid plan request' USING ERRCODE='22023';END IF;
   SELECT id INTO target_task FROM scc."MaintenanceTask" WHERE code=p_payload->>'taskCode' AND status='ACTIVE';
   IF NOT FOUND THEN RAISE EXCEPTION 'unknown task' USING ERRCODE='22023';END IF;
   IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('kmInterval','monthInterval','nextKm') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~'^[0-9]{1,9}$') OR (p_payload->>'nextDate' IS NOT NULL AND p_payload->>'nextDate'!~date_pattern) THEN RAISE EXCEPTION 'invalid plan target' USING ERRCODE='22023';END IF;
   plan_req:=(p_payload->>'requestId')::uuid;expected_revision:=(p_payload->>'expectedRevision')::int;plan_km:=(p_payload->>'kmInterval')::int;plan_month:=(p_payload->>'monthInterval')::int;next_km:=(p_payload->>'nextKm')::int;next_date:=(p_payload->>'nextDate')::date;
   IF plan_km<=0 OR plan_month NOT BETWEEN 1 AND 1200 OR next_km<0 OR next_date<'1900-01-01'::date OR next_date>'9999-12-31'::date OR ((plan_km IS NOT NULL OR plan_month IS NOT NULL) AND (next_km IS NOT NULL OR next_date IS NOT NULL)) THEN RAISE EXCEPTION 'invalid plan mode or range' USING ERRCODE='22023';END IF;
   plan_hash:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
   SELECT * INTO personal FROM scc."VehicleMaintenanceSchedule" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND "taskId"=target_task FOR UPDATE;
   IF FOUND AND personal."personalPlanRequestId"=plan_req THEN
    IF personal."personalPlanDigest" IS DISTINCT FROM plan_hash THEN RAISE EXCEPTION 'conflicting plan replay' USING ERRCODE='22023';END IF;
    replayed:=true;
   ELSE
    IF coalesce(personal."personalPlanRevision",0)<>expected_revision THEN RAISE EXCEPTION 'stale plan revision' USING ERRCODE='22023';END IF;
    INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","calculationVersion","computedAt","updatedAt","personalKmInterval","personalMonthInterval","personalNextKm","personalNextDate","personalPlanRevision","personalPlanRequestId","personalPlanDigest","personalPlanSetAt")
     VALUES(gen_random_uuid(),p_vehicle,pid,target_task,'a06-v2',statement_timestamp(),statement_timestamp(),plan_km,plan_month,next_km,next_date,expected_revision+1,plan_req,plan_hash,statement_timestamp())
     ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "personalKmInterval"=excluded."personalKmInterval","personalMonthInterval"=excluded."personalMonthInterval","personalNextKm"=excluded."personalNextKm","personalNextDate"=excluded."personalNextDate","personalPlanRevision"=excluded."personalPlanRevision","personalPlanRequestId"=excluded."personalPlanRequestId","personalPlanDigest"=excluded."personalPlanDigest","personalPlanSetAt"=excluded."personalPlanSetAt","updatedAt"=excluded."updatedAt";
   END IF;
  EXCEPTION WHEN data_exception OR check_violation OR unique_violation THEN RETURN jsonb_build_object('status','invalid');END;
 END IF;
 IF op='record' THEN
  IF coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'type','') NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','OTHER') THEN RETURN jsonb_build_object('status','invalid');END IF;
  doc_id:=(p_payload->>'requestId')::uuid;doc_type:=(p_payload->>'type')::scc."VehicleComplianceType";
  payload_hash:=encode(sha256(convert_to(p_payload::text||coalesce(p_link::text,''),'UTF8')),'hex');
  -- Native id and payload hash keep a retry identical, including a linked payment.
  SELECT * INTO old_doc FROM scc."VehicleDocumentExpiry" WHERE id=doc_id;
  IF FOUND THEN
   IF old_doc."vehicleId"<>p_vehicle OR old_doc."periodId"<>pid OR old_doc."recordedById" IS DISTINCT FROM u OR old_doc."requestDigest" IS DISTINCT FROM payload_hash THEN RETURN jsonb_build_object('status','invalid');END IF;
   replayed:=true;
  ELSE
   BEGIN
    IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('expiresOn','effectiveFrom','eventDate','paidOn') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~date_pattern) THEN RAISE EXCEPTION 'invalid date' USING ERRCODE='22023';END IF;
    -- A reading is an explicit observed fact, never inferred from expiry, policy or payment dates.
    IF (p_payload->>'odometerKm' IS NULL) <> (p_payload->>'odometerObservedAt' IS NULL) THEN RAISE EXCEPTION 'mileage and observation time required together' USING ERRCODE='22023';END IF;
    IF p_payload->>'odometerKm' IS NOT NULL THEN
     IF p_link IS NOT NULL OR p_payload->>'odometerKm'!~'^[0-9]{1,9}$' OR p_payload->>'odometerObservedAt'!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$' THEN RAISE EXCEPTION 'invalid mileage' USING ERRCODE='22023';END IF;
     odo_km:=(p_payload->>'odometerKm')::int;odo_at:=(p_payload->>'odometerObservedAt')::timestamptz;
     IF odo_at<'1900-01-01'::timestamptz OR odo_at>statement_timestamp()+interval '1 minute' OR (odo_at<started AND (scope_role='FLEET_OWNER' OR EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid))) THEN RAISE EXCEPTION 'invalid observation time' USING ERRCODE='22023';END IF;
    END IF;
    expiry:=(p_payload->>'expiresOn')::date;effective:=(p_payload->>'effectiveFrom')::date;event_date:=(p_payload->>'eventDate')::date;
    IF expiry<'1900-01-01'::date OR effective<'1900-01-01'::date OR event_date<'1900-01-01'::date OR event_date>today OR effective>expiry THEN RAISE EXCEPTION 'invalid validity' USING ERRCODE='22023';END IF;
    IF (scope_role='FLEET_OWNER' OR EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) AND (effective<(started AT TIME ZONE 'Asia/Bangkok')::date OR event_date<(started AT TIME ZONE 'Asia/Bangkok')::date) THEN RAISE EXCEPTION 'prior period' USING ERRCODE='22023';END IF;
    note_text:=nullif(btrim(p_payload->>'note'),'');provider:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;plan:=nullif(btrim(p_payload->>'plan'),'');
    IF length(provider)>240 OR length(plan)>240 THEN RAISE EXCEPTION 'invalid provider' USING ERRCODE='22023';END IF;
    IF p_payload->>'supersedesId' IS NOT NULL THEN
     IF p_payload->>'supersedesId'!~*uuid_pattern THEN RAISE EXCEPTION 'invalid renewal' USING ERRCODE='22023';END IF;prev:=(p_payload->>'supersedesId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=prev AND d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=doc_type AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id)) THEN RAISE EXCEPTION 'invalid renewal target' USING ERRCODE='22023';END IF;
    END IF;
    -- A provider may record a first known fact or explicitly supersede its own current fact only.
    IF p_link IS NOT NULL AND ((prev IS NULL AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=doc_type AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id))) OR (prev IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=prev AND d."providerLinkId"=p_link))) THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF p_payload->>'taxYear' IS NOT NULL THEN IF doc_type<>'ROAD_TAX' OR p_payload->>'taxYear'!~'^[0-9]{4}$' THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;tax_year:=(p_payload->>'taxYear')::int;IF tax_year NOT BETWEEN 1900 AND 2200 THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;END IF;
    IF p_payload->>'outcome' IS NOT NULL THEN IF doc_type<>'INSPECTION' OR p_payload->>'outcome' NOT IN ('UNKNOWN','PASSED','FAILED') THEN RAISE EXCEPTION 'invalid outcome' USING ERRCODE='22023';END IF;outcome:=(p_payload->>'outcome')::scc."VehicleInspectionOutcome";END IF;
    IF plan IS NOT NULL AND doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') THEN RAISE EXCEPTION 'invalid plan' USING ERRCODE='22023';END IF;
    IF event_date IS NOT NULL AND doc_type NOT IN ('ROAD_TAX','INSPECTION') THEN RAISE EXCEPTION 'invalid event date' USING ERRCODE='22023';END IF;
    IF doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') AND (p_payload->>'insuredAmount' IS NOT NULL OR p_payload->>'deductible' IS NOT NULL OR p_payload->>'coverageNotes' IS NOT NULL) THEN RAISE EXCEPTION 'insurance details not applicable' USING ERRCODE='22023';END IF;
    IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('insuredAmount','deductible') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~'^[0-9]{1,16}([.][0-9]{1,2})?$') THEN RAISE EXCEPTION 'invalid coverage amount' USING ERRCODE='22023';END IF;
    insured:=(p_payload->>'insuredAmount')::numeric;deductible_value:=(p_payload->>'deductible')::numeric;
    INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",note,"requestDigest","providerLinkId","updatedAt") VALUES(doc_id,p_vehicle,pid,doc_type,expiry,effective,u,prev,note_text,payload_hash,p_link,statement_timestamp());
    IF doc_type='ROAD_TAX' THEN INSERT INTO scc."VehicleTaxRecord"(id,"vehicleId","periodId","expiryId","paidOn","taxYear","officeName","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,event_date,tax_year,provider,statement_timestamp());
    ELSIF doc_type IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') THEN INSERT INTO scc."VehicleInsurancePolicy"(id,"vehicleId","periodId","expiryId",type,"providerNameSnapshot","planName","insuredAmount",deductible,currency,"coverageNotes","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,doc_type,provider,plan,insured,deductible_value,CASE WHEN insured IS NOT NULL OR deductible_value IS NOT NULL THEN 'THB' ELSE NULL END,nullif(btrim(p_payload->>'coverageNotes'),''),statement_timestamp());
    ELSIF doc_type='INSPECTION' THEN INSERT INTO scc."VehicleInspectionRecord"(id,"vehicleId","periodId","expiryId","inspectedOn",outcome,"stationName","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,event_date,coalesce(outcome,'UNKNOWN'),provider,statement_timestamp());END IF;
    amount_text:=p_payload->>'amount';
    category_code:=CASE doc_type WHEN 'ROAD_TAX' THEN 'VEHICLE_TAX' WHEN 'COMPULSORY_INSURANCE' THEN 'COMPULSORY_INSURANCE' WHEN 'VOLUNTARY_INSURANCE' THEN 'VOLUNTARY_INSURANCE' WHEN 'INSPECTION' THEN 'INSPECTION' END;
    IF p_payload->>'existingExpenseId' IS NOT NULL THEN
     IF amount_text IS NOT NULL OR p_payload->>'paidOn' IS NOT NULL OR coalesce(p_payload->>'existingExpenseId','')!~*uuid_pattern OR category_code IS NULL THEN RAISE EXCEPTION 'invalid adoption' USING ERRCODE='22023';END IF;
     payment_id:=(p_payload->>'existingExpenseId')::uuid;
     SELECT e.* INTO existing_payment FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE e.id=payment_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND e.status='ACTIVE' AND e.kind='GENERAL' AND e.currency='THB' AND c.code=category_code FOR UPDATE OF e;
     IF NOT FOUND THEN RAISE EXCEPTION 'ineligible adoption' USING ERRCODE='22023';END IF;
     UPDATE scc."Expense" SET kind='COMPLIANCE',"updatedAt"=statement_timestamp() WHERE id=payment_id;
     INSERT INTO scc."VehicleComplianceExpense"(id,"vehicleId","periodId","expiryId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,payment_id,statement_timestamp());
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    ELSIF amount_text IS NOT NULL THEN
     -- New recorded payment only; no auto-link or reclassification of an existing expense.
     IF amount_text!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR amount_text::numeric<=0 OR doc_type='OTHER' THEN RAISE EXCEPTION 'invalid payment' USING ERRCODE='22023';END IF;
     -- Payment date is an explicitly entered fact, not inferred from expiry/inspection.
     IF p_payload->>'paidOn' IS NULL OR (p_payload->>'paidOn')::date>today OR (p_payload->>'paidOn')::date<'1900-01-01'::date OR ((p_payload->>'paidOn')::date<(started AT TIME ZONE 'Asia/Bangkok')::date AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid paid date' USING ERRCODE='22023';END IF;
     payment_time:=((p_payload->>'paidOn')::date::timestamp AT TIME ZONE 'Asia/Bangkok');
     category_code:=CASE doc_type WHEN 'ROAD_TAX' THEN 'VEHICLE_TAX' WHEN 'COMPULSORY_INSURANCE' THEN 'COMPULSORY_INSURANCE' WHEN 'VOLUNTARY_INSURANCE' THEN 'VOLUNTARY_INSURANCE' WHEN 'INSPECTION' THEN 'INSPECTION' END;
     SELECT id INTO category_id FROM scc."ExpenseCategory" WHERE code=category_code AND status='ACTIVE';IF NOT FOUND THEN RAISE EXCEPTION 'category unavailable' USING ERRCODE='22023';END IF;
     payment_id:=md5('a06:payment:'||doc_id::text)::uuid;payment_amount:=amount_text::numeric;
     INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt") VALUES(payment_id,p_vehicle,pid,category_id,payment_time,payment_amount,'THB','COMPLIANCE',note_text,u,'a06:payment:'||doc_id::text,statement_timestamp());
     INSERT INTO scc."VehicleComplianceExpense"(id,"vehicleId","periodId","expiryId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,doc_id,payment_id,statement_timestamp());
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    ELSIF p_payload->>'paidOn' IS NOT NULL THEN RAISE EXCEPTION 'payment amount required' USING ERRCODE='22023';END IF;
    IF odo_km IS NOT NULL THEN
     IF existing_payment."odometerRecordId" IS NOT NULL THEN
      -- Reuse the already recorded observation when adopting a payment; never duplicate it.
      SELECT o.id INTO odo_id FROM scc."OdometerRecord" o WHERE o.id=existing_payment."odometerRecordId"
       AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."recordedById"=u
       AND o."valueKm"=odo_km AND o."occurredAt"=odo_at AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'
       AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED');
      IF NOT FOUND THEN RAISE EXCEPTION 'existing payment mileage mismatch' USING ERRCODE='22023';END IF;
     ELSE
      odo_id:=doc_id;
      INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt")
       VALUES(odo_id,p_vehicle,pid,odo_at,odo_km,'MANUAL',u,'ux02:compliance:'||doc_id::text||':'||payload_hash,statement_timestamp());
     END IF;
     UPDATE scc."VehicleDocumentExpiry" SET "odometerRecordId"=odo_id WHERE id=doc_id;
    END IF;
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 END IF;
 IF p_link IS NOT NULL THEN
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_COMPLIANCE','VehicleDocumentExpiry',doc_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object('linkId',p_link)); END IF;
  RETURN jsonb_build_object('status','ready','recordId',doc_id,'replayed',replayed);
 END IF;
 -- Exact catalog variant plus qualified variant evidence. Do not guess by entered strings.
 SELECT v."variantId" INTO variant_id FROM scc."Vehicle" v JOIN scc."VehicleVariant" vv ON vv.id=v."variantId" AND vv.status='ACTIVE' JOIN scc."EvidenceSource" ev ON ev.id=vv."evidenceId" AND ev."reviewStatus"='VERIFIED' AND length(btrim(ev.reference))>0 AND ev."observedAt"<=statement_timestamp() WHERE v.id=p_vehicle;
 SELECT o.* INTO latest_odo FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=statement_timestamp() AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED') ORDER BY o."occurredAt" DESC,o.id DESC LIMIT 1;
 FOR task_row IN SELECT * FROM scc."MaintenanceTask" WHERE status='ACTIVE' ORDER BY code LOOP
  SELECT * INTO personal FROM scc."VehicleMaintenanceSchedule" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND "taskId"=task_row.id;
  personal_mode:=CASE WHEN personal."personalKmInterval" IS NOT NULL OR personal."personalMonthInterval" IS NOT NULL THEN 'INTERVAL' WHEN personal."personalNextKm" IS NOT NULL OR personal."personalNextDate" IS NOT NULL THEN 'TARGET' ELSE 'NONE' END;
  rule_row:=NULL;last_service:=NULL;anchor_odo:=NULL;anchor_km:=NULL;safe_km:=NULL;reason:=NULL;
  SELECT count(*) INTO rule_count FROM scc."MaintenanceRule" r JOIN scc."MaintenanceRuleApplicability" a ON a."ruleId"=r.id AND a."variantId"=variant_id JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" AND e."reviewStatus"='VERIFIED' AND length(btrim(e.reference))>0 AND e."observedAt"<=statement_timestamp() WHERE r."taskId"=task_row.id AND r.status='ACTIVE' AND (r."effectiveFrom" IS NULL OR r."effectiveFrom"<=today) AND (r."effectiveTo" IS NULL OR r."effectiveTo">=today);
  IF rule_count=1 THEN SELECT r.* INTO rule_row FROM scc."MaintenanceRule" r JOIN scc."MaintenanceRuleApplicability" a ON a."ruleId"=r.id AND a."variantId"=variant_id JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" AND e."reviewStatus"='VERIFIED' AND length(btrim(e.reference))>0 AND e."observedAt"<=statement_timestamp() WHERE r."taskId"=task_row.id AND r.status='ACTIVE' AND (r."effectiveFrom" IS NULL OR r."effectiveFrom"<=today) AND (r."effectiveTo" IS NULL OR r."effectiveTo">=today);END IF;
  SELECT s.* INTO last_service FROM scc."ServiceRecord" s JOIN scc."ServiceTaskCompletion" t ON t."serviceRecordId"=s.id AND t."taskId"=task_row.id WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE' AND s."performedAt"<=statement_timestamp() ORDER BY s."performedAt" DESC,s.id DESC LIMIT 1;
  IF last_service."odometerRecordId" IS NOT NULL THEN
   SELECT o.* INTO anchor_odo FROM scc."OdometerRecord" o WHERE o.id=last_service."odometerRecordId" AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt"=last_service."performedAt" AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED');
   IF anchor_odo.id IS NOT NULL AND latest_odo.id IS NOT NULL AND latest_odo."occurredAt">=anchor_odo."occurredAt" AND NOT EXISTS(
     SELECT 1 FROM (SELECT o."valueKm",o."resetReason",lag(o."valueKm") OVER(ORDER BY o."occurredAt",o.id) prior_km,lag(o."occurredAt") OVER(ORDER BY o."occurredAt",o.id) prior_time,o."occurredAt" FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt" BETWEEN anchor_odo."occurredAt" AND latest_odo."occurredAt" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED')) z WHERE z."resetReason" IS NOT NULL OR z."valueKm"<z.prior_km OR (z."occurredAt"=z.prior_time AND z."valueKm"<>z.prior_km)) THEN anchor_km:=anchor_odo."valueKm";safe_km:=latest_odo."valueKm";END IF;
  END IF;
  assessment:=scc.maintenance_assess(rule_row."triggerType",(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,rule_row."kmInterval",rule_row."monthInterval",today);
  reason:=CASE WHEN variant_id IS NULL THEN 'VARIANT_UNKNOWN' WHEN rule_count=0 THEN 'NO_VERIFIED_RULE' WHEN rule_count>1 THEN 'AMBIGUOUS_RULE' WHEN rule_row."triggerType"='CONDITION' THEN 'CONDITION_CHECK' WHEN last_service.id IS NULL THEN 'NO_CONFIRMED_COMPLETION' WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'EVIDENCE_BASED' END;
  IF personal_mode='INTERVAL' THEN
   plan_trigger:=CASE WHEN personal."personalKmInterval" IS NOT NULL AND personal."personalMonthInterval" IS NOT NULL THEN 'EITHER'::scc."MaintenanceTrigger" WHEN personal."personalKmInterval" IS NOT NULL THEN 'DISTANCE'::scc."MaintenanceTrigger" ELSE 'TIME'::scc."MaintenanceTrigger" END;
   assessment:=scc.maintenance_assess(plan_trigger,(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,personal."personalKmInterval",personal."personalMonthInterval",today);
   reason:=CASE WHEN last_service.id IS NULL THEN 'NO_CONFIRMED_COMPLETION' WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'PERSONAL_PLAN' END;
  ELSIF personal_mode='TARGET' THEN
   current_actual:=NULL;
   IF latest_odo.id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=statement_timestamp() AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED') AND ((o."occurredAt"=latest_odo."occurredAt" AND o."valueKm"<>latest_odo."valueKm") OR (o."occurredAt">=personal."personalPlanSetAt" AND (o."resetReason" IS NOT NULL OR o."correctionOfId" IS NOT NULL)))) THEN current_actual:=latest_odo."valueKm";END IF;
   plan_missing:=personal."personalNextKm" IS NOT NULL AND current_actual IS NULL;
   plan_state:=CASE WHEN personal."personalNextDate"<=today OR personal."personalNextKm"<=current_actual THEN 'DUE' WHEN plan_missing THEN 'UNKNOWN' WHEN personal."personalNextDate"<=today+30 OR personal."personalNextKm"::bigint-current_actual<=500 THEN 'DUE_SOON' ELSE 'NOT_DUE' END;
   assessment:=jsonb_build_object('state',plan_state,'dueDate',personal."personalNextDate",'dueKm',personal."personalNextKm");safe_km:=current_actual;
   reason:=CASE WHEN plan_state='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'PERSONAL_TARGET' END;
  END IF;
  IF scope_role IN ('OWNER','FLEET_OWNER') THEN
  INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","ruleId","lastServiceRecordId","lastOdometerRecordId","dueDate","dueKm",state,"calculationVersion","computedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,task_row.id,CASE WHEN personal_mode='NONE' THEN rule_row.id ELSE NULL END,CASE WHEN personal_mode='TARGET' THEN NULL ELSE last_service.id END,CASE WHEN safe_km IS NOT NULL THEN latest_odo.id ELSE NULL END,(assessment->>'dueDate')::date,(assessment->>'dueKm')::int,(assessment->>'state')::scc."MaintenanceState",'a06-v2',statement_timestamp(),statement_timestamp())
  ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "ruleId"=excluded."ruleId","lastServiceRecordId"=excluded."lastServiceRecordId","lastOdometerRecordId"=excluded."lastOdometerRecordId","dueDate"=excluded."dueDate","dueKm"=excluded."dueKm",state=excluded.state,"calculationVersion"=excluded."calculationVersion","computedAt"=excluded."computedAt","updatedAt"=excluded."updatedAt";
  END IF;
  items:=items||jsonb_build_array(assessment||jsonb_build_object('code',task_row.code,'name',task_row.name,'reason',reason,'lastServiceAt',last_service."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" ELSE NULL END,'planMode',personal_mode,'planRevision',coalesce(personal."personalPlanRevision",0),'personalKmInterval',personal."personalKmInterval",'personalMonthInterval',personal."personalMonthInterval",'personalNextKm',personal."personalNextKm",'personalNextDate',personal."personalNextDate",'ruleRevision',rule_row.revision,'trigger',rule_row."triggerType",'conditionNotes',rule_row."conditionNotes",'evidence',(SELECT jsonb_build_object('title',e.title,'publisher',e.publisher,'reference',e.reference,'version',e.version) FROM scc."EvidenceSource" e WHERE e.id=rule_row."evidenceId")));
 END LOOP;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER') THEN
  -- Explicit field projection, no raw insurance/policy/warranty/receipt data or plan mutation.
  SELECT coalesce(jsonb_agg(jsonb_build_object('code',x->>'code','name',x->>'name','state',x->>'state','dueDate',x->'dueDate','dueKm',x->'dueKm') ORDER BY x->>'code'),'[]'::jsonb) INTO items FROM jsonb_array_elements(items) x;
  SELECT coalesce(jsonb_agg(jsonb_build_object('type',d.type,'expiresOn',d."expiresOn",'state',CASE WHEN d."expiresOn" IS NULL THEN 'UNKNOWN' WHEN d."expiresOn"<today THEN 'EXPIRED' WHEN d."effectiveFrom">today THEN 'FUTURE' WHEN d."expiresOn"<=today+30 THEN 'EXPIRING' ELSE 'CURRENT' END) ORDER BY d.type,d."expiresOn"),'[]'::jsonb) INTO doc_rows
  FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.status='ACTIVE' AND d.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id AND n.status='ACTIVE');
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'variantKnown',variant_id IS NOT NULL,'items',items,'documents',doc_rows,'warranties','[]'::jsonb,'eligible','[]'::jsonb,'replayed',false);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'type',d.type,'expiresOn',d."expiresOn",'effectiveFrom',d."effectiveFrom",'supersedesId',d."supersedesId",'superseded',EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id),'note',d.note,'state',CASE WHEN d."expiresOn"<today THEN 'EXPIRED' WHEN d."effectiveFrom">today THEN 'FUTURE' WHEN d."expiresOn" IS NULL THEN 'UNKNOWN' WHEN d."expiresOn"<=today+30 THEN 'EXPIRING' ELSE 'CURRENT' END,'provider',coalesce(t."officeName",i."providerNameSnapshot",x."stationName"),'eventDate',coalesce(t."paidOn",x."inspectedOn"),'taxYear',t."taxYear",'plan',i."planName",'insuredAmount',i."insuredAmount"::text,'deductible',i.deductible::text,'coverageNotes',i."coverageNotes",'outcome',x.outcome,'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('amount',e.amount::text,'paidOn',(e."occurredAt" AT TIME ZONE 'Asia/Bangkok')::date,'currency',e.currency)) FROM scc."VehicleComplianceExpense" ce JOIN scc."Expense" e ON e.id=ce."expenseId" WHERE ce."expiryId"=d.id AND e.status='ACTIVE'),'[]'::jsonb)) ORDER BY d."createdAt" DESC,d.id),'[]'::jsonb) INTO doc_rows
 FROM (SELECT * FROM scc."VehicleDocumentExpiry" WHERE "vehicleId"=p_vehicle AND "periodId"=pid AND status='ACTIVE' ORDER BY "createdAt" DESC,id LIMIT 200) d LEFT JOIN scc."VehicleTaxRecord" t ON t."expiryId"=d.id LEFT JOIN scc."VehicleInsurancePolicy" i ON i."expiryId"=d.id LEFT JOIN scc."VehicleInspectionRecord" x ON x."expiryId"=d.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('work',s."workType",'endsOn',w."endsOn",'startsOn',w."startsOn",'terms',w.terms,'line',l.description) ORDER BY w."endsOn" NULLS LAST),'[]'::jsonb) INTO warranty_rows FROM scc."Warranty" w LEFT JOIN scc."ServiceLine" l ON l.id=w."serviceLineId" JOIN scc."ServiceRecord" s ON s.id=coalesce(w."serviceRecordId",l."serviceRecordId") WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE';
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'category',e.code,'name',e.name,'amount',e.amount::text,'paidOn',(e."occurredAt" AT TIME ZONE 'Asia/Bangkok')::date,'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible FROM (SELECT ex.*,c.code,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'variantKnown',variant_id IS NOT NULL,'items',items,'documents',doc_rows,'warranties',warranty_rows,'eligible',eligible,'replayed',replayed);
END $fn$;
