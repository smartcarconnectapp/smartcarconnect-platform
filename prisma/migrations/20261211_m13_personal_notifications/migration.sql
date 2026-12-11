-- A07 in-app notifications. M01–12 preserved; no new model or external sender.
BEGIN;
ALTER TABLE scc."NotificationPreference" ADD COLUMN "daysBefore" integer[] NOT NULL DEFAULT ARRAY[30,15,7,1], ADD COLUMN revision integer NOT NULL DEFAULT 0 CHECK(revision>=0);
ALTER TABLE scc."NotificationPreference" ADD COLUMN "pushEndpoint" text, ADD COLUMN "pushSessionId" uuid, ADD COLUMN "pushLastScanAt" timestamptz(3),
 ADD CONSTRAINT push_device_scope CHECK (("pushEndpoint" IS NULL AND "pushSessionId" IS NULL) OR (category='DEVICE' AND channel='WEB_PUSH' AND enabled AND "pushEndpoint" IS NOT NULL AND "pushSessionId" IS NOT NULL));
CREATE UNIQUE INDEX "NotificationPreference_pushEndpoint_key" ON scc."NotificationPreference"("pushEndpoint");
ALTER TABLE scc."Reminder" ADD COLUMN "warrantyId" uuid REFERENCES scc."Warranty"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE scc."Reminder" DROP CONSTRAINT reminder_target, ADD CONSTRAINT reminder_target CHECK (num_nonnulls("scheduleId","expiryId","warrantyId")<=1 AND (num_nonnulls("scheduleId","expiryId","warrantyId")=0 OR "vehicleId" IS NOT NULL));
ALTER TABLE scc."NotificationDelivery" ADD COLUMN "providerStatus" integer, ADD COLUMN outcome text;
CREATE FUNCTION scc.a07_warranty_scope() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $w$
BEGIN
 IF NEW."warrantyId" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."Warranty" w LEFT JOIN scc."ServiceLine" l ON l.id=w."serviceLineId" JOIN scc."ServiceRecord" s ON s.id=coalesce(w."serviceRecordId",l."serviceRecordId") WHERE w.id=NEW."warrantyId" AND s."vehicleId"=NEW."vehicleId" AND s."periodId"=NEW."periodId") THEN RAISE EXCEPTION 'invalid warranty reminder scope' USING ERRCODE='23514';END IF;
 RETURN NEW;
