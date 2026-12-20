-- A07 in-app only; proposed additive migration after M44.
BEGIN;
ALTER TABLE scc."NotificationPreference" ADD COLUMN "daysBefore" integer[] NOT NULL DEFAULT ARRAY[30,15,7,1], ADD COLUMN revision integer NOT NULL DEFAULT 0 CHECK(revision>=0);
ALTER TABLE scc."Reminder" ADD COLUMN "warrantyId" uuid REFERENCES scc."Warranty"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."Reminder" DROP CONSTRAINT reminder_target, ADD CONSTRAINT reminder_target CHECK (num_nonnulls("scheduleId","expiryId","warrantyId")<=1 AND (num_nonnulls("scheduleId","expiryId","warrantyId")=0 OR "vehicleId" IS NOT NULL));
CREATE FUNCTION scc.a07_warranty_scope() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $w$
BEGIN
 IF NEW."warrantyId" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."Warranty" w LEFT JOIN scc."ServiceLine" l ON l.id=w."serviceLineId" JOIN scc."ServiceRecord" s ON s.id=coalesce(w."serviceRecordId",l."serviceRecordId") WHERE w.id=NEW."warrantyId" AND s."vehicleId"=NEW."vehicleId" AND s."periodId"=NEW."periodId") THEN RAISE EXCEPTION 'invalid warranty reminder scope' USING ERRCODE='23514';END IF;
 RETURN NEW;
END $w$;
REVOKE ALL ON FUNCTION scc.a07_warranty_scope() FROM PUBLIC;
CREATE TRIGGER a07_warranty_scope BEFORE INSERT OR UPDATE OF "warrantyId","vehicleId","periodId" ON scc."Reminder" FOR EACH ROW EXECUTE FUNCTION scc.a07_warranty_scope();
CREATE FUNCTION scc.a07_candidates(u uuid,p_vehicle uuid,pid uuid,current_facts jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $c$
DECLARE today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;local_time text:=to_char(statement_timestamp() AT TIME ZONE 'Asia/Bangkok','HH24:MI');candidates jsonb;
BEGIN
 WITH sources AS (
  SELECT s.id AS source_id,s.id AS schedule_id,NULL::uuid AS expiry_id,NULL::uuid AS warranty_id,'MAINTENANCE'::text AS category,t.name AS label,(j->>'dueDate')::date AS due_date,(j->>'dueKm')::int AS due_km,(j->>'actualKm')::int AS actual_km,
   concat_ws(':',j->>'planRevision',CASE WHEN j?'ruleId' THEN j->>'ruleId' ELSE s."ruleId"::text END,CASE WHEN j?'lastServiceId' THEN j->>'lastServiceId' ELSE s."lastServiceRecordId"::text END,j->>'ruleRevision',j->>'dueDate',j->>'dueKm') AS version_key
  FROM jsonb_array_elements(current_facts->'items') j JOIN scc."MaintenanceTask" t ON t.code=j->>'code' JOIN scc."VehicleMaintenanceSchedule" s ON s."taskId"=t.id AND s."vehicleId"=p_vehicle AND s."periodId"=pid
  WHERE j->>'state' NOT IN ('UNKNOWN','INSPECT') AND (j->>'dueDate' IS NOT NULL OR j->>'dueKm' IS NOT NULL)
  UNION ALL
  SELECT d.id,NULL::uuid,d.id,NULL::uuid,d.type::text,d.type::text,d."expiresOn",NULL::int,NULL::int,d."expiresOn"::text
  FROM scc."VehicleDocumentExpiry" d WHERE d."vehicleId"=p_vehicle AND d."periodId"=pid AND d.status='ACTIVE' AND d."expiresOn" IS NOT NULL
    AND (d."effectiveFrom" IS NULL OR d."effectiveFrom"<=today)
    AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id AND n."vehicleId"=p_vehicle AND n."periodId"=pid AND n.status='ACTIVE')
  UNION ALL
  SELECT w.id,NULL::uuid,NULL::uuid,w.id,'WARRANTY','WARRANTY',w."endsOn",NULL::int,NULL::int,w."endsOn"::text
  FROM scc."Warranty" w LEFT JOIN scc."ServiceLine" l ON l.id=w."serviceLineId" JOIN scc."ServiceRecord" s ON s.id=coalesce(w."serviceRecordId",l."serviceRecordId")
  WHERE s."vehicleId"=p_vehicle AND s."periodId"=pid AND s.status='ACTIVE' AND w."endsOn" IS NOT NULL AND (w."startsOn" IS NULL OR w."startsOn"<=today)
 ), eligible AS (
  SELECT s.*,p."quietStart" AS qs,p."quietEnd" AS qe,
   (SELECT min(n) FROM unnest(p."daysBefore") n WHERE s.due_date-n<=today) AS offset_days,
   CASE WHEN s.actual_km IS NOT NULL AND s.due_km IS NOT NULL AND s.due_km::bigint-s.actual_km<=500 THEN CASE WHEN s.actual_km>=s.due_km THEN 0 ELSE 500 END END AS km_threshold
  FROM sources s JOIN scc."NotificationPreference" p ON p."userId"=u AND p.category=s.category AND p.channel='IN_APP' AND p.enabled
 ), chosen AS (
  SELECT *,CASE WHEN km_threshold=0 THEN 'KM_DUE' WHEN offset_days IS NOT NULL THEN 'DATE_'||offset_days WHEN km_threshold=500 THEN 'KM_NEAR' END AS milestone
  FROM eligible WHERE offset_days IS NOT NULL OR km_threshold IS NOT NULL
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('key','a07:IN_APP:'||category||':'||encode(sha256(convert_to(concat_ws('|',u,pid,source_id,version_key),'UTF8')),'hex'),
  'scheduleId',schedule_id,'expiryId',expiry_id,'warrantyId',warranty_id,'category',category,'label',label,'dueDate',due_date,'dueKm',due_km,'actualKm',actual_km,'milestone',milestone,
  'dueAt',CASE WHEN milestone LIKE 'DATE_%' THEN (due_date-offset_days)::timestamp AT TIME ZONE 'Asia/Bangkok' ELSE statement_timestamp() END,
  'quiet',CASE WHEN chosen.qs IS NULL THEN false WHEN chosen.qs<chosen.qe THEN local_time>=chosen.qs AND local_time<chosen.qe ELSE local_time>=chosen.qs OR local_time<chosen.qe END)),'[]'::jsonb) INTO candidates FROM chosen;

 RETURN candidates;
