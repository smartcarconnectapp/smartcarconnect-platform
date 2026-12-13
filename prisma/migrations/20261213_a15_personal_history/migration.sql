-- A15 first owner-only lifecycle history slice; no live transfer or disclosure.
BEGIN;
CREATE FUNCTION scc.a15_personal_history(p_subject uuid,p_session uuid,p_period uuid,p_include_expenses boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; v uuid; periods jsonb; rows_out jsonb;
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id INTO g FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL FOR SHARE OF ga,gm;
 IF NOT FOUND THEN
  IF p_period IS NULL AND NOT EXISTS(SELECT 1 FROM scc."Garage" WHERE kind='PERSONAL' AND "createdById"=u) THEN RETURN jsonb_build_object('status','ready','periods','[]'::jsonb); END IF;
  RETURN jsonb_build_object('status','denied');
 END IF;
 IF p_period IS NULL THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'vehicleId',p."vehicleId",'startedAt',p."startedAt",'endedAt',p."endedAt",'label',
   CASE WHEN p."endedAt" IS NULL AND ve."garageId"=g THEN coalesce(nullif(ve.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,ve."enteredMake"),coalesce(md.name,ve."enteredModel")),''),'รถของฉัน')
   ELSE 'รถที่สิ้นสุดการครอบครอง · '||right(p."vehicleId"::text,6) END) ORDER BY p."startedAt" DESC,p.id),'[]'::jsonb) INTO periods
  FROM (SELECT * FROM scc."VehicleOwnershipPeriod" WHERE "garageId"=g ORDER BY "startedAt" DESC,id LIMIT 1001) p
  JOIN scc."Vehicle" ve ON ve.id=p."vehicleId" LEFT JOIN scc."VehicleMake" mk ON mk.id=ve."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=ve."modelId";
  IF jsonb_array_length(periods)>1000 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','periods',periods);
 END IF;
 SELECT p."vehicleId" INTO v FROM scc."VehicleOwnershipPeriod" p WHERE p.id=p_period AND p."garageId"=g FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- Only explicitly scoped facts; no identifiers, actors, attachments, notes or transfer disclosure.
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',z.id,'kind',z.kind,'when',z.event_at,'detail',z.detail,'km',z.km,'amount',z.amount,'currency',z.currency,'superseded',z.superseded) ORDER BY z.event_at DESC,z.id),'[]'::jsonb) INTO rows_out
 FROM (
  SELECT * FROM (
   SELECT o.id,'odometer'::text AS kind,o."occurredAt" AS event_at,''::text AS detail,o."valueKm" AS km,NULL::text AS amount,NULL::text AS currency,
    EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id AND c."vehicleId"=v AND c."periodId"=p_period) AS superseded
   FROM scc."OdometerRecord" o WHERE o."vehicleId"=v AND o."periodId"=p_period
   UNION ALL
   SELECT s.id,'service',s."performedAt",s."workType",NULL::int,NULL::text,NULL::text,false FROM scc."ServiceRecord" s WHERE s."vehicleId"=v AND s."periodId"=p_period AND s.status='ACTIVE'
   UNION ALL
   SELECT e.id,'expense',e."occurredAt",c.name,NULL::int,e.amount::text,e.currency::text,false FROM scc."Expense" e JOIN scc."ExpenseCategory" c ON c.id=e."categoryId"
   WHERE p_include_expenses IS TRUE AND e."vehicleId"=v AND e."periodId"=p_period AND e.status='ACTIVE'
  ) facts ORDER BY event_at DESC,id LIMIT 3001
 ) z;
 IF jsonb_array_length(rows_out)>3000 THEN RETURN jsonb_build_object('status','limit'); END IF;
 RETURN jsonb_build_object('status','ready','periodId',p_period,'rows',rows_out);