END $w$;
REVOKE ALL ON FUNCTION scc.a07_warranty_scope() FROM PUBLIC;
CREATE TRIGGER a07_warranty_scope BEFORE INSERT OR UPDATE OF "warrantyId","vehicleId","periodId" ON scc."Reminder" FOR EACH ROW EXECUTE FUNCTION scc.a07_warranty_scope();
-- Read-only projection of the exact accepted M12 calculation (no actor impersonation or schedule write).
CREATE FUNCTION scc.a07_read_maintenance(p_vehicle uuid,pid uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $read$
DECLARE
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 variant_id uuid;task_row scc."MaintenanceTask"%ROWTYPE;rule_row scc."MaintenanceRule"%ROWTYPE;rule_count int;last_service scc."ServiceRecord"%ROWTYPE;anchor_odo scc."OdometerRecord"%ROWTYPE;latest_odo scc."OdometerRecord"%ROWTYPE;safe_km int;anchor_km int;assessment jsonb;items jsonb:='[]'::jsonb;reason text;
 personal scc."VehicleMaintenanceSchedule"%ROWTYPE;personal_mode text;plan_trigger scc."MaintenanceTrigger";current_actual int;plan_state text;plan_missing boolean;
BEGIN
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
  items:=items||jsonb_build_array(assessment||jsonb_build_object('ruleId',CASE WHEN personal_mode='NONE' THEN rule_row.id ELSE NULL END,'lastServiceId',CASE WHEN personal_mode='TARGET' THEN NULL ELSE last_service.id END,'code',task_row.code,'name',task_row.name,'reason',reason,'lastServiceAt',last_service."performedAt",'actualKm',safe_km,'actualAt',CASE WHEN safe_km IS NOT NULL THEN latest_odo."occurredAt" ELSE NULL END,'planMode',personal_mode,'planRevision',coalesce(personal."personalPlanRevision",0),'personalKmInterval',personal."personalKmInterval",'personalMonthInterval',personal."personalMonthInterval",'personalNextKm',personal."personalNextKm",'personalNextDate',personal."personalNextDate",'ruleRevision',rule_row.revision,'trigger',rule_row."triggerType",'conditionNotes',rule_row."conditionNotes",'evidence',(SELECT jsonb_build_object('title',e.title,'publisher',e.publisher,'reference',e.reference,'version',e.version) FROM scc."EvidenceSource" e WHERE e.id=rule_row."evidenceId")));

 END LOOP;
 RETURN jsonb_build_object('items',items);
END $read$;
REVOKE ALL ON FUNCTION scc.a07_read_maintenance(uuid,uuid) FROM PUBLIC;
CREATE FUNCTION scc.a07_candidates(u uuid,p_vehicle uuid,pid uuid,p_channel scc."NotificationChannel",current_facts jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $c$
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
  FROM sources s JOIN scc."NotificationPreference" p ON p."userId"=u AND p.category=s.category AND p.channel=p_channel AND p.enabled
 ), chosen AS (
  SELECT *,CASE WHEN km_threshold=0 THEN 'KM_DUE' WHEN offset_days IS NOT NULL THEN 'DATE_'||offset_days WHEN km_threshold=500 THEN 'KM_NEAR' END AS milestone
  FROM eligible WHERE offset_days IS NOT NULL OR km_threshold IS NOT NULL
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('key','a07:'||p_channel::text||':'||category||':'||encode(sha256(convert_to(concat_ws('|',u,pid,source_id,version_key,milestone),'UTF8')),'hex'),
  'scheduleId',schedule_id,'expiryId',expiry_id,'warrantyId',warranty_id,'category',category,'label',label,'dueDate',due_date,'dueKm',due_km,'actualKm',actual_km,'milestone',milestone,
  'dueAt',CASE WHEN milestone LIKE 'DATE_%' THEN (due_date-offset_days)::timestamp AT TIME ZONE 'Asia/Bangkok' ELSE statement_timestamp() END,
  'quiet',CASE WHEN chosen.qs IS NULL THEN false WHEN chosen.qs<chosen.qe THEN local_time>=chosen.qs AND local_time<chosen.qe ELSE local_time>=chosen.qs OR local_time<chosen.qe END)),'[]'::jsonb) INTO candidates FROM chosen;

 RETURN candidates;
