-- Explicit organization write grant only; reuse canonical A16/M56 writers.
BEGIN;
ALTER TABLE scc."VehicleDocumentExpiry" ADD COLUMN "providerOrganizationGrantId" uuid REFERENCES scc."ProviderOrganizationGrant"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."VehicleDocumentExpiry" ADD CONSTRAINT provider_expiry_single_scope CHECK ("providerLinkId" IS NULL OR "providerOrganizationGrantId" IS NULL);
CREATE OR REPLACE FUNCTION scc.a16_write_scope(p_user uuid,p_vehicle uuid,p_link uuid,p_category scc."ProviderReadCategory")
RETURNS TABLE(garage_id uuid,period_id uuid,started_at timestamptz,location_id uuid,provider_name text)
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $scope$
BEGIN
 PERFORM 1 FROM scc."FleetOrganization" f JOIN scc."Vehicle" cv ON cv."garageId"=f."garageId" WHERE cv.id=p_vehicle FOR UPDATE OF f;
 RETURN QUERY SELECT v."garageId",op.id,op."startedAt",sl.id,sp.name
 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE' AND ou."authSubject" IS NOT NULL
 JOIN scc."ProviderVehicleLink" l ON l.id=p_link AND l."vehicleId"=v.id AND l."periodId"=op.id AND l.status='ACTIVE' AND l."revokedAt" IS NULL AND p_category=ANY(l."writeCategories") AND p_category=ANY(l."readCategories")
 JOIN scc."ServiceProvider" sp ON sp.id=l."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED'
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND pg."createdById"=p_user
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=p_user AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN LATERAL (SELECT s.id FROM scc."ServiceLocation" s WHERE s."providerId"=sp.id AND s.status<>'RETIRED' ORDER BY s.id LIMIT 1) sl ON true
 WHERE v.id=p_vehicle AND v.status='ACTIVE' FOR UPDATE OF v FOR SHARE OF op,l,ou,og,sp,pg,pm;
 IF FOUND THEN RETURN; END IF;
 -- Only the separate organization-grant command may reach this branch; never use it when a per-car link ID exists.
 IF EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE id=p_link) THEN RETURN; END IF;
 RETURN QUERY SELECT v."garageId",op.id,op."startedAt",sl.id,sp.name
 FROM scc."ProviderOrganizationGrant" grant_row JOIN scc."FleetOrganization" f ON f.id=grant_row."organizationId" AND f.status='ACTIVE'
 JOIN scc."Garage" og ON og.id=f."garageId" AND og.kind='ORGANIZATION' AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."Vehicle" v ON v."garageId"=og.id AND v.id=p_vehicle AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=og.id AND op."endedAt" IS NULL
 JOIN scc."ServiceProvider" sp ON sp.id=grant_row."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED'
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' AND pg."createdById"=p_user
 JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=p_user AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL
 JOIN LATERAL (SELECT s.id FROM scc."ServiceLocation" s WHERE s."providerId"=sp.id AND s.status<>'RETIRED' ORDER BY s.id LIMIT 1) sl ON true
 WHERE grant_row.id=p_link AND grant_row.status='ACTIVE' AND grant_row."revokedAt" IS NULL AND p_category=ANY(grant_row."writeCategories") AND p_category=ANY(grant_row."readCategories")
 FOR UPDATE OF v FOR SHARE OF grant_row,f,op,og,sp,pg,pm;
