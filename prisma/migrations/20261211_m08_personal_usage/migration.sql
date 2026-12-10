-- A03 personal usage/energy, on the existing 118-model ledger.
BEGIN;
ALTER TABLE scc."OdometerRecord" ADD COLUMN "resetReason" text;
ALTER TABLE scc."OdometerRecord" ADD CONSTRAINT ck_odometer_reset_reason CHECK ("resetReason" IS NULL OR length(btrim("resetReason")) BETWEEN 1 AND 240);
CREATE UNIQUE INDEX odometer_single_correction ON scc."OdometerRecord"("correctionOfId") WHERE "correctionOfId" IS NOT NULL;
INSERT INTO scc."ExpenseCategory"(id,code,name,"updatedAt")
VALUES(gen_random_uuid(),'FUEL','เชื้อเพลิง',statement_timestamp()),(gen_random_uuid(),'CHARGING','พลังงานไฟฟ้า',statement_timestamp())
ON CONFLICT(code) DO NOTHING;

CREATE FUNCTION scc.personal_usage(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; pid uuid; started timestamptz; op text; event_id uuid; when_at timestamptz; n integer; amt numeric; qty numeric; price numeric; fuel_type text; full_tank boolean; station text; note text; reset_reason text; target uuid; baseline uuid; baseline_km integer; original_time timestamptz; original_reset text; cat uuid; event_kind scc."ExpenseKind"; idem text; has_expense boolean; has_odo boolean; has_estimate boolean; is_retry boolean:=false; quantity_source scc."ObservationSource"; fields text[]; odo_id uuid; history jsonb; estimates jsonb; energy jsonb; latest_actual jsonb; latest_estimate jsonb; metrics jsonb;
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
 IF op IS NULL OR op NOT IN ('list','odometer','correction','reset','estimate','fuel','charging') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 fields:=CASE op WHEN 'list' THEN ARRAY['action']
 WHEN 'odometer' THEN ARRAY['action','requestId','occurredAt','odometerKm']
 WHEN 'correction' THEN ARRAY['action','requestId','correctionOfId','odometerKm']
 WHEN 'reset' THEN ARRAY['action','requestId','occurredAt','odometerKm','resetReason']
 WHEN 'estimate' THEN ARRAY['action','requestId','occurredAt','odometerKm']
 WHEN 'fuel' THEN ARRAY['action','requestId','occurredAt','amount','quantity','unitPrice','odometerKm','fuelType','fullTank','station','note']
 ELSE ARRAY['action','requestId','occurredAt','amount','quantity','unitPrice','odometerKm','station','note','chargingMode'] END;
 IF EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE NOT(j.key=ANY(fields)) OR
  (j.key='fullTank' AND jsonb_typeof(j.value) NOT IN ('boolean','null')) OR
  (j.key<>'fullTank' AND jsonb_typeof(j.value) NOT IN ('string','null')) OR
  (jsonb_typeof(j.value)='string' AND (length(j.value#>>'{}')>240 OR (j.value#>>'{}')~'[[:cntrl:]]'))) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF op<>'list' THEN
  IF coalesce(p_payload->>'requestId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  event_id:=(p_payload->>'requestId')::uuid;
  idem:='a03:'||event_id::text||':'||encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  IF p_payload->>'odometerKm' IS NOT NULL THEN
   IF (p_payload->>'odometerKm') !~ '^[0-9]{1,9}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   n:=(p_payload->>'odometerKm')::integer;
  END IF;
  IF op IN ('odometer','correction','reset','estimate') AND n IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF op='correction' THEN
   IF coalesce(p_payload->>'correctionOfId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   target:=(p_payload->>'correctionOfId')::uuid;
  ELSE
   IF coalesce(p_payload->>'occurredAt','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,3})?Z$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   BEGIN when_at:=(p_payload->>'occurredAt')::timestamptz;
   EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN jsonb_build_object('status','invalid'); END;
   IF when_at>statement_timestamp()+interval '1 minute' OR when_at<'1900-01-01'::timestamptz THEN RETURN jsonb_build_object('status','invalid'); END IF;
   -- A02 starts its first recorded ownership period at registration in the app.
   -- The sole initial owner can enter earlier personal observations; never attribute
   -- earlier records to a later ownership period after transfer.
   IF when_at<started AND EXISTS(SELECT 1 FROM scc."VehicleOwnershipPeriod" WHERE "vehicleId"=p_vehicle AND id<>pid) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF op='reset' THEN
   reset_reason:=nullif(btrim(p_payload->>'resetReason'),'');
   IF reset_reason IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF op IN ('fuel','charging') THEN
   IF coalesce(p_payload->>'amount','') !~ '^[0-9]{1,10}([.][0-9]{1,2})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   amt:=(p_payload->>'amount')::numeric;
   IF amt<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF p_payload->>'quantity' IS NOT NULL THEN
    IF (p_payload->>'quantity') !~ '^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    qty:=(p_payload->>'quantity')::numeric;
    IF qty<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
    quantity_source:='MANUAL';
   END IF;
   IF p_payload->>'unitPrice' IS NOT NULL THEN
    IF (p_payload->>'unitPrice') !~ '^[0-9]{1,8}([.][0-9]{1,4})?$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
    price:=(p_payload->>'unitPrice')::numeric;
    IF price<=0 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   END IF;
   fuel_type:=nullif(btrim(p_payload->>'fuelType'),'');
   IF fuel_type IS NOT NULL AND fuel_type NOT IN ('DIESEL','GASOLINE','GASOHOL','LPG','CNG','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   -- CNG mass units are not litres. Until a kg contract is adopted, monetary-only CNG is valid.
   IF fuel_type='CNG' AND (qty IS NOT NULL OR price IS NOT NULL) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF qty IS NULL AND price IS NOT NULL THEN qty:=round(amt/price,4);quantity_source:='CALCULATED';END IF;
   IF qty IS NOT NULL AND (qty<=0 OR qty>=100000000) THEN RETURN jsonb_build_object('status','invalid'); END IF;
   IF qty IS NOT NULL AND price IS NOT NULL AND quantity_source='MANUAL' AND abs(round(qty*price,2)-amt)>0.05 THEN RETURN jsonb_build_object('status','invalid'); END IF;
   full_tank:=(p_payload->>'fullTank')::boolean;
   station:=nullif(btrim(p_payload->>'station'),'');note:=nullif(btrim(p_payload->>'note'),'');
   IF op='charging' AND p_payload->>'chargingMode' IS NOT NULL AND p_payload->>'chargingMode' NOT IN ('AC','DC','HOME','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   event_kind:=CASE WHEN op='fuel' THEN 'FUEL'::scc."ExpenseKind" ELSE 'CHARGING'::scc."ExpenseKind" END;
  END IF;
  SELECT EXISTS(SELECT 1 FROM scc."Expense" WHERE id=event_id),
         EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id),
         EXISTS(SELECT 1 FROM scc."UsageEstimate" WHERE id=event_id) INTO has_expense,has_odo,has_estimate;
  IF has_expense OR has_odo OR has_estimate THEN
   IF op IN ('fuel','charging') AND has_expense AND NOT has_estimate AND EXISTS(
    SELECT 1 FROM scc."Expense" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "recordedById"=u AND "idempotencyKey"=idem AND "kind"=event_kind AND status='ACTIVE')
    AND (n IS NULL OR EXISTS(SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "idempotencyKey"=idem)) THEN is_retry:=true;
   ELSIF op IN ('odometer','reset','correction') AND has_odo AND NOT has_expense AND NOT has_estimate AND EXISTS(
    SELECT 1 FROM scc."OdometerRecord" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "recordedById"=u AND "idempotencyKey"=idem) THEN is_retry:=true;
   ELSIF op='estimate' AND has_estimate AND NOT has_odo AND NOT has_expense AND EXISTS(
    SELECT 1 FROM scc."UsageEstimate" WHERE id=event_id AND "vehicleId"=p_vehicle AND "periodId"=pid AND "estimatedAt"=when_at AND "estimatedKm"=n AND method='OWNER_ESTIMATE') THEN is_retry:=true;
   ELSE RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF NOT is_retry THEN
   IF op='correction' THEN
    SELECT o."occurredAt",o."resetReason" INTO original_time,original_reset FROM scc."OdometerRecord" o WHERE o.id=target AND o."vehicleId"=p_vehicle AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id);
    IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid'); END IF;
    when_at:=original_time;reset_reason:=original_reset;
   END IF;
   IF op='estimate' THEN
    SELECT o.id,o."valueKm" INTO baseline,baseline_km FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."occurredAt"<=when_at AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id) ORDER BY o."occurredAt" DESC,o."createdAt" DESC,o.id DESC LIMIT 1;
    IF baseline IS NULL OR n<baseline_km THEN RETURN jsonb_build_object('status','invalid'); END IF;
    INSERT INTO scc."UsageEstimate"(id,"vehicleId","periodId","baselineRecordId","estimatedAt","estimatedKm",method,"methodVersion","updatedAt")
    VALUES(event_id,p_vehicle,pid,baseline,when_at,n,'OWNER_ESTIMATE','1',statement_timestamp());
   ELSE
    IF n IS NOT NULL THEN
     INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","correctionOfId","idempotencyKey","resetReason","updatedAt")
     VALUES(event_id,p_vehicle,pid,when_at,n,'MANUAL',u,target,idem,reset_reason,statement_timestamp());
     odo_id:=event_id;
    END IF;
    IF op IN ('fuel','charging') THEN
     SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code=event_kind::text AND status='ACTIVE';
     IF cat IS NULL THEN RAISE EXCEPTION 'energy category unavailable'; END IF;
     INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,note,"recordedById","idempotencyKey","updatedAt")
     VALUES(event_id,p_vehicle,pid,cat,when_at,amt,'THB',event_kind,note,u,idem,statement_timestamp());
     IF op='fuel' THEN
      INSERT INTO scc."FuelRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","fuelType",litres,"unitPrice","fullTank",station,"quantitySource","updatedAt")
      VALUES(gen_random_uuid(),p_vehicle,pid,event_id,odo_id,fuel_type,qty,price,full_tank,station,quantity_source,statement_timestamp());
     ELSE
      INSERT INTO scc."ChargingRecord"(id,"vehicleId","periodId","expenseId","odometerRecordId","kWh","unitPrice",station,"chargingMode","quantitySource","updatedAt")
      VALUES(gen_random_uuid(),p_vehicle,pid,event_id,odo_id,qty,price,station,p_payload->>'chargingMode',quantity_source,statement_timestamp());
     END IF;
     -- Fire existing deferred parent integrity check while still in the restricted owner context.
     SET CONSTRAINTS scc.expense_detail_required IMMEDIATE;
     SET CONSTRAINTS scc.expense_detail_required DEFERRED;
    END IF;
   END IF;
  END IF;
 END IF;
 -- Keep corrections as append-only history. Follow each chain to its latest valid leaf.
 WITH RECURSIVE chain AS (
  SELECT o.id root_id,o.id,o."occurredAt",o."createdAt",o."valueKm",o.source,o."verificationStatus",o."resetReason" FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid AND o."correctionOfId" IS NULL
  UNION ALL
  SELECT c.root_id,o.id,o."occurredAt",o."createdAt",o."valueKm",o.source,o."verificationStatus",o."resetReason" FROM chain c JOIN scc."OdometerRecord" o ON o."correctionOfId"=c.id AND o."vehicleId"=p_vehicle AND o."periodId"=pid
 ), effective AS (
  SELECT c.* FROM chain c WHERE c.source<>'CALCULATED' AND c."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" o WHERE o."correctionOfId"=c.id)
 ), fuel_events AS (
  SELECT e.id,e."occurredAt",e.amount,f."fuelType",f.litres,f."fullTank",f."quantitySource",o."valueKm" km
  FROM scc."Expense" e JOIN scc."FuelRecord" f ON f."expenseId"=e.id LEFT JOIN effective o ON o.root_id=f."odometerRecordId"
  WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND e.status='ACTIVE' AND e.currency='THB'
 ), fulls AS (
  SELECT *,row_number() OVER(ORDER BY "occurredAt" DESC,id DESC) rn FROM fuel_events WHERE "fullTank" IS TRUE
 ), span AS (
  SELECT a."occurredAt" start_at,b."occurredAt" end_at,a.km start_km,b.km end_km,a."fuelType" fuel_type
  FROM fulls a CROSS JOIN fulls b WHERE a.rn=2 AND b.rn=1 AND a."occurredAt"<b."occurredAt" AND b.km>a.km AND a."fuelType" IS NOT NULL AND a."fuelType"=b."fuelType" AND a."fuelType" IN ('DIESEL','GASOLINE','GASOHOL','LPG')
 ), monotone AS (
  SELECT ef."occurredAt",ef."valueKm",ef."resetReason",lag(ef."valueKm") OVER(ORDER BY ef."occurredAt",ef.id) prev
  FROM effective ef CROSS JOIN span s WHERE ef."occurredAt">=s.start_at AND ef."occurredAt"<=s.end_at
 ), totals AS (
  SELECT s.*,sum(f.litres) litres,sum(f.amount) cost,bool_or(f."quantitySource"='CALCULATED') derived,
   count(*) FILTER(WHERE f.litres IS NULL OR f."fuelType" IS DISTINCT FROM s.fuel_type) missing
  FROM span s JOIN fuel_events f ON f."occurredAt">s.start_at AND f."occurredAt"<=s.end_at
  GROUP BY s.start_at,s.end_at,s.start_km,s.end_km,s.fuel_type
 )
 SELECT
  (SELECT jsonb_build_object('id',id,'occurredAt',"occurredAt",'valueKm',"valueKm",'resetReason',"resetReason") FROM effective ORDER BY "occurredAt" DESC,"createdAt" DESC,id DESC LIMIT 1),
  (SELECT jsonb_build_object('from',t.start_at,'to',t.end_at,'distanceKm',t.end_km-t.start_km,'litres',t.litres,'kmPerL',round((t.end_km-t.start_km)::numeric/t.litres,2),'lPer100Km',round(100*t.litres/(t.end_km-t.start_km),2),'fuelCostPerKm',round(t.cost/(t.end_km-t.start_km),2),'derivedQuantity',coalesce(t.derived,false)) FROM totals t
   WHERE t.missing=0 AND t.litres>0 AND NOT EXISTS(SELECT 1 FROM monotone WHERE ("occurredAt">t.start_at AND "resetReason" IS NOT NULL) OR "valueKm"<prev)
   AND NOT EXISTS(SELECT 1 FROM effective ef WHERE ef."occurredAt" BETWEEN t.start_at AND t.end_at GROUP BY ef."occurredAt" HAVING min(ef."valueKm")<>max(ef."valueKm"))
   AND (SELECT count(*) FROM fuel_events f WHERE f."occurredAt"=t.start_at)=1 AND (SELECT count(*) FROM fuel_events f WHERE f."occurredAt"=t.end_at)=1
   AND NOT EXISTS(SELECT 1 FROM scc."Expense" e WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND (e.kind='CHARGING' OR (e.kind='FUEL' AND e.currency<>'THB')) AND e.status='ACTIVE' AND e."occurredAt">t.start_at AND e."occurredAt"<=t.end_at))
 INTO latest_actual,metrics;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."occurredAt" DESC,x."createdAt" DESC,x.id DESC),'[]'::jsonb) INTO history FROM (
  SELECT o.id,o."occurredAt",o."createdAt",o."valueKm",o."correctionOfId",o."resetReason",o.source,o."verificationStatus",
  EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id) superseded
  FROM scc."OdometerRecord" o WHERE o."vehicleId"=p_vehicle AND o."periodId"=pid ORDER BY o."occurredAt" DESC,o."createdAt" DESC,o.id DESC LIMIT 100
 ) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."estimatedAt" DESC,x.id DESC),'[]'::jsonb) INTO estimates FROM (
  SELECT id,"estimatedAt","estimatedKm","baselineRecordId",method FROM scc."UsageEstimate" WHERE "vehicleId"=p_vehicle AND "periodId"=pid ORDER BY "estimatedAt" DESC,id DESC LIMIT 100
 ) x;
 latest_estimate:=estimates->0;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x."occurredAt" DESC,x.id DESC),'[]'::jsonb) INTO energy FROM (
  SELECT e.id,e."occurredAt",e.amount,e.currency,e.kind,e.note,coalesce(f.litres,c."kWh") quantity,coalesce(f."unitPrice",c."unitPrice") "unitPrice",f."fuelType",f."fullTank",coalesce(f.station,c.station) station,coalesce(f."quantitySource",c."quantitySource") "quantitySource",c."chargingMode",coalesce(f."odometerRecordId",c."odometerRecordId") "odometerRecordId"
  FROM scc."Expense" e LEFT JOIN scc."FuelRecord" f ON f."expenseId"=e.id LEFT JOIN scc."ChargingRecord" c ON c."expenseId"=e.id
  WHERE e."vehicleId"=p_vehicle AND e."periodId"=pid AND e.status='ACTIVE' AND e.kind IN ('FUEL','CHARGING') ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 100
 ) x;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'latestActual',latest_actual,'latestEstimate',latest_estimate,'odometer',history,'estimates',estimates,'energy',energy,'metrics',metrics,'replayed',is_retry,'historyLimit',100);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_usage(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_usage(uuid,uuid,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_usage(uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