END $c$;
REVOKE ALL ON FUNCTION scc.a07_candidates(uuid,uuid,uuid,scc."NotificationChannel",jsonb) FROM PUBLIC;
CREATE FUNCTION scc.personal_notifications(p_subject uuid,p_session uuid,p_vehicle uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
 u uuid; pid uuid; op text; category_code text; pref scc."NotificationPreference"%ROWTYPE;
 cats constant text[]:=ARRAY['MAINTENANCE','ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION','OTHER','WARRANTY'];
 offsets int[]; enabled_value boolean; qs text; qe text; expected int;
 today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date;
 local_time text:=to_char(statement_timestamp() AT TIME ZONE 'Asia/Bangkok','HH24:MI');
 current_facts jsonb; candidates jsonb; item jsonb; prefs jsonb; result_items jsonb;
 ack_id uuid; ack_state scc."ReminderState"; pref_channel scc."NotificationChannel"; device scc."NotificationPreference"%ROWTYPE; endpoint_value text;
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
 op:=p_payload->>'action';
 IF op IS NULL OR op NOT IN ('list','setPreference','ack','setPush','disablePush') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k<>ALL(CASE op WHEN 'list' THEN ARRAY['action'] WHEN 'ack' THEN ARRAY['action','reminderId'] WHEN 'setPush' THEN ARRAY['action','endpoint','expectedRevision'] WHEN 'disablePush' THEN ARRAY['action','expectedRevision'] ELSE ARRAY['action','category','channel','enabled','daysBefore','quietStart','quietEnd','expectedRevision'] END)) THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF op='setPreference' THEN
  IF coalesce(p_payload->>'channel','IN_APP') NOT IN ('IN_APP','WEB_PUSH') THEN RETURN jsonb_build_object('status','invalid');END IF;
  pref_channel:=coalesce(p_payload->>'channel','IN_APP')::scc."NotificationChannel";
  category_code:=p_payload->>'category';qs:=p_payload->>'quietStart';qe:=p_payload->>'quietEnd';
  IF category_code IS NULL OR NOT(category_code=ANY(cats)) OR jsonb_typeof(p_payload->'enabled') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p_payload->'daysBefore') IS DISTINCT FROM 'array' OR coalesce(p_payload->>'expectedRevision','')!~'^[0-9]{1,9}$' OR (qs IS NULL)<>(qe IS NULL) OR (qs IS NOT NULL AND (qs!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' OR qe!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' OR qs=qe)) THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF jsonb_array_length(p_payload->'daysBefore') NOT BETWEEN 1 AND 10 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'daysBefore') v WHERE jsonb_typeof(v)<>'number' OR v::text!~'^[0-9]{1,3}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT array_agg(DISTINCT v::int ORDER BY v::int DESC) INTO offsets FROM jsonb_array_elements_text(p_payload->'daysBefore') v;
  IF EXISTS(SELECT 1 FROM unnest(offsets) n WHERE n NOT BETWEEN 0 AND 365) OR cardinality(offsets)<>jsonb_array_length(p_payload->'daysBefore') THEN RETURN jsonb_build_object('status','invalid');END IF;
  enabled_value:=(p_payload->>'enabled')::boolean;expected:=(p_payload->>'expectedRevision')::int;
  SELECT * INTO pref FROM scc."NotificationPreference" WHERE "userId"=u AND category=category_code AND channel=pref_channel;
  IF coalesce(pref.revision,0)<>expected THEN
   IF NOT FOUND OR pref.revision<>expected+1 OR pref.enabled IS DISTINCT FROM enabled_value OR pref."daysBefore" IS DISTINCT FROM offsets OR pref."quietStart" IS DISTINCT FROM qs OR pref."quietEnd" IS DISTINCT FROM qe THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSE
   INSERT INTO scc."NotificationPreference"(id,"userId",category,channel,enabled,"daysBefore","quietStart","quietEnd",revision,"updatedAt") VALUES(gen_random_uuid(),u,category_code,pref_channel,enabled_value,offsets,qs,qe,expected+1,statement_timestamp())
   ON CONFLICT("userId",category,channel) DO UPDATE SET enabled=excluded.enabled,"daysBefore"=excluded."daysBefore","quietStart"=excluded."quietStart","quietEnd"=excluded."quietEnd",revision=excluded.revision,"updatedAt"=excluded."updatedAt";
  END IF;
 ELSIF op IN ('setPush','disablePush') THEN
  IF coalesce(p_payload->>'expectedRevision','')!~'^[0-9]{1,9}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  expected:=(p_payload->>'expectedRevision')::int;endpoint_value:=p_payload->>'endpoint';
  IF op='setPush' AND (jsonb_typeof(p_payload->'endpoint') IS DISTINCT FROM 'string' OR length(endpoint_value)>2048 OR endpoint_value!~'^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v[0-9]+/|[a-z0-9.-]+[.]push[.]apple[.]com/)[A-Za-z0-9_~.!%+=:@/-]+$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO device FROM scc."NotificationPreference" WHERE "userId"=u AND category='DEVICE' AND channel='WEB_PUSH';
  IF coalesce(device.revision,0)<>expected THEN
   IF NOT FOUND OR device.revision<>expected+1 OR (op='setPush' AND (device."pushEndpoint" IS DISTINCT FROM endpoint_value OR device."pushSessionId" IS DISTINCT FROM p_session OR NOT device.enabled)) OR (op='disablePush' AND device.enabled) THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSE
   BEGIN
    INSERT INTO scc."NotificationPreference"(id,"userId",category,channel,enabled,"pushEndpoint","pushSessionId",revision,"updatedAt") VALUES(gen_random_uuid(),u,'DEVICE','WEB_PUSH',op='setPush',endpoint_value,CASE WHEN op='setPush' THEN p_session END,expected+1,statement_timestamp())
    ON CONFLICT("userId",category,channel) DO UPDATE SET enabled=excluded.enabled,"pushEndpoint"=excluded."pushEndpoint","pushSessionId"=excluded."pushSessionId",revision=excluded.revision,"pushLastScanAt"=NULL,"updatedAt"=excluded."updatedAt";
   EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','invalid');END;
  END IF;
 ELSIF op='ack' THEN
  IF coalesce(p_payload->>'reminderId','')!~*uuid_pattern THEN RETURN jsonb_build_object('status','invalid');END IF;
  ack_id:=(p_payload->>'reminderId')::uuid;
 END IF;
 current_facts:=scc.personal_maintenance(p_subject,p_session,p_vehicle,'{"action":"list"}'::jsonb);
 IF current_facts->>'status' IS DISTINCT FROM 'ready' OR current_facts->>'periodId' IS DISTINCT FROM pid::text THEN RAISE EXCEPTION 'notification source unavailable';END IF;
 candidates:=scc.a07_candidates(u,p_vehicle,pid,'IN_APP',current_facts);
 UPDATE scc."Reminder" r SET state='CANCELLED',"updatedAt"=statement_timestamp() WHERE r."recipientId"=u AND r.state='PENDING' AND r."dedupeKey" LIKE 'a07:IN_APP:%' AND (
  NOT EXISTS(SELECT 1 FROM scc."NotificationPreference" p WHERE p."userId"=u AND p.channel='IN_APP' AND p.enabled AND p.category=split_part(r."dedupeKey",':',3))
  OR NOT EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" p ON p.id=r."periodId" AND p."vehicleId"=v.id AND p."garageId"=v."garageId" AND p."endedAt" IS NULL JOIN scc."Garage" g ON g.id=v."garageId" JOIN scc."GarageMembership" gm ON gm."garageId"=g.id WHERE v.id=r."vehicleId" AND v.status='ACTIVE' AND g.kind='PERSONAL' AND g."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL)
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
 SELECT jsonb_agg(jsonb_build_object('category',c,'channel',ch,'enabled',coalesce(p.enabled,false),'daysBefore',coalesce(p."daysBefore",ARRAY[30,15,7,1]),'quietStart',p."quietStart",'quietEnd',p."quietEnd",'revision',coalesce(p.revision,0)) ORDER BY ch,array_position(cats,c)) INTO prefs
 FROM unnest(cats) c CROSS JOIN unnest(ARRAY['IN_APP','WEB_PUSH']::scc."NotificationChannel"[]) ch LEFT JOIN scc."NotificationPreference" p ON p."userId"=u AND p.category=c AND p.channel=ch;
 SELECT * INTO device FROM scc."NotificationPreference" WHERE "userId"=u AND category='DEVICE' AND channel='WEB_PUSH';
 SELECT coalesce(jsonb_agg((c-'key'-'scheduleId'-'expiryId'-'warrantyId'-'quiet')||jsonb_build_object('id',r.id,'state',r.state) ORDER BY r.state,r."dueAt",r.id),'[]'::jsonb) INTO result_items
 FROM jsonb_array_elements(candidates) c JOIN scc."Reminder" r ON r."dedupeKey"=c->>'key' AND r."recipientId"=u AND r."vehicleId"=p_vehicle AND r."periodId"=pid WHERE r.state='SENT' OR NOT (c->>'quiet')::boolean;
 RETURN jsonb_build_object('status','ready','vehicleId',p_vehicle,'periodId',pid,'asOf',today,'preferences',prefs,'reminders',result_items,'channel','IN_APP','pushDevice',jsonb_build_object('enabled',coalesce(device.enabled,false),'currentSession',coalesce(device."pushSessionId"=p_session,false),'revision',coalesce(device.revision,0)));
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_notifications(uuid,uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