END $fn$;
REVOKE ALL ON FUNCTION scc.a15_personal_history(uuid,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a15_personal_history(uuid,uuid,uuid,boolean) TO scc_app_login;
-- Explicit reviewed disclosure; immutable snapshot rather than copying canonical facts.
ALTER TABLE scc."VehicleTransfer" ADD COLUMN "disclosureSnapshot" jsonb;
CREATE UNIQUE INDEX a15_one_pending_offer ON scc."VehicleTransfer"("vehicleId") WHERE state='PENDING';
CREATE FUNCTION scc.a15_transfer_snapshot(v uuid,pid uuid,ids jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $snapshot$
 SELECT jsonb_build_object('vehicle',jsonb_build_object('make',coalesce(mk.name,ve."enteredMake"),'model',coalesce(md.name,ve."enteredModel"),'variant',coalesce(vv.code,ve."enteredVariant"),'year',ve."modelYear",'engine',ve."enteredEngine",'transmission',ve."enteredTransmission",'drivetrain',ve."enteredDrivetrain",'type',ve."enteredVehicleType",'makeId',ve."makeId",'modelId',ve."modelId",'variantId',ve."variantId",'enteredMake',ve."enteredMake",'enteredModel',ve."enteredModel",'enteredVariant',ve."enteredVariant"),
 'facts',coalesce((SELECT jsonb_agg(f ORDER BY f->>'kind',f->>'id') FROM (
 SELECT jsonb_build_object('kind','odometer','id',o.id,'when',o."occurredAt",'km',o."valueKm") f FROM scc."OdometerRecord" o
 WHERE o."vehicleId"=v AND o."periodId"=pid AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" c WHERE c."correctionOfId"=o.id) AND ids @> jsonb_build_array(jsonb_build_object('kind','odometer','id',o.id))
 UNION ALL
 SELECT jsonb_build_object('kind','service','id',s.id,'when',s."performedAt",'detail',s."workType") FROM scc."ServiceRecord" s WHERE s."vehicleId"=v AND s."periodId"=pid AND s.status='ACTIVE' AND ids @> jsonb_build_array(jsonb_build_object('kind','service','id',s.id))
 ) q),'[]'::jsonb))
 FROM scc."Vehicle" ve LEFT JOIN scc."VehicleMake" mk ON mk.id=ve."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=ve."modelId" LEFT JOIN scc."VehicleVariant" vv ON vv.id=ve."variantId" WHERE ve.id=v
$snapshot$;
REVOKE ALL ON FUNCTION scc.a15_transfer_snapshot(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a15_transfer(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; act text; v uuid; pid uuid; g uuid; owner_id uuid; target uuid; tid uuid; dest uuid; new_pid uuid; t scc."VehicleTransfer"%ROWTYPE; snap jsonb; ids jsonb; now_at timestamptz; result jsonb;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('list','received','preview','offer','accept','cancel') OR EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'list' THEN ARRAY['action'] WHEN 'received' THEN ARRAY['action','vehicleId'] WHEN 'preview' THEN ARRAY['action','vehicleId','recipientCode','selection'] WHEN 'offer' THEN ARRAY['action','vehicleId','recipientCode','selection','transferId','digest'] WHEN 'accept' THEN ARRAY['action','transferId','digest'] ELSE ARRAY['action','transferId'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 now_at:=clock_timestamp();
 IF act='list' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'direction',CASE WHEN x."fromOwnerId"=u THEN 'outgoing' ELSE 'incoming' END,'state',CASE WHEN x.state='PENDING' AND x."expiresAt"<=now_at THEN 'EXPIRED' ELSE x.state::text END,'expiresAt',x."expiresAt",'snapshot',CASE WHEN x."fromOwnerId"=u OR x.state='COMPLETED' OR (x.state='PENDING' AND x."expiresAt">now_at) THEN x."disclosureSnapshot" ELSE NULL END,'digest',encode(sha256(convert_to(x."disclosureSnapshot"::text,'UTF8')),'hex')) ORDER BY x."createdAt" DESC,x.id),'[]'::jsonb) INTO result
  FROM (SELECT * FROM scc."VehicleTransfer" WHERE ("fromOwnerId"=u OR "targetAccountId"=u) AND "disclosureSnapshot" IS NOT NULL ORDER BY "createdAt" DESC,id LIMIT 201) x;
  IF jsonb_array_length(result)>200 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','transfers',result);
 END IF;
 IF act='received' THEN
  IF coalesce(p->>'vehicleId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  v:=(p->>'vehicleId')::uuid;
  PERFORM 1 FROM scc."Vehicle" ve JOIN scc."Garage" ga ON ga.id=ve."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
  JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
  WHERE ve.id=v AND ve.status='ACTIVE' FOR SHARE OF ve,gm,op;
  IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'acceptedAt',x."approvedAt",'snapshot',x."disclosureSnapshot") ORDER BY x."approvedAt" DESC,x.id),'[]'::jsonb) INTO result
  FROM (SELECT * FROM scc."VehicleTransfer" WHERE "vehicleId"=v AND "targetAccountId"=u AND state='COMPLETED' AND "disclosureSnapshot" IS NOT NULL ORDER BY "approvedAt" DESC,id LIMIT 201) x;
  IF jsonb_array_length(result)>200 THEN RETURN jsonb_build_object('status','limit'); END IF;
  RETURN jsonb_build_object('status','ready','vehicleId',v,'received',result);
 END IF;
 IF act IN ('preview','offer') THEN
  IF coalesce(p->>'vehicleId','')!~*pat OR coalesce(p->>'recipientCode','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  v:=(p->>'vehicleId')::uuid; target:=(p->>'recipientCode')::uuid; ids:=p->'selection';
  IF ids IS NULL OR jsonb_typeof(ids)<>'array' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF jsonb_array_length(ids)>100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(ids) f WHERE jsonb_typeof(f)<>'object') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(ids) f WHERE (SELECT count(*) FROM jsonb_object_keys(f))<>2 OR coalesce(f->>'kind','') NOT IN ('odometer','service') OR coalesce(f->>'id','')!~pat) OR (SELECT count(DISTINCT f) FROM jsonb_array_elements(ids) f)<>jsonb_array_length(ids) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF target=u OR NOT EXISTS(SELECT 1 FROM scc."AppUser" WHERE id=target AND status='ACTIVE' AND "authSubject" IS NOT NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='offer' THEN
   IF coalesce(p->>'transferId','')!~*pat OR coalesce(p->>'digest','')!~'^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   tid:=(p->>'transferId')::uuid;
  END IF;
 ELSE
  IF coalesce(p->>'transferId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
  tid:=(p->>'transferId')::uuid;
  SELECT * INTO t FROM scc."VehicleTransfer" WHERE id=tid AND "disclosureSnapshot" IS NOT NULL AND ((act='accept' AND "targetAccountId"=u) OR (act='cancel' AND "fromOwnerId"=u));
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  v:=t."vehicleId";
 END IF;
 -- Lock the same vehicle row used by canonical writers and family admission.
 SELECT ve."garageId",op.id,ga."createdById" INTO g,pid,owner_id FROM scc."Vehicle" ve JOIN scc."Garage" ga ON ga.id=ve."garageId" AND ga.kind='PERSONAL'
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=ga."createdById" AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 JOIN scc."AppUser" own ON own.id=ga."createdById" AND own.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL WHERE ve.id=v AND ve.status='ACTIVE'
 FOR UPDATE OF ve FOR SHARE OF op,gm FOR SHARE OF own NOWAIT;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
 now_at:=date_trunc('milliseconds',clock_timestamp());
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act IN ('preview','offer') THEN
  IF owner_id<>u THEN RETURN jsonb_build_object('status','denied'); END IF;
  snap:=scc.a15_transfer_snapshot(v,pid,ids);
  IF snap IS NULL OR jsonb_array_length(snap->'facts')<>jsonb_array_length(ids) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  IF act='preview' THEN RETURN jsonb_build_object('status','ready','snapshot',snap,'digest',encode(sha256(convert_to(snap::text,'UTF8')),'hex')); END IF;
  IF encode(sha256(convert_to(snap::text,'UTF8')),'hex') IS DISTINCT FROM p->>'digest' THEN RETURN jsonb_build_object('status','conflict'); END IF;
  SELECT * INTO t FROM scc."VehicleTransfer" WHERE id=tid FOR UPDATE;
  IF FOUND THEN
   IF t."fromOwnerId"=u AND t."targetAccountId"=target AND t."vehicleId"=v AND t."periodId"=pid AND t."disclosureSnapshot"=snap AND t.state='PENDING' AND t."expiresAt">now_at THEN RETURN jsonb_build_object('status','ready','state','PENDING'); END IF;
   RETURN jsonb_build_object('status','conflict');
  END IF;
 ELSE
  SELECT * INTO t FROM scc."VehicleTransfer" WHERE id=tid FOR UPDATE;
  IF NOT FOUND OR t."disclosureSnapshot" IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF act='cancel' THEN
   IF t."fromOwnerId"<>u THEN RETURN jsonb_build_object('status','denied'); END IF;
   IF t.state='CANCELLED' THEN RETURN jsonb_build_object('status','ready','state','CANCELLED'); END IF;
   IF t.state<>'PENDING' THEN RETURN jsonb_build_object('status','conflict'); END IF;
   UPDATE scc."VehicleTransfer" SET state='CANCELLED',"updatedAt"=now_at WHERE id=tid;
   RETURN jsonb_build_object('status','ready','state','CANCELLED');
  END IF;
  IF t."targetAccountId"<>u OR encode(sha256(convert_to(t."disclosureSnapshot"::text,'UTF8')),'hex') IS DISTINCT FROM p->>'digest' THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF t.state='COMPLETED' THEN RETURN jsonb_build_object('status','ready','state','COMPLETED'); END IF;
  IF t.state<>'PENDING' OR t."expiresAt"<=now_at OR t."fromOwnerId"<>owner_id OR t."periodId"<>pid OR u=owner_id THEN RETURN jsonb_build_object('status','conflict'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',f->>'kind','id',f->>'id')),'[]'::jsonb) INTO ids FROM jsonb_array_elements(t."disclosureSnapshot"->'facts') f;
  snap:=scc.a15_transfer_snapshot(v,pid,ids);
  IF snap IS DISTINCT FROM t."disclosureSnapshot" THEN RETURN jsonb_build_object('status','conflict'); END IF;
 END IF;
 -- Fail closed: no orphaned temporary evidence, no silent private identifier loss or inheritance.
 IF EXISTS(SELECT 1 FROM scc."Attachment" a WHERE a."vehicleId"=v AND a."periodId"=pid AND a."evidenceState" IN ('RESERVED','READY','CONFIRMED_PENDING_DELETE','REMOVAL_PENDING_DELETE')) THEN RETURN jsonb_build_object('status','blocked','reason','pending_evidence'); END IF;
 IF EXISTS(SELECT 1 FROM scc."VehiclePrivateIdentifier" WHERE "vehicleId"=v AND ("registrationCiphertext" IS NOT NULL OR "vinCiphertext" IS NOT NULL)) THEN RETURN jsonb_build_object('status','blocked','reason','private_identifiers'); END IF;
 IF EXISTS(SELECT 1 FROM scc."SupportAccessGrant" WHERE "vehicleId"=v AND "periodId"=pid AND state IN ('PENDING','ACTIVE')) OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "vehicleId"=v AND "periodId"=pid AND "revokedAt" IS NULL AND ("endsAt" IS NULL OR "endsAt">now_at)) THEN RETURN jsonb_build_object('status','blocked','reason','active_external_access'); END IF;
 IF act='offer' THEN
  UPDATE scc."VehicleTransfer" SET state='EXPIRED',"updatedAt"=now_at WHERE "vehicleId"=v AND state='PENDING' AND "expiresAt"<=now_at;
  IF EXISTS(SELECT 1 FROM scc."VehicleTransfer" WHERE "vehicleId"=v AND state='PENDING') THEN RETURN jsonb_build_object('status','conflict'); END IF;
  INSERT INTO scc."VehicleTransfer"(id,"vehicleId","periodId","fromOwnerId","targetAccountId",state,"expiresAt","disclosureSnapshot","updatedAt") VALUES(tid,v,pid,u,target,'PENDING',now_at+interval '48 hours',snap,now_at);
  INSERT INTO scc."TransferOdometerDisclosure"(id,"vehicleId","periodId","transferId","odometerRecordId","updatedAt") SELECT gen_random_uuid(),v,pid,tid,(f->>'id')::uuid,now_at FROM jsonb_array_elements(snap->'facts') f WHERE f->>'kind'='odometer';
  INSERT INTO scc."TransferServiceDisclosure"(id,"vehicleId","periodId","transferId","serviceRecordId","updatedAt") SELECT gen_random_uuid(),v,pid,tid,(f->>'id')::uuid,now_at FROM jsonb_array_elements(snap->'facts') f WHERE f->>'kind'='service';
  RETURN jsonb_build_object('status','ready','state','PENDING');
 END IF;
 -- Recipient account row is locked above; personal garage creation follows established contract.
 SELECT id INTO dest FROM scc."Garage" WHERE "createdById"=u AND kind='PERSONAL';
 IF dest IS NOT NULL THEN
  PERFORM 1 FROM scc."GarageMembership" WHERE "garageId"=dest AND "userId"=u AND role='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 IF now_at<=(SELECT "startedAt" FROM scc."VehicleOwnershipPeriod" WHERE id=pid) THEN RETURN jsonb_build_object('status','conflict'); END IF;
 IF dest IS NULL THEN
  dest:=gen_random_uuid();
  INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(dest,'PERSONAL','โรงรถของฉัน',u,now_at);
  INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),dest,u,'OWNER',now_at);
 END IF;
 UPDATE scc."VehicleMembership" SET status='REVOKED',"revokedAt"=now_at,"updatedAt"=now_at WHERE "vehicleId"=v AND status<>'REVOKED';
 UPDATE scc."Reminder" SET state='CANCELLED',"updatedAt"=now_at WHERE "vehicleId"=v AND "periodId"=pid AND state='PENDING';
 UPDATE scc."UserPreference" SET "lastVehicleId"=NULL,"updatedAt"=now_at WHERE "lastVehicleId"=v;
 UPDATE scc."VehicleOwnershipPeriod" SET "endedAt"=now_at,"updatedAt"=now_at WHERE id=pid AND "endedAt" IS NULL;
 new_pid:=gen_random_uuid();
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(new_pid,v,dest,now_at,now_at);
 UPDATE scc."Vehicle" SET "garageId"=dest,nickname=NULL,"updatedAt"=now_at WHERE id=v;
 UPDATE scc."VehicleTransfer" SET state='COMPLETED',"approvedAt"=now_at,"updatedAt"=now_at WHERE id=tid;
 INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","safeMetadata","updatedAt") VALUES(gen_random_uuid(),u,'A15_TRANSFER_COMPLETED','VehicleTransfer',tid::text,now_at,jsonb_build_object('vehicleId',v,'oldPeriodId',pid,'newPeriodId',new_pid),now_at);
 RETURN jsonb_build_object('status','ready','state','COMPLETED');
END $fn$;
REVOKE ALL ON FUNCTION scc.a15_transfer(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a15_transfer(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