END $scope$;
CREATE OR REPLACE FUNCTION scc.a16_services_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE fleet_use uuid; driver_assignment uuid; assignment_end timestamptz; provider_location uuid; provider_name text; scope_role text:='OWNER'; u uuid;g uuid;pid uuid;started timestamptz;op text;event_id uuid;when_at timestamptz;idem text;work_text text;shop text;summary_text text;payment_state text;odo uuid;odoprobe jsonb;old_service scc."ServiceRecord"%ROWTYPE;replayed boolean:=false;
 line jsonb;payment jsonb;warranty jsonb;tasks jsonb;lines jsonb;payments jsonb;warranties jsonb;line_id uuid;expense_id uuid;cat uuid;amount numeric;paid_at timestamptz;qty numeric;unit_cost numeric;task_code text;task_id uuid;target_line uuid;starts date;ends date;old_exp scc."Expense"%ROWTYPE;entries jsonb;eligible jsonb;task_list jsonb; next_intervals jsonb; next_km integer;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
 time_pattern constant text:='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_link IS NOT NULL AND p_payload ? 'fleetUseId' THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_link IS NOT NULL THEN
  SELECT s.garage_id,s.period_id,s.started_at,s.location_id,s.provider_name INTO g,pid,started,provider_location,provider_name FROM scc.a16_write_scope(u,p_vehicle,p_link,'SERVICE') s;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
  scope_role:='PROVIDER';
 ELSE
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
 END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF scope_role='PROVIDER' THEN
  IF p_payload->>'action' IS DISTINCT FROM 'record' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(ARRAY['action','requestId','performedAt','workType','lines','tasks'])) THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF jsonb_typeof(coalesce(p_payload->'lines','[]'::jsonb))<>'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p_payload->'lines','[]'::jsonb)) j WHERE jsonb_typeof(j)<>'object' OR j ? 'unitCost') THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 IF scope_role='VIEWER' AND p_payload->>'action' IS DISTINCT FROM 'list' THEN RETURN jsonb_build_object('status','denied'); END IF;

 op:=p_payload->>'action';
 IF scope_role='DRIVER' AND op NOT IN ('record','eligiblePayments') THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- A driver may select only their own unlinked repair payments in this live assignment.
 IF op='eligiblePayments' THEN
  IF scope_role<>'DRIVER' OR p_payload IS DISTINCT FROM '{"action":"eligiblePayments"}'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt") ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
  FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId"
   WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex."driverAssignmentId"=driver_assignment AND ex."occurredAt">=started AND (assignment_end IS NULL OR ex."occurredAt"<assignment_end)
   AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR')
   ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries','[]'::jsonb,'eligible',eligible,'tasks','[]'::jsonb,'historyLimit',0);
 END IF;
 IF scope_role LIKE 'FLEET_%' AND NOT (scope_role='FLEET_OWNER' AND op IN ('list','record') OR scope_role='FLEET_FLEET_MANAGER' AND op='record') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF fleet_use IS NOT NULL AND op='list' AND NOT EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x.id=fleet_use AND x."ownerUserId"=u) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF scope_role='FLEET_FLEET_MANAGER' AND (coalesce(p_payload->'payments','[]'::jsonb)<>'[]'::jsonb OR p_payload ? 'noPayment' OR p_payload ? 'warranties') THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF scope_role NOT IN ('OWNER','FLEET_OWNER') AND op='record' AND coalesce(p_payload->'warranties','[]'::jsonb)<>'[]'::jsonb THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF op IS NULL OR op NOT IN ('list','record') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','performedAt','workType','provider','summary','odometerKm','lines','payments','warranties','tasks','noPayment','nextIntervalsKm','customIntervalKm'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='record' THEN
  IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('lines','payments','warranties','tasks','nextIntervalsKm') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'performedAt','')!~time_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  work_text:=nullif(btrim(p_payload->>'workType'),'');shop:=CASE WHEN p_link IS NOT NULL THEN provider_name ELSE nullif(btrim(p_payload->>'provider'),'') END;summary_text:=nullif(btrim(p_payload->>'summary'),'');
  IF work_text IS NULL OR length(work_text)>240 OR length(shop)>240 THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN when_at:=(p_payload->>'performedAt')::timestamptz;EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid');END;
  IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF (scope_role='DRIVER' OR scope_role LIKE 'FLEET_%') AND (when_at<started OR (assignment_end IS NOT NULL AND when_at>=assignment_end)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lines:=coalesce(p_payload->'lines','[]'::jsonb);payments:=coalesce(p_payload->'payments','[]'::jsonb);warranties:=coalesce(p_payload->'warranties','[]'::jsonb);tasks:=coalesce(p_payload->'tasks','[]'::jsonb);
  IF jsonb_typeof(lines)<>'array' OR jsonb_typeof(payments)<>'array' OR jsonb_typeof(warranties)<>'array' OR jsonb_typeof(tasks)<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(lines)>30 OR jsonb_array_length(payments)>10 OR jsonb_array_length(warranties)>10 OR jsonb_array_length(tasks)>6 THEN RETURN jsonb_build_object('status','invalid');END IF;
  next_intervals:=p_payload->'nextIntervalsKm';
  -- Missing key is the pre-release client/provider contract, not an invented interval.
  IF next_intervals IS NOT NULL THEN
   IF jsonb_typeof(next_intervals) IS DISTINCT FROM 'object' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF EXISTS(SELECT 1 FROM jsonb_each(next_intervals) z WHERE NOT(tasks ? z.key) OR jsonb_typeof(z.value)<>'string' OR (z.value#>>'{}')!~'^[1-9][0-9]{0,6}$')
    OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(tasks) k WHERE k NOT IN ('BRAKE_SERVICE','BATTERY_REPLACEMENT') AND NOT(next_intervals ? k))
    OR (next_intervals<>'{}'::jsonb AND coalesce(p_payload->>'odometerKm','')!~'^[0-9]{1,9}$')
   THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF p_payload ? 'customIntervalKm' AND (coalesce(p_payload->>'customIntervalKm','')!~'^[1-9][0-9]{0,6}$'
    OR coalesce(p_payload->>'odometerKm','')!~'^[0-9]{1,9}$')
  THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF coalesce(p_payload->>'noPayment','false') NOT IN ('true','false') OR (p_payload->>'noPayment'='true' AND jsonb_array_length(payments)>0) THEN RETURN jsonb_build_object('status','invalid');END IF;
  payment_state:=CASE WHEN jsonb_array_length(payments)>0 THEN 'RECORDED' WHEN p_payload->>'noPayment'='true' THEN 'NONE' ELSE 'UNKNOWN' END;
  idem:='a05:'||event_id::text||':'||CASE WHEN p_link IS NOT NULL THEN p_link::text||':' ELSE '' END||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO old_service FROM scc."ServiceRecord" WHERE id=event_id;
  IF FOUND THEN
   IF old_service."vehicleId"<>p_vehicle OR old_service."periodId"<>pid OR old_service."recordedById"<>u OR old_service."driverAssignmentId" IS DISTINCT FROM driver_assignment OR old_service."idempotencyKey" IS DISTINCT FROM idem OR old_service.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid');END IF;
   replayed:=true;
  ELSE
   -- The subtransaction rolls back every service/line/payment/odometer effect on any invalid child.
   BEGIN
    IF p_payload->>'odometerKm' IS NOT NULL THEN
     IF p_payload->>'odometerKm'!~'^[0-9]{1,9}$' THEN RAISE EXCEPTION 'invalid odometer' USING ERRCODE='22023';END IF;
     odo:=md5('a05:odometer:'||event_id::text)::uuid;
     odoprobe:=scc.personal_usage(p_subject,p_session,p_vehicle,jsonb_build_object('action','odometer','requestId',odo::text,'occurredAt',p_payload->>'performedAt','odometerKm',p_payload->>'odometerKm')||CASE WHEN fleet_use IS NOT NULL THEN jsonb_build_object('fleetUseId',fleet_use) ELSE '{}'::jsonb END);
     IF odoprobe->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odometer denied' USING ERRCODE='22023';END IF;
    END IF;
    INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","providerSnapshot","providerLocationId","paymentState",summary,"odometerRecordId","recordedById","idempotencyKey","updatedAt","driverAssignmentId","customIntervalKm")
    VALUES(event_id,p_vehicle,pid,when_at,work_text,shop,provider_location,payment_state,summary_text,odo,u,idem,statement_timestamp(),driver_assignment,(p_payload->>'customIntervalKm')::int);
    FOR line IN SELECT value FROM jsonb_array_elements(lines) LOOP
     IF jsonb_typeof(line)<>'object' THEN RAISE EXCEPTION 'line shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(line) j WHERE j.key<>ALL(ARRAY['id','type','description','brand','code','quantity','unitCost']) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>240 OR (j.value#>>'{}')~'[[:cntrl:]]') OR coalesce(line->>'id','')!~*uuid_pattern OR coalesce(line->>'type','') NOT IN ('PART','LABOR','OTHER') OR nullif(btrim(line->>'description'),'') IS NULL THEN RAISE EXCEPTION 'invalid line' USING ERRCODE='22023';END IF;
     line_id:=(line->>'id')::uuid;qty:=NULL;unit_cost:=NULL;
     IF line->>'quantity' IS NOT NULL THEN
      IF line->>'quantity'!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
      qty:=(line->>'quantity')::numeric;IF qty<=0 THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
     END IF;
     IF line->>'unitCost' IS NOT NULL AND scope_role='FLEET_FLEET_MANAGER' THEN RAISE EXCEPTION 'manager financial write denied' USING ERRCODE='22023';END IF;
     IF line->>'unitCost' IS NOT NULL THEN
      IF line->>'unitCost'!~'^[0-9]{1,16}([.][0-9]{1,2})?$' THEN RAISE EXCEPTION 'invalid cost' USING ERRCODE='22023';END IF;
      unit_cost:=(line->>'unitCost')::numeric;
     END IF;
     INSERT INTO scc."ServiceLine"(id,"serviceRecordId","lineType",description,"brandSnapshot","codeSnapshot",quantity,"unitCost",currency,"updatedAt")
     VALUES(line_id,event_id,(line->>'type')::scc."ServiceLineType",btrim(line->>'description'),nullif(btrim(line->>'brand'),''),nullif(btrim(line->>'code'),''),qty,unit_cost,CASE WHEN unit_cost IS NOT NULL THEN 'THB' ELSE NULL END,statement_timestamp());
    END LOOP;
    FOR payment IN SELECT value FROM jsonb_array_elements(payments) LOOP
     IF jsonb_typeof(payment)<>'object' THEN RAISE EXCEPTION 'payment shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(payment) j WHERE j.key<>ALL(ARRAY['id','mode','amount','category','paidAt']) OR jsonb_typeof(j.value) NOT IN ('string','null')) OR coalesce(payment->>'id','')!~*uuid_pattern THEN RAISE EXCEPTION 'invalid payment' USING ERRCODE='22023';END IF;
     expense_id:=(payment->>'id')::uuid;
     IF payment->>'mode'='existing' THEN
      IF payment ? 'amount' OR payment ? 'category' OR payment ? 'paidAt' THEN RAISE EXCEPTION 'existing payment cannot be modified' USING ERRCODE='22023';END IF;
      SELECT e.* INTO old_exp FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
      WHERE e.id=expense_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND (scope_role<>'DRIVER' OR (e."driverAssignmentId"=driver_assignment AND e."occurredAt">=started AND (assignment_end IS NULL OR e."occurredAt"<assignment_end))) AND e.kind='GENERAL' AND e.status='ACTIVE' AND e.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') FOR UPDATE OF e;
      IF NOT FOUND THEN RAISE EXCEPTION 'payment ineligible' USING ERRCODE='22023';END IF;
      -- Explicit selection only. Retain identity, date, category, money and original provenance.
      UPDATE scc."Expense" SET kind='SERVICE',"updatedAt"=statement_timestamp() WHERE id=expense_id;
     ELSIF payment->>'mode'='new' THEN
      IF coalesce(payment->>'amount','')!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR coalesce(payment->>'category','') NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR') OR coalesce(payment->>'paidAt','')!~time_pattern THEN RAISE EXCEPTION 'invalid new payment' USING ERRCODE='22023';END IF;
      amount:=(payment->>'amount')::numeric;paid_at:=(payment->>'paidAt')::timestamptz;
      IF amount<=0 OR paid_at>statement_timestamp()+interval '1 minute' OR paid_at<'1900-01-01'::timestamptz OR (paid_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid payment date or amount' USING ERRCODE='22023';END IF;
      IF (scope_role='DRIVER' OR scope_role LIKE 'FLEET_%') AND (paid_at<started OR (assignment_end IS NOT NULL AND paid_at>=assignment_end)) THEN RAISE EXCEPTION 'payment outside assignment' USING ERRCODE='22023';END IF;
      SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=payment->>'category' AND status='ACTIVE';
      IF NOT FOUND THEN RAISE EXCEPTION 'category missing' USING ERRCODE='22023';END IF;
      INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt","driverAssignmentId")
      VALUES(expense_id,p_vehicle,pid,cat,paid_at,amount,'THB','SERVICE',work_text,u,'a05:payment:'||expense_id::text,statement_timestamp(),driver_assignment);
     ELSE RAISE EXCEPTION 'invalid payment mode' USING ERRCODE='22023';END IF;
     INSERT INTO scc."ServiceExpenseLink"(id,"vehicleId","periodId","serviceRecordId","expenseId","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,event_id,expense_id,statement_timestamp());
    END LOOP;
    FOR warranty IN SELECT value FROM jsonb_array_elements(warranties) LOOP
     IF jsonb_typeof(warranty)<>'object' THEN RAISE EXCEPTION 'warranty shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(warranty) j WHERE j.key<>ALL(ARRAY['lineId','startsOn','endsOn','terms','providerRef']) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]') THEN RAISE EXCEPTION 'invalid warranty' USING ERRCODE='22023';END IF;
     target_line:=NULL;starts:=NULL;ends:=NULL;
     IF warranty->>'lineId' IS NOT NULL THEN
      IF warranty->>'lineId'!~*uuid_pattern THEN RAISE EXCEPTION 'invalid warranty target' USING ERRCODE='22023';END IF;
      target_line:=(warranty->>'lineId')::uuid;
      IF NOT EXISTS(SELECT 1 FROM scc."ServiceLine" WHERE id=target_line AND "serviceRecordId"=event_id) THEN RAISE EXCEPTION 'foreign line' USING ERRCODE='22023';END IF;
     END IF;
     IF warranty->>'startsOn' IS NOT NULL THEN IF warranty->>'startsOn'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'invalid start' USING ERRCODE='22023';END IF;starts:=(warranty->>'startsOn')::date;END IF;
     IF warranty->>'endsOn' IS NOT NULL THEN IF warranty->>'endsOn'!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'invalid end' USING ERRCODE='22023';END IF;ends:=(warranty->>'endsOn')::date;END IF;
     IF starts>ends OR (starts IS NULL AND ends IS NULL AND nullif(btrim(warranty->>'terms'),'') IS NULL AND nullif(btrim(warranty->>'providerRef'),'') IS NULL) THEN RAISE EXCEPTION 'invalid warranty facts' USING ERRCODE='22023';END IF;
     INSERT INTO scc."Warranty"(id,"serviceRecordId","serviceLineId","startsOn","endsOn",terms,"providerRef","updatedAt")
     VALUES(gen_random_uuid(),CASE WHEN target_line IS NULL THEN event_id ELSE NULL END,target_line,starts,ends,nullif(btrim(warranty->>'terms'),''),nullif(btrim(warranty->>'providerRef'),''),statement_timestamp());
    END LOOP;
    FOR task_code IN SELECT value #>> '{}' FROM jsonb_array_elements(tasks) LOOP
     SELECT id INTO task_id FROM scc."MaintenanceTask" WHERE code=task_code AND status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','TIRE_REPLACEMENT','TIMING_BELT','FUEL_FILTER','CABIN_FILTER','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','TRANSFER_CASE_FLUID','COOLANT','BRAKE_FLUID','SPARK_PLUGS','DRIVE_BELT','BRAKE_SERVICE','BATTERY_REPLACEMENT');
     IF NOT FOUND THEN RAISE EXCEPTION 'unknown task' USING ERRCODE='22023';END IF;
     next_km:=(next_intervals->>task_code)::int;
     INSERT INTO scc."ServiceTaskCompletion"(id,"serviceRecordId","taskId","nextIntervalKm","updatedAt")
      VALUES(gen_random_uuid(),event_id,task_id,next_km,statement_timestamp());
    END LOOP;
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 END IF;
 IF scope_role IN ('DRIVER','FLEET_FLEET_MANAGER') OR (fleet_use IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."FleetVehicleUse" x WHERE x.id=fleet_use AND x."ownerUserId"=u)) THEN
  RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'recordId',event_id,'entries','[]'::jsonb,'eligible','[]'::jsonb,'tasks','[]'::jsonb,'replayed',replayed,'historyLimit',0);
 END IF;
 IF p_link IS NOT NULL THEN
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_SERVICE','ServiceRecord',event_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object(CASE WHEN NOT EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE id=p_link) AND EXISTS(SELECT 1 FROM scc."ProviderOrganizationGrant" WHERE id=p_link) THEN 'organizationGrantId' ELSE 'linkId' END,p_link)); END IF;
  RETURN jsonb_build_object('status','ready','recordId',event_id,'replayed',replayed);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'performedAt',s."performedAt",'workType',s."workType",'provider',s."providerSnapshot",'paymentState',s."paymentState",'summary',s.summary,
 'odometerKm',(SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o.id=s."odometerRecordId" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'),
 'lines',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id,'type',l."lineType",'description',l.description,'brand',l."brandSnapshot",'code',l."codeSnapshot",'quantity',l.quantity::text,'unitCost',l."unitCost"::text) ORDER BY l."createdAt",l.id) FROM scc."ServiceLine" l WHERE l."serviceRecordId"=s.id),'[]'::jsonb),
 'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'currency',e.currency,'paidAt',e."occurredAt",'category',c.name) ORDER BY e."occurredAt",e.id) FROM scc."ServiceExpenseLink" x JOIN scc."Expense" e ON e.id=x."expenseId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE x."serviceRecordId"=s.id AND e.status='ACTIVE'),'[]'::jsonb),
 'warranties',CASE WHEN scope_role NOT IN ('OWNER','FLEET_OWNER') THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'lineId',w."serviceLineId",'startsOn',w."startsOn",'endsOn',w."endsOn",'terms',w.terms,'providerRef',w."providerRef") ORDER BY w.id) FROM scc."Warranty" w WHERE w."serviceRecordId"=s.id OR EXISTS(SELECT 1 FROM scc."ServiceLine" l WHERE l.id=w."serviceLineId" AND l."serviceRecordId"=s.id)),'[]'::jsonb) END,
 'customIntervalKm',s."customIntervalKm",
 'nextIntervals',coalesce((SELECT jsonb_agg(jsonb_build_object('code',t.code,'name',t.name,'intervalKm',x."nextIntervalKm",
  'dueKm',(SELECT o."valueKm"+x."nextIntervalKm" FROM scc."OdometerRecord" o WHERE o.id=s."odometerRecordId" AND o."verificationStatus"<>'REJECTED'
  AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED'))) ORDER BY t.code)
  FROM scc."ServiceTaskCompletion" x JOIN scc."MaintenanceTask" t ON t.id=x."taskId" WHERE x."serviceRecordId"=s.id AND x."nextIntervalKm" IS NOT NULL),'[]'::jsonb),
 'tasks',coalesce((SELECT jsonb_agg(t.name ORDER BY t.code) FROM scc."ServiceTaskCompletion" x JOIN scc."MaintenanceTask" t ON t.id=x."taskId" WHERE x."serviceRecordId"=s.id),'[]'::jsonb)) ORDER BY s."performedAt" DESC,s.id DESC),'[]'::jsonb)
 INTO entries FROM (SELECT sr.* FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=p_vehicle AND sr."periodId"=pid  AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id DESC LIMIT 100) s;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt",'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
 FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO task_list FROM scc."MaintenanceTask" WHERE status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','TIRE_REPLACEMENT','TIMING_BELT','FUEL_FILTER','CABIN_FILTER','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','TRANSFER_CASE_FLUID','COOLANT','BRAKE_FLUID','SPARK_PLUGS','DRIVE_BELT','BRAKE_SERVICE','BATTERY_REPLACEMENT');
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries',entries,'eligible',eligible,'tasks',task_list,'replayed',replayed,'historyLimit',100);
END $fn$;
CREATE OR REPLACE FUNCTION scc.a16_maintenance_core(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb,p_link uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE org_grant boolean:=false; fleet_use uuid; provider_location uuid; provider_name text; scope_role text:='OWNER';u uuid;g uuid;pid uuid;started timestamptz;op text;today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 variant_id uuid;task_row scc."MaintenanceTask"%ROWTYPE;rule_row scc."MaintenanceRule"%ROWTYPE;rule_count int;last_service scc."ServiceRecord"%ROWTYPE;anchor_odo scc."OdometerRecord"%ROWTYPE;latest_odo scc."OdometerRecord"%ROWTYPE;safe_km int;anchor_km int;assessment jsonb;items jsonb:='[]'::jsonb;reason text;doc_id uuid;old_doc scc."VehicleDocumentExpiry"%ROWTYPE;prev uuid;doc_type scc."VehicleComplianceType";expiry date;effective date;event_date date;note_text text;provider text;plan text;tax_year int;outcome scc."VehicleInspectionOutcome";payment_id uuid;category_id uuid;payment_amount numeric;amount_text text;payment_time timestamptz;category_code text;existing_payment scc."Expense"%ROWTYPE;insured numeric;deductible_value numeric;eligible jsonb;doc_rows jsonb;warranty_rows jsonb;payload_hash text;old_hash text;replayed boolean:=false; odo_km int; odo_at timestamptz; odo_id uuid;
 personal scc."VehicleMaintenanceSchedule"%ROWTYPE;target_task uuid;expected_revision int;plan_req uuid;plan_km int;plan_month int;next_km int;next_date date;plan_hash text;personal_mode text;plan_trigger scc."MaintenanceTrigger";current_actual int;plan_state text;plan_missing boolean; event_interval int; other_cycle record;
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
  org_grant:=NOT EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE id=p_link) AND EXISTS(SELECT 1 FROM scc."ProviderOrganizationGrant" WHERE id=p_link AND status='ACTIVE');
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
    IF p_link IS NOT NULL AND ((prev IS NULL AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.type=doc_type AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id))) OR (prev IS NOT NULL AND NOT org_grant AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" d WHERE d.id=prev AND d."providerLinkId"=p_link))) THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF p_payload->>'taxYear' IS NOT NULL THEN IF doc_type<>'ROAD_TAX' OR p_payload->>'taxYear'!~'^[0-9]{4}$' THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;tax_year:=(p_payload->>'taxYear')::int;IF tax_year NOT BETWEEN 1900 AND 2200 THEN RAISE EXCEPTION 'invalid tax year' USING ERRCODE='22023';END IF;END IF;
    IF p_payload->>'outcome' IS NOT NULL THEN IF doc_type<>'INSPECTION' OR p_payload->>'outcome' NOT IN ('UNKNOWN','PASSED','FAILED') THEN RAISE EXCEPTION 'invalid outcome' USING ERRCODE='22023';END IF;outcome:=(p_payload->>'outcome')::scc."VehicleInspectionOutcome";END IF;
    IF plan IS NOT NULL AND doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') THEN RAISE EXCEPTION 'invalid plan' USING ERRCODE='22023';END IF;
    IF event_date IS NOT NULL AND doc_type NOT IN ('ROAD_TAX','INSPECTION') THEN RAISE EXCEPTION 'invalid event date' USING ERRCODE='22023';END IF;
    IF doc_type NOT IN ('COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE') AND (p_payload->>'insuredAmount' IS NOT NULL OR p_payload->>'deductible' IS NOT NULL OR p_payload->>'coverageNotes' IS NOT NULL) THEN RAISE EXCEPTION 'insurance details not applicable' USING ERRCODE='22023';END IF;
    IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key IN ('insuredAmount','deductible') AND j.value<>'null'::jsonb AND (j.value#>>'{}')!~'^[0-9]{1,16}([.][0-9]{1,2})?$') THEN RAISE EXCEPTION 'invalid coverage amount' USING ERRCODE='22023';END IF;
    insured:=(p_payload->>'insuredAmount')::numeric;deductible_value:=(p_payload->>'deductible')::numeric;
    INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","effectiveFrom","recordedById","supersedesId",note,"requestDigest","providerLinkId","providerOrganizationGrantId","updatedAt") VALUES(doc_id,p_vehicle,pid,doc_type,expiry,effective,u,prev,note_text,payload_hash,CASE WHEN NOT org_grant THEN p_link END,CASE WHEN org_grant THEN p_link END,statement_timestamp());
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
  IF NOT replayed THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt","safeMetadata") VALUES(gen_random_uuid(),u,'A16_COMPLIANCE','VehicleDocumentExpiry',doc_id::text,statement_timestamp(),statement_timestamp(),jsonb_build_object(CASE WHEN org_grant THEN 'organizationGrantId' ELSE 'linkId' END,p_link)); END IF;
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
  SELECT c."nextIntervalKm" INTO event_interval FROM scc."ServiceTaskCompletion" c
   WHERE c."serviceRecordId"=last_service.id AND c."taskId"=task_row.id;
  IF last_service.id IS NULL AND task_row.code NOT IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT') AND personal_mode='NONE' AND rule_count=0 THEN CONTINUE; END IF;
  IF last_service."odometerRecordId" IS NOT NULL THEN
   SELECT o.* INTO anchor_odo FROM scc."OdometerRecord" o WHERE o.id=last_service."odometerRecordId" AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt"=last_service."performedAt" AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED');
   IF anchor_odo.id IS NOT NULL AND latest_odo.id IS NOT NULL AND latest_odo."occurredAt">=anchor_odo."occurredAt" AND NOT EXISTS(
     SELECT 1 FROM (SELECT o."valueKm",o."resetReason",lag(o."valueKm") OVER(ORDER BY o."occurredAt",o.id) prior_km,lag(o."occurredAt") OVER(ORDER BY o."occurredAt",o.id) prior_time,o."occurredAt" FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt" BETWEEN anchor_odo."occurredAt" AND latest_odo."occurredAt" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED')) z WHERE z."resetReason" IS NOT NULL OR z."valueKm"<z.prior_km OR (z."occurredAt"=z.prior_time AND z."valueKm"<>z.prior_km)) THEN anchor_km:=anchor_odo."valueKm";safe_km:=latest_odo."valueKm";END IF;
  END IF;
  assessment:=scc.maintenance_assess(rule_row."triggerType",(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,rule_row."kmInterval",rule_row."monthInterval",today);
  reason:=CASE WHEN variant_id IS NULL THEN 'VARIANT_UNKNOWN' WHEN rule_count=0 THEN 'NO_VERIFIED_RULE' WHEN rule_count>1 THEN 'AMBIGUOUS_RULE' WHEN rule_row."triggerType"='CONDITION' THEN 'CONDITION_CHECK' WHEN last_service.id IS NULL THEN 'NO_CONFIRMED_COMPLETION' WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'EVIDENCE_BASED' END;
  IF event_interval IS NOT NULL THEN
   assessment:=scc.maintenance_assess('DISTANCE',(last_service."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,event_interval,NULL,today);
   reason:=CASE WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'SERVICE_INTERVAL' END;
  ELSIF personal_mode='INTERVAL' THEN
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
  INSERT INTO scc."VehicleMaintenanceSchedule"(id,"vehicleId","periodId","taskId","ruleId","lastServiceRecordId","lastOdometerRecordId","dueDate","dueKm",state,"calculationVersion","computedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,pid,task_row.id,CASE WHEN personal_mode='NONE' AND event_interval IS NULL THEN rule_row.id ELSE NULL END,CASE WHEN personal_mode='TARGET' AND event_interval IS NULL THEN NULL ELSE last_service.id END,CASE WHEN safe_km IS NOT NULL THEN latest_odo.id ELSE NULL END,(assessment->>'dueDate')::date,(assessment->>'dueKm')::int,(assessment->>'state')::scc."MaintenanceState",'a06-v2',statement_timestamp(),statement_timestamp())
  ON CONFLICT("vehicleId","periodId","taskId") DO UPDATE SET "ruleId"=excluded."ruleId","lastServiceRecordId"=excluded."lastServiceRecordId","lastOdometerRecordId"=excluded."lastOdometerRecordId","dueDate"=excluded."dueDate","dueKm"=excluded."dueKm",state=excluded.state,"calculationVersion"=excluded."calculationVersion","computedAt"=excluded."computedAt","updatedAt"=excluded."updatedAt";
  END IF;
  items:=items||jsonb_build_array(assessment||jsonb_build_object('code',task_row.code,'name',task_row.name,'reason',reason,'lastServiceAt',last_service."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" ELSE NULL END,'serviceIntervalKm',event_interval,'planMode',personal_mode,'planRevision',coalesce(personal."personalPlanRevision",0),'personalKmInterval',personal."personalKmInterval",'personalMonthInterval',personal."personalMonthInterval",'personalNextKm',personal."personalNextKm",'personalNextDate',personal."personalNextDate",'ruleRevision',rule_row.revision,'trigger',rule_row."triggerType",'conditionNotes',rule_row."conditionNotes",'evidence',(SELECT jsonb_build_object('title',e.title,'publisher',e.publisher,'reference',e.reference,'version',e.version) FROM scc."EvidenceSource" e WHERE e.id=rule_row."evidenceId")));
 END LOOP;
 -- A custom work label is scoped to the same vehicle and ownership period.
 FOR other_cycle IN
  SELECT DISTINCT ON (lower(regexp_replace(btrim(s."workType"),'[[:space:]]+',' ','g'))) s.*
  FROM scc."ServiceRecord" s WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE'
   AND s."customIntervalKm" IS NOT NULL AND s."performedAt"<=statement_timestamp()
  ORDER BY lower(regexp_replace(btrim(s."workType"),'[[:space:]]+',' ','g')),s."performedAt" DESC,s."createdAt" DESC,s.id DESC
 LOOP
  anchor_km:=NULL;safe_km:=NULL;
  SELECT o.* INTO anchor_odo FROM scc."OdometerRecord" o WHERE o.id=other_cycle."odometerRecordId" AND o."vehicleId"=p_vehicle AND o."periodId"=pid
   AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND o."occurredAt"=other_cycle."performedAt"
   AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED');
  IF anchor_odo.id IS NOT NULL AND latest_odo.id IS NOT NULL AND latest_odo."occurredAt">=anchor_odo."occurredAt" AND NOT EXISTS(
   SELECT 1 FROM (SELECT o."valueKm",o."resetReason",o."occurredAt",
    lag(o."valueKm") OVER(ORDER BY o."occurredAt",o.id) prior_km,lag(o."occurredAt") OVER(ORDER BY o."occurredAt",o.id) prior_time
    FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt" BETWEEN anchor_odo."occurredAt" AND latest_odo."occurredAt"
     AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."verificationStatus"<>'REJECTED')) z
   WHERE z."resetReason" IS NOT NULL OR z."valueKm"<z.prior_km OR (z."occurredAt"=z.prior_time AND z."valueKm"<>z.prior_km))
  THEN anchor_km:=anchor_odo."valueKm";safe_km:=latest_odo."valueKm";END IF;
  assessment:=scc.maintenance_assess('DISTANCE',(other_cycle."performedAt" AT TIME ZONE 'Asia/Bangkok')::date,anchor_km,safe_km,other_cycle."customIntervalKm",NULL,today);
  items:=items||jsonb_build_array(assessment||jsonb_build_object('code','CUSTOM:'||md5(lower(regexp_replace(btrim(other_cycle."workType"),'[[:space:]]+',' ','g'))),
    'name',other_cycle."workType",'reason',CASE WHEN assessment->>'state'='UNKNOWN' THEN 'INSUFFICIENT_ACTUAL_MILEAGE' ELSE 'SERVICE_INTERVAL' END,
    'lastServiceAt',other_cycle."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" END,'serviceIntervalKm',other_cycle."customIntervalKm"));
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
CREATE FUNCTION scc.provider_org_vehicle(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; gid uuid; vid uuid; pr uuid; pid uuid; act text; reads scc."ProviderReadCategory"[]; writes scc."ProviderReadCategory"[]; facts jsonb; history jsonb; title text; owner_name text; direct_id uuid; pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' OR coalesce(p->>'grantId','')!~pat OR coalesce(p->>'vehicleId','')!~pat OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','grantId','vehicleId','details')) THEN RETURN '{"status":"invalid"}'; END IF;
 gid:=(p->>'grantId')::uuid;vid:=(p->>'vehicleId')::uuid;act:=p->>'action';
 IF act NOT IN ('orgDetail','orgService','orgCompliance') THEN RETURN '{"status":"invalid"}';END IF;
 SELECT g."providerId",op.id,g."readCategories",g."writeCategories",coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel",v."modelYear"::text),'')),f."displayName" INTO pr,pid,reads,writes,title,owner_name
 FROM scc."ProviderOrganizationGrant" g JOIN scc."FleetOrganization" f ON f.id=g."organizationId" AND f.status='ACTIVE'
 JOIN scc."Garage" og ON og.id=f."garageId" AND og.kind='ORGANIZATION' AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."Vehicle" v ON v."garageId"=og.id AND v.id=vid AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=og.id AND op."endedAt" IS NULL
 WHERE g.id=gid AND g.status='ACTIVE' AND g."revokedAt" IS NULL AND scc.provider_org_role(u,NULL,g."providerId")='PROVIDER'
 FOR SHARE OF g,f,og,v,op;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 IF act IN ('orgService','orgCompliance') THEN
  IF jsonb_typeof(p->'details') IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" WHERE id=gid) THEN RETURN '{"status":"invalid"}';END IF;
  IF act='orgService' THEN RETURN scc.a16_services_core(p_subject,p_session,vid,p->'details',gid);
  ELSE RETURN scc.a16_maintenance_core(p_subject,p_session,vid,p->'details',gid); END IF;
 END IF;
 SELECT l.id INTO direct_id FROM scc."ProviderVehicleLink" l WHERE l."providerId"=pr AND l."vehicleId"=vid AND l."periodId"=pid AND l.status='ACTIVE' AND l."revokedAt" IS NULL;
 IF 'COMPLIANCE'=ANY(reads) THEN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'type',e.type,'expiresOn',e."expiresOn",'own',true) ORDER BY e.type,e.id),'[]'::jsonb) INTO facts
 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=vid AND e."periodId"=pid AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE');
 END IF;
 IF 'SERVICE'=ANY(reads) THEN SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'performedAt',s."performedAt",'workType',s."workType") ORDER BY s."performedAt" DESC,s.id),'[]'::jsonb) INTO history FROM (SELECT id,"performedAt","workType" FROM scc."ServiceRecord" WHERE "vehicleId"=vid AND "periodId"=pid AND status='ACTIVE' ORDER BY "performedAt" DESC,id LIMIT 10) s;END IF;
 RETURN jsonb_build_object('status','ready','detail',jsonb_build_object('id',gid,'state','ACTIVE','categories',reads,'writeCategories',writes,'basic',jsonb_build_object('nickname',title,'ownerName',owner_name),'compliance',facts,'serviceHistory',history,'directLinkId',direct_id));
END $fn$;
REVOKE ALL ON FUNCTION scc.provider_org_vehicle(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.provider_org_vehicle(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
