-- A05: service history over the existing canonical expense ledger.
BEGIN;
ALTER TABLE scc."ServiceRecord" ADD COLUMN "providerSnapshot" text;
ALTER TABLE scc."ServiceRecord" ADD COLUMN "paymentState" text NOT NULL DEFAULT 'UNKNOWN';
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT service_payment_state CHECK ("paymentState" IN ('UNKNOWN','NONE','RECORDED'));
ALTER TABLE scc."ServiceRecord" ADD CONSTRAINT service_provider_snapshot_length CHECK ("providerSnapshot" IS NULL OR length(btrim("providerSnapshot")) BETWEEN 1 AND 240);
-- Factual work classifications only. No intervals, applicability or schedule.
INSERT INTO scc."MaintenanceTask"(id,code,name,category,"updatedAt") VALUES
(gen_random_uuid(),'ENGINE_OIL','เปลี่ยนน้ำมันเครื่อง','SERVICE',statement_timestamp()),
(gen_random_uuid(),'OIL_FILTER','เปลี่ยนไส้กรองน้ำมันเครื่อง','SERVICE',statement_timestamp()),
(gen_random_uuid(),'AIR_FILTER','เปลี่ยนไส้กรองอากาศ','SERVICE',statement_timestamp()),
(gen_random_uuid(),'TIRE_ROTATION','สลับยาง','SERVICE',statement_timestamp()),
(gen_random_uuid(),'BRAKE_SERVICE','ซ่อมบำรุงเบรก','SERVICE',statement_timestamp()),
(gen_random_uuid(),'BATTERY_REPLACEMENT','เปลี่ยนแบตเตอรี่','SERVICE',statement_timestamp())
ON CONFLICT(code) DO NOTHING;
CREATE FUNCTION scc.personal_services(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;g uuid;pid uuid;started timestamptz;op text;event_id uuid;when_at timestamptz;idem text;work_text text;shop text;summary_text text;payment_state text;odo uuid;odoprobe jsonb;old_service scc."ServiceRecord"%ROWTYPE;replayed boolean:=false;
 line jsonb;payment jsonb;warranty jsonb;tasks jsonb;lines jsonb;payments jsonb;warranties jsonb;line_id uuid;expense_id uuid;cat uuid;amount numeric;paid_at timestamptz;qty numeric;unit_cost numeric;task_code text;task_id uuid;target_line uuid;starts date;ends date;old_exp scc."Expense"%ROWTYPE;entries jsonb;eligible jsonb;task_list jsonb;
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
 time_pattern constant text:='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id,opd.id,opd."startedAt" INTO g,pid,started
 FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,ve,opd;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;

 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','record') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action'] ELSE ARRAY['action','requestId','performedAt','workType','provider','summary','odometerKm','lines','payments','warranties','tasks','noPayment'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='record' THEN
  IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key NOT IN ('lines','payments','warranties','tasks') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>500 OR (j.value#>>'{}')~'[[:cntrl:]]')) OR coalesce(p_payload->>'requestId','')!~*uuid_pattern OR coalesce(p_payload->>'performedAt','')!~time_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  work_text:=nullif(btrim(p_payload->>'workType'),'');shop:=nullif(btrim(p_payload->>'provider'),'');summary_text:=nullif(btrim(p_payload->>'summary'),'');
  IF work_text IS NULL OR length(work_text)>240 OR length(shop)>240 THEN RETURN jsonb_build_object('status','invalid');END IF;
  BEGIN when_at:=(p_payload->>'performedAt')::timestamptz;EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid');END;
  IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  lines:=coalesce(p_payload->'lines','[]'::jsonb);payments:=coalesce(p_payload->'payments','[]'::jsonb);warranties:=coalesce(p_payload->'warranties','[]'::jsonb);tasks:=coalesce(p_payload->'tasks','[]'::jsonb);
  IF jsonb_typeof(lines)<>'array' OR jsonb_typeof(payments)<>'array' OR jsonb_typeof(warranties)<>'array' OR jsonb_typeof(tasks)<>'array' THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(lines)>30 OR jsonb_array_length(payments)>10 OR jsonb_array_length(warranties)>10 OR jsonb_array_length(tasks)>6 THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF coalesce(p_payload->>'noPayment','false') NOT IN ('true','false') OR (p_payload->>'noPayment'='true' AND jsonb_array_length(payments)>0) THEN RETURN jsonb_build_object('status','invalid');END IF;
  payment_state:=CASE WHEN jsonb_array_length(payments)>0 THEN 'RECORDED' WHEN p_payload->>'noPayment'='true' THEN 'NONE' ELSE 'UNKNOWN' END;
  idem:='a05:'||event_id::text||':'||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO old_service FROM scc."ServiceRecord" WHERE id=event_id;
  IF FOUND THEN
   IF old_service."vehicleId"<>p_vehicle OR old_service."periodId"<>pid OR old_service."recordedById"<>u OR old_service."idempotencyKey" IS DISTINCT FROM idem OR old_service.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid');END IF;
   replayed:=true;
  ELSE
   -- The subtransaction rolls back every service/line/payment/odometer effect on any invalid child.
   BEGIN
    IF p_payload->>'odometerKm' IS NOT NULL THEN
     IF p_payload->>'odometerKm'!~'^[0-9]{1,9}$' THEN RAISE EXCEPTION 'invalid odometer' USING ERRCODE='22023';END IF;
     odo:=md5('a05:odometer:'||event_id::text)::uuid;
     odoprobe:=scc.personal_usage(p_subject,p_session,p_vehicle,jsonb_build_object('action','odometer','requestId',odo::text,'occurredAt',p_payload->>'performedAt','odometerKm',p_payload->>'odometerKm'));
     IF odoprobe->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odometer denied' USING ERRCODE='22023';END IF;
    END IF;
    INSERT INTO scc."ServiceRecord"(id,"vehicleId","periodId","performedAt","workType","providerSnapshot","paymentState",summary,"odometerRecordId","recordedById","idempotencyKey","updatedAt")
    VALUES(event_id,p_vehicle,pid,when_at,work_text,shop,payment_state,summary_text,odo,u,idem,statement_timestamp());
    FOR line IN SELECT value FROM jsonb_array_elements(lines) LOOP
     IF jsonb_typeof(line)<>'object' THEN RAISE EXCEPTION 'line shape' USING ERRCODE='22023';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_each(line) j WHERE j.key<>ALL(ARRAY['id','type','description','brand','code','quantity','unitCost']) OR jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>240 OR (j.value#>>'{}')~'[[:cntrl:]]') OR coalesce(line->>'id','')!~*uuid_pattern OR coalesce(line->>'type','') NOT IN ('PART','LABOR','OTHER') OR nullif(btrim(line->>'description'),'') IS NULL THEN RAISE EXCEPTION 'invalid line' USING ERRCODE='22023';END IF;
     line_id:=(line->>'id')::uuid;qty:=NULL;unit_cost:=NULL;
     IF line->>'quantity' IS NOT NULL THEN
      IF line->>'quantity'!~'^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
      qty:=(line->>'quantity')::numeric;IF qty<=0 THEN RAISE EXCEPTION 'invalid quantity' USING ERRCODE='22023';END IF;
     END IF;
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
      WHERE e.id=expense_id AND e."vehicleId"=p_vehicle AND e."periodId"=pid AND e."recordedById"=u AND e.kind='GENERAL' AND e.status='ACTIVE' AND e.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') FOR UPDATE OF e;
      IF NOT FOUND THEN RAISE EXCEPTION 'payment ineligible' USING ERRCODE='22023';END IF;
      -- Explicit selection only. Retain identity, date, category, money and original provenance.
      UPDATE scc."Expense" SET kind='SERVICE',"updatedAt"=statement_timestamp() WHERE id=expense_id;
     ELSIF payment->>'mode'='new' THEN
      IF coalesce(payment->>'amount','')!~'^[0-9]{1,16}([.][0-9]{1,2})?$' OR coalesce(payment->>'category','') NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR') OR coalesce(payment->>'paidAt','')!~time_pattern THEN RAISE EXCEPTION 'invalid new payment' USING ERRCODE='22023';END IF;
      amount:=(payment->>'amount')::numeric;paid_at:=(payment->>'paidAt')::timestamptz;
      IF amount<=0 OR paid_at>statement_timestamp()+interval '1 minute' OR paid_at<'1900-01-01'::timestamptz OR (paid_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RAISE EXCEPTION 'invalid payment date or amount' USING ERRCODE='22023';END IF;
      SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=payment->>'category' AND status='ACTIVE';
      IF NOT FOUND THEN RAISE EXCEPTION 'category missing' USING ERRCODE='22023';END IF;
      INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt")
      VALUES(expense_id,p_vehicle,pid,cat,paid_at,amount,'THB','SERVICE',work_text,u,'a05:payment:'||expense_id::text,statement_timestamp());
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
     SELECT id INTO task_id FROM scc."MaintenanceTask" WHERE code=task_code AND status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT');
     IF NOT FOUND THEN RAISE EXCEPTION 'unknown task' USING ERRCODE='22023';END IF;
     INSERT INTO scc."ServiceTaskCompletion"(id,"serviceRecordId","taskId","updatedAt") VALUES(gen_random_uuid(),event_id,task_id,statement_timestamp());
    END LOOP;
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN invalid_parameter_value OR invalid_text_representation OR datetime_field_overflow OR invalid_datetime_format OR numeric_value_out_of_range OR unique_violation OR foreign_key_violation OR check_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'performedAt',s."performedAt",'workType',s."workType",'provider',s."providerSnapshot",'paymentState',s."paymentState",'summary',s.summary,
 'odometerKm',(SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o.id=s."odometerRecordId" AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED'),
 'lines',coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id,'type',l."lineType",'description',l.description,'brand',l."brandSnapshot",'code',l."codeSnapshot",'quantity',l.quantity::text,'unitCost',l."unitCost"::text) ORDER BY l."createdAt",l.id) FROM scc."ServiceLine" l WHERE l."serviceRecordId"=s.id),'[]'::jsonb),
 'payments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'currency',e.currency,'paidAt',e."occurredAt",'category',c.name) ORDER BY e."occurredAt",e.id) FROM scc."ServiceExpenseLink" x JOIN scc."Expense" e ON e.id=x."expenseId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId" WHERE x."serviceRecordId"=s.id AND e.status='ACTIVE'),'[]'::jsonb),
 'warranties',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'lineId',w."serviceLineId",'startsOn',w."startsOn",'endsOn',w."endsOn",'terms',w.terms,'providerRef',w."providerRef") ORDER BY w.id) FROM scc."Warranty" w WHERE w."serviceRecordId"=s.id OR EXISTS(SELECT 1 FROM scc."ServiceLine" l WHERE l.id=w."serviceLineId" AND l."serviceRecordId"=s.id)),'[]'::jsonb),
 'tasks',coalesce((SELECT jsonb_agg(t.name ORDER BY t.code) FROM scc."ServiceTaskCompletion" x JOIN scc."MaintenanceTask" t ON t.id=x."taskId" WHERE x."serviceRecordId"=s.id),'[]'::jsonb)) ORDER BY s."performedAt" DESC,s.id DESC),'[]'::jsonb)
 INTO entries FROM (SELECT sr.* FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=p_vehicle AND sr."periodId"=pid AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id DESC LIMIT 100) s;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'amount',e.amount::text,'category',e.name,'paidAt',e."occurredAt",'note',e.note) ORDER BY e."occurredAt" DESC,e.id),'[]'::jsonb) INTO eligible
 FROM (SELECT ex.*,c.name FROM scc."Expense" ex JOIN scc."ExpenseCategory" c ON c.id=ex."categoryId" WHERE ex."vehicleId"=p_vehicle AND ex."periodId"=pid AND ex."recordedById"=u AND ex.kind='GENERAL' AND ex.status='ACTIVE' AND ex.currency='THB' AND c.code IN ('MAINTENANCE','REPAIR_PARTS','LABOR') ORDER BY ex."occurredAt" DESC,ex.id LIMIT 100) e;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO task_list FROM scc."MaintenanceTask" WHERE status='ACTIVE' AND code IN ('ENGINE_OIL','OIL_FILTER','AIR_FILTER','TIRE_ROTATION','BRAKE_SERVICE','BATTERY_REPLACEMENT');
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'entries',entries,'eligible',eligible,'tasks',task_list,'replayed',replayed,'historyLimit',100);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_services(uuid,uuid,uuid,jsonb) TO scc_app_login;


COMMIT;
