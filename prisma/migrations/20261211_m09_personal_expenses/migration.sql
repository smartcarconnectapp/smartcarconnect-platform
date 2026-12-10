-- A04 personal cash ledger on existing canonical Expense; no new model.
BEGIN;
INSERT INTO scc."ExpenseCategory"(id,code,name,"updatedAt") VALUES
(gen_random_uuid(),'MAINTENANCE','บำรุงรักษา',statement_timestamp()),
(gen_random_uuid(),'REPAIR_PARTS','ซ่อมและอะไหล่',statement_timestamp()),
(gen_random_uuid(),'LABOR','ค่าแรง',statement_timestamp()),
(gen_random_uuid(),'TOLL','ทางด่วน',statement_timestamp()),
(gen_random_uuid(),'PARKING','จอดรถ',statement_timestamp()),
(gen_random_uuid(),'VEHICLE_TAX','ภาษีรถ',statement_timestamp()),
(gen_random_uuid(),'COMPULSORY_INSURANCE','พ.ร.บ.',statement_timestamp()),
(gen_random_uuid(),'VOLUNTARY_INSURANCE','ประกันภัย',statement_timestamp()),
(gen_random_uuid(),'INSPECTION','ตรวจสภาพ',statement_timestamp()),
(gen_random_uuid(),'CAR_WASH','ล้างรถ',statement_timestamp()),
(gen_random_uuid(),'FINANCING_PAYMENT','ค่างวด (ยอดจ่ายจริง)',statement_timestamp()),
(gen_random_uuid(),'FINANCING_INTEREST','ดอกเบี้ยที่จ่ายแยก',statement_timestamp()),
(gen_random_uuid(),'ACCESSORIES','อุปกรณ์เสริม',statement_timestamp()),
(gen_random_uuid(),'OTHER','อื่น ๆ',statement_timestamp())
ON CONFLICT(code) DO NOTHING;
CREATE FUNCTION scc.personal_expenses(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; pid uuid; started timestamptz; op text; period_text text; scope_text text; first_at timestamptz; end_at timestamptz; when_at timestamptz; event_id uuid; idem text; amt numeric; cat uuid; note_text text; category_code text; old_exp scc."Expense"%ROWTYPE; replayed boolean:=false; result jsonb; categories jsonb;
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
 op:=p_payload->>'action'; period_text:=p_payload->>'period';scope_text:=p_payload->>'scope';
 IF op IS NULL OR op NOT IN ('list','record') OR period_text IS NULL OR period_text!~'^(19[0-9]{2}|20[0-9]{2}|21[0-9]{2})(-(0[1-9]|1[0-2]))?$' OR scope_text IS NULL OR scope_text NOT IN ('vehicle','all') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE WHEN op='list' THEN ARRAY['action','period','scope'] ELSE ARRAY['action','period','scope','requestId','occurredAt','amount','category','note'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 first_at:=make_date(left(period_text,4)::int,CASE WHEN length(period_text)=7 THEN right(period_text,2)::int ELSE 1 END,1)::timestamp AT TIME ZONE 'Asia/Bangkok';
 end_at:=CASE WHEN length(period_text)=7 THEN ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 month') AT TIME ZONE 'Asia/Bangkok' ELSE ((first_at AT TIME ZONE 'Asia/Bangkok')+interval '1 year') AT TIME ZONE 'Asia/Bangkok' END;
 IF op='record' THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'amount') IS DISTINCT FROM 'string' OR (p_payload->>'amount')!~'^[0-9]{1,16}(\.[0-9]{1,2})?$' OR jsonb_typeof(p_payload->'occurredAt') IS DISTINCT FROM 'string' OR (p_payload->>'occurredAt')!~'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$' OR (p_payload?'note' AND jsonb_typeof(p_payload->'note') NOT IN ('string','null')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  event_id:=(p_payload->>'requestId')::uuid; amt:=(p_payload->>'amount')::numeric;
  BEGIN when_at:=(p_payload->>'occurredAt')::timestamptz; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid'); END;
  note_text:=nullif(btrim(p_payload->>'note'),'');category_code:=p_payload->>'category';
  IF amt<=0 OR when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz OR length(coalesce(note_text,''))>240 OR category_code IS NULL OR category_code NOT IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER') OR (when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=category_code AND status='ACTIVE';
  IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid'); END IF;
  idem:='a04:'||event_id::text||':'||encode(sha256(convert_to(jsonb_build_object('vehicle',p_vehicle,'period',pid,'at',when_at,'amount',amt,'category',category_code,'note',note_text)::text,'UTF8')),'hex');
  SELECT * INTO old_exp FROM scc."Expense" WHERE id=event_id;
  IF FOUND THEN
   IF old_exp."vehicleId"<>p_vehicle OR old_exp."periodId"<>pid OR old_exp."recordedById"<>u OR old_exp."idempotencyKey" IS DISTINCT FROM idem OR old_exp.kind<>'GENERAL' OR old_exp.status<>'ACTIVE' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   replayed:=true;
  ELSE
   BEGIN
    INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt") VALUES(event_id,p_vehicle,pid,cat,when_at,amt,'THB','GENERAL',note_text,u,idem,statement_timestamp());
    SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
    SET CONSTRAINTS scc.expense_detail_required DEFERRED;
   EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','invalid'); END;
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY code),'[]'::jsonb) INTO categories FROM scc."ExpenseCategory" WHERE status='ACTIVE' AND code IN ('MAINTENANCE','REPAIR_PARTS','LABOR','TOLL','PARKING','VEHICLE_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','CAR_WASH','FINANCING_PAYMENT','FINANCING_INTEREST','ACCESSORIES','OTHER');
 -- Scope through original ownership periods, never through current vehicle assignment alone.
 WITH eligible AS MATERIALIZED (
  SELECT e.id,e."vehicleId" AS vehicle_id,e."periodId" AS period_id,e."occurredAt" AS at,e.amount,e.currency,e.kind,e.note,c.code,c.name,
   CASE WHEN v."garageId"=g THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถยนต์') ELSE 'รถในประวัติการครอบครอง' END AS vehicle_name
  FROM scc."Expense" e JOIN scc."VehicleOwnershipPeriod" p ON p.id=e."periodId" AND p."vehicleId"=e."vehicleId"
  JOIN scc."Vehicle" v ON v.id=e."vehicleId" JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
  WHERE p."garageId"=g AND (scope_text='all' OR e."vehicleId"=p_vehicle) AND e.status='ACTIVE' AND e."occurredAt">=first_at AND e."occurredAt"<end_at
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
 'entries',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'vehicleId',vehicle_id,'vehicleName',vehicle_name,'occurredAt',at,'amount',amount::text,'currency',currency,'kind',kind,'category',code,'categoryName',name,'note',note) ORDER BY at DESC,id DESC) FROM ledger),'[]'::jsonb),
 'totals',coalesce((SELECT jsonb_agg(jsonb_build_object('currency',currency,'amount',amount::text,'count',n) ORDER BY currency) FROM by_currency),'[]'::jsonb),
 'byCategory',coalesce((SELECT jsonb_agg(jsonb_build_object('code',code,'name',name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,code) FROM by_cat),'[]'::jsonb),
 'byVehicle',coalesce((SELECT jsonb_agg(jsonb_build_object('vehicleId',vehicle_id,'vehicleName',vehicle_name,'currency',currency,'amount',amount::text,'count',n) ORDER BY currency,amount DESC,vehicle_id) FROM by_car),'[]'::jsonb),
 'cashPerKm',(SELECT value FROM metric),'economicTco',NULL) INTO result;
 RETURN result;
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_expenses(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_expenses(uuid,uuid,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_expenses(uuid,uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