END $c$;
REVOKE ALL ON FUNCTION scc.a07_candidates(uuid,uuid,uuid,jsonb) FROM PUBLIC;
CREATE FUNCTION scc.personal_notifications(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 u uuid; pid uuid; op text; category_code text; pref scc."NotificationPreference"%ROWTYPE;
 cats constant text[]:=ARRAY['MAINTENANCE','ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','OTHER','WARRANTY'];
 offsets int[]; enabled_value boolean; qs text; qe text; expected int;
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 local_time text:=to_char(statement_timestamp() AT TIME ZONE 'Asia/Bangkok','HH24:MI');
 current_facts jsonb; candidates jsonb; item jsonb; prefs jsonb; result_items jsonb;
 ack_id uuid; ack_state scc."ReminderState";
 uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT opd.id INTO pid FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id
 JOIN scc."VehicleOwnershipPeriod" opd ON opd."vehicleId"=ve.id AND opd."garageId"=ga.id AND opd."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE'
 FOR SHARE OF gm,ve,opd;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF p_payload->>'periodId' IS DISTINCT FROM pid::text THEN RETURN jsonb_build_object('status','denied');END IF;
 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','setPreference','ack') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE op WHEN 'list' THEN ARRAY['action','periodId'] WHEN 'ack' THEN ARRAY['action','periodId','reminderId'] ELSE ARRAY['action','periodId','category','enabled','daysBefore','quietStart','quietEnd','expectedRevision'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='setPreference' THEN
  category_code:=p_payload->>'category';qs:=p_payload->>'quietStart';qe:=p_payload->>'quietEnd';
  IF category_code IS NULL OR NOT(category_code=ANY(cats)) OR jsonb_typeof(p_payload->'enabled') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p_payload->'daysBefore') IS DISTINCT FROM 'array' OR coalesce(p_payload->>'expectedRevision','')!~'^[0-9]{1,9}$' OR (qs IS NULL)<>(qe IS NULL) OR (qs IS NOT NULL AND (qs!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' OR qe!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' OR qs=qe)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(p_payload->'daysBefore') NOT BETWEEN 1 AND 10 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'daysBefore') v WHERE jsonb_typeof(v)<>'number' OR v::text!~'^[0-9]{1,3}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT array_agg(DISTINCT v::int ORDER BY v::int DESC) INTO offsets FROM jsonb_array_elements_text(p_payload->'daysBefore') v;
  IF EXISTS(SELECT 1 FROM unnest(offsets) n WHERE n NOT BETWEEN 0 AND 365) OR cardinality(offsets)<>jsonb_array_length(p_payload->'daysBefore') THEN RETURN jsonb_build_object('status','invalid');END IF;
  enabled_value:=(p_payload->>'enabled')::boolean;expected:=(p_payload->>'expectedRevision')::int;
  SELECT * INTO pref FROM scc."NotificationPreference" WHERE "userId"=u AND category=category_code AND channel='IN_APP';
  IF coalesce(pref.revision,0)<>expected THEN
   IF NOT FOUND OR pref.revision<>expected+1 OR pref.enabled IS DISTINCT FROM enabled_value OR pref."daysBefore" IS DISTINCT FROM offsets OR pref."quietStart" IS DISTINCT FROM qs OR pref."quietEnd" IS DISTINCT FROM qe THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSE
   INSERT INTO scc."NotificationPreference"(id,"userId",category,channel,enabled,"daysBefore","quietStart","quietEnd",revision,"updatedAt") VALUES(gen_random_uuid(),u,category_code,'IN_APP',enabled_value,offsets,qs,qe,expected+1,statement_timestamp())
   ON CONFLICT("userId",category,channel) DO UPDATE SET enabled=excluded.enabled,"daysBefore"=excluded."daysBefore","quietStart"=excluded."quietStart","quietEnd"=excluded."quietEnd",revision=excluded.revision,"updatedAt"=excluded."updatedAt";
  END IF;
 ELSIF op='ack' THEN
  IF coalesce(p_payload->>'reminderId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  ack_id:=(p_payload->>'reminderId')::uuid;
 END IF;
 current_facts:=scc.personal_maintenance(p_subject,p_session,p_vehicle,'{"action":"list"}'::jsonb);
 IF current_facts->>'status' IS DISTINCT FROM 'ready' OR current_facts->>'periodId' IS DISTINCT FROM pid::text THEN RAISE EXCEPTION 'notification source unavailable';END IF;
 candidates:=scc.a07_candidates(u,p_vehicle,pid,current_facts);
 UPDATE scc."Reminder" r SET state='CANCELLED',"updatedAt"=statement_timestamp() WHERE r."recipientId"=u AND r."vehicleId"=p_vehicle AND r."periodId"=pid AND r.state='PENDING' AND r."dedupeKey" LIKE 'a07:IN_APP:%' AND (
  NOT EXISTS(SELECT 1 FROM scc."NotificationPreference" p WHERE p."userId"=u AND p.channel='IN_APP' AND p.enabled AND p.category=split_part(r."dedupeKey",':',3))
  OR (r."vehicleId"=p_vehicle AND r."periodId"=pid AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(candidates) c WHERE c->>'key'=r."dedupeKey")));
 FOR item IN SELECT * FROM jsonb_array_elements(candidates) LOOP
  INSERT INTO scc."Reminder"(id,"vehicleId","periodId","scheduleId","expiryId","warrantyId","recipientId","dueAt",state,"dedupeKey","updatedAt")
  VALUES(gen_random_uuid(),p_vehicle,pid,(item->>'scheduleId')::uuid,(item->>'expiryId')::uuid,(item->>'warrantyId')::uuid,u,(item->>'dueAt')::timestamptz,'PENDING',item->>'key',statement_timestamp())
  ON CONFLICT("dedupeKey") DO UPDATE SET state='PENDING',"updatedAt"=excluded."updatedAt" WHERE scc."Reminder".state='CANCELLED';
 END LOOP;
 IF op='ack' THEN
  SELECT r.state INTO ack_state FROM scc."Reminder" r JOIN jsonb_array_elements(candidates) c ON c->>'key'=r."dedupeKey" WHERE r.id=ack_id AND r."recipientId"=u AND r."vehicleId"=p_vehicle AND r."periodId"=pid AND (r.state='SENT' OR NOT (c->>'quiet')::boolean);
  IF NOT FOUND THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF ack_state='PENDING' THEN
   INSERT INTO scc."NotificationDelivery"(id,"reminderId",channel,attempt,status,"sentAt","updatedAt") VALUES(gen_random_uuid(),ack_id,'IN_APP',1,'SENT',statement_timestamp(),statement_timestamp()) ON CONFLICT("reminderId",channel,attempt) DO NOTHING;
   UPDATE scc."Reminder" SET state='SENT',"updatedAt"=statement_timestamp() WHERE id=ack_id AND state='PENDING';
  END IF;
 END IF;
 SELECT jsonb_agg(jsonb_build_object('category',c,'channel','IN_APP','enabled',coalesce(p.enabled,false),'daysBefore',coalesce(p."daysBefore",ARRAY[30,15,7,1]),'quietStart',p."quietStart",'quietEnd',p."quietEnd",'revision',coalesce(p.revision,0)) ORDER BY array_position(cats,c)) INTO prefs
 FROM unnest(cats) c LEFT JOIN scc."NotificationPreference" p ON p."userId"=u AND p.category=c AND p.channel='IN_APP';
 SELECT coalesce(jsonb_agg((c-'key'-'scheduleId'-'expiryId'-'warrantyId'-'quiet')||jsonb_build_object('id',r.id,'state',r.state) ORDER BY r.state,r."dueAt",r.id),'[]'::jsonb) INTO result_items
 FROM jsonb_array_elements(candidates) c JOIN scc."Reminder" r ON r."dedupeKey"=c->>'key' AND r."recipientId"=u AND r."vehicleId"=p_vehicle AND r."periodId"=pid WHERE r.state='SENT' OR NOT (c->>'quiet')::boolean;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'preferences',prefs,'reminders',result_items,'channel','IN_APP');
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
