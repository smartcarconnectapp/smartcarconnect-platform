-- M88 provider renewal notification, separate recipient acknowledgement; no GPS / M45.
BEGIN;
CREATE TABLE scc."RenewalPushSubscription"(
 "endpoint" text PRIMARY KEY CHECK(length(endpoint) BETWEEN 20 AND 2048),
 "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "sessionId" uuid NOT NULL,
 "vapidKey" text NOT NULL CHECK(length("vapidKey")=87),
 "registeredAt" timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX "RenewalPushSubscription_userId_idx" ON scc."RenewalPushSubscription"("userId");
CREATE TABLE scc."ProviderRenewalNotice"(
 "providerId" uuid NOT NULL REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT,
 "periodId" uuid NOT NULL REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE RESTRICT,
 "recipientId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "actorId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT,
 "documentType" text NOT NULL CHECK("documentType" IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')),
 "expiresOn" date NOT NULL,
 "batchId" uuid NOT NULL,
 "requestedAt" timestamptz NOT NULL DEFAULT now(),
 "dispatchStartedAt" timestamptz,
 "outcome" text NOT NULL DEFAULT 'pending' CHECK(outcome IN ('pending','accepted','unconfirmed')),
 "acceptedAt" timestamptz,
 "acknowledgedAt" timestamptz,
 PRIMARY KEY("providerId","periodId","documentType","expiresOn"),
 CHECK((outcome='accepted')=("acceptedAt" IS NOT NULL))
);
CREATE INDEX "ProviderRenewalNotice_recipient_idx" ON scc."ProviderRenewalNotice"("recipientId","requestedAt" DESC);
CREATE INDEX "ProviderRenewalNotice_batch_idx" ON scc."ProviderRenewalNotice"("batchId");
ALTER TABLE scc."RenewalPushSubscription" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."RenewalPushSubscription" FORCE ROW LEVEL SECURITY;
ALTER TABLE scc."ProviderRenewalNotice" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."ProviderRenewalNotice" FORCE ROW LEVEL SECURITY;
CREATE POLICY renewal_push_migration ON scc."RenewalPushSubscription" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
CREATE POLICY renewal_notice_migration ON scc."ProviderRenewalNotice" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON TABLE scc."RenewalPushSubscription",scc."ProviderRenewalNotice" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- A provider must still have current COMPLIANCE read rights. The recipient is the exact current canonical garage owner, never a provisional intake/contact or driver.
CREATE FUNCTION scc.renewal_notice_target(pr uuid,per uuid)
RETURNS TABLE(recipient uuid,vehicle uuid,provider_name text,vehicle_name text,tax date,compulsory date,insurance date)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $f$
 SELECT g."createdById",v.id,sp.name::text,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),''),'รถของคุณ'),e.tax,e.compulsory,e.insurance
 FROM scc."VehicleOwnershipPeriod" p JOIN scc."Vehicle" v ON v.id=p."vehicleId" AND v."garageId"=p."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=v."garageId" AND scc.a17_vehicle_owner_admission(g.id,g."createdById")
 JOIN scc."AppUser" u ON u.id=g."createdById" AND u.status='ACTIVE'
 JOIN scc."ServiceProvider" sp ON sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED'
 JOIN scc."Garage" pg ON pg.id=sp."organizationGarageId" AND pg.kind='ORGANIZATION' JOIN scc."GarageMembership" pm ON pm."garageId"=pg.id AND pm."userId"=pg."createdById" AND pm.role='OWNER' AND pm.status='ACTIVE' AND pm."revokedAt" IS NULL JOIN scc."AppUser" pa ON pa.id=pg."createdById" AND pa.status='ACTIVE'
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 CROSS JOIN LATERAL(SELECT min(d."expiresOn") FILTER(WHERE d.type='ROAD_TAX') tax,min(d."expiresOn") FILTER(WHERE d.type='COMPULSORY_INSURANCE') compulsory,min(d."expiresOn") FILTER(WHERE d.type='VOLUNTARY_INSURANCE') insurance
 FROM scc."VehicleDocumentExpiry" d WHERE d."periodId"=p.id AND d."vehicleId"=v.id AND d.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=d.id AND n.status='ACTIVE')) e
 WHERE p.id=per AND p."endedAt" IS NULL AND (
 EXISTS(SELECT 1 FROM scc."ProviderVehicleLink" l WHERE l."providerId"=pr AND l."vehicleId"=v.id AND l."periodId"=p.id AND l.status='ACTIVE' AND l."revokedAt" IS NULL AND 'COMPLIANCE'=ANY(l."readCategories"))
 OR EXISTS(SELECT 1 FROM scc."ProviderOrganizationGrant" a JOIN scc."FleetOrganization" f ON f.id=a."organizationId" AND f.status='ACTIVE' WHERE a."providerId"=pr AND f."garageId"=g.id AND a.status='ACTIVE' AND a."revokedAt" IS NULL AND 'COMPLIANCE'=ANY(a."readCategories")))
$f$;
REVOKE ALL ON FUNCTION scc.renewal_notice_target(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.renewal_notice_status(pr uuid,per uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $f$
 SELECT jsonb_build_object('ready',EXISTS(SELECT 1 FROM scc."RenewalPushSubscription" s JOIN scc."AppUser" u ON u.id=s."userId" WHERE s."userId"=t.recipient AND scc_auth_private.is_live_session(u."authSubject",s."sessionId")),
 'tax', (SELECT jsonb_build_object('outcome',CASE WHEN n.outcome='pending' AND n."requestedAt"<statement_timestamp()-interval '1 minute' THEN 'unconfirmed' ELSE n.outcome END,'acceptedAt',n."acceptedAt",'acknowledgedAt',n."acknowledgedAt") FROM scc."ProviderRenewalNotice" n WHERE n."providerId"=pr AND n."periodId"=per AND n."recipientId"=t.recipient AND n."documentType"='ROAD_TAX' AND n."expiresOn"=t.tax),
 'compulsory',(SELECT jsonb_build_object('outcome',CASE WHEN n.outcome='pending' AND n."requestedAt"<statement_timestamp()-interval '1 minute' THEN 'unconfirmed' ELSE n.outcome END,'acceptedAt',n."acceptedAt",'acknowledgedAt',n."acknowledgedAt") FROM scc."ProviderRenewalNotice" n WHERE n."providerId"=pr AND n."periodId"=per AND n."recipientId"=t.recipient AND n."documentType"='COMPULSORY_INSURANCE' AND n."expiresOn"=t.compulsory),
 'insurance',(SELECT jsonb_build_object('outcome',CASE WHEN n.outcome='pending' AND n."requestedAt"<statement_timestamp()-interval '1 minute' THEN 'unconfirmed' ELSE n.outcome END,'acceptedAt',n."acceptedAt",'acknowledgedAt',n."acknowledgedAt") FROM scc."ProviderRenewalNotice" n WHERE n."providerId"=pr AND n."periodId"=per AND n."recipientId"=t.recipient AND n."documentType"='VOLUNTARY_INSURANCE' AND n."expiresOn"=t.insurance)) FROM scc.renewal_notice_target(pr,per) t
$f$;
REVOKE ALL ON FUNCTION scc.renewal_notice_status(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.renewal_notice_action(sub uuid,sid uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $f$
DECLARE u uuid; act text; ep text; vk text; pr uuid; per uuid; key text; dt text; expiry date; types text[]; batch uuid; target record; tasks jsonb; n integer; result text; uuidrx constant text:='^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(sub,sid),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=sub AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(sub,sid),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p->>'action';
 IF act IN ('status','register','revoke') THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','endpoint','vapidKey')) THEN RETURN '{"status":"invalid"}'; END IF;
  ep:=p->>'endpoint';vk:=p->>'vapidKey';
  IF (ep IS NULL AND act<>'status') OR (ep IS NOT NULL AND (length(ep)>2048 OR ep !~ '^https://(fcm[.]googleapis[.]com/fcm/send/|updates[.]push[.]services[.]mozilla[.]com/wpush/v2/|web[.]push[.]apple[.]com/)[A-Za-z0-9_:/.-]+$')) OR (act<>'revoke' AND coalesce(vk,'') !~ '^[A-Za-z0-9_-]{87}$') THEN RETURN '{"status":"invalid"}'; END IF;
  IF act='register' THEN
   PERFORM pg_advisory_xact_lock(hashtextextended('renewal-sub:'||u::text,0));
   DELETE FROM scc."RenewalPushSubscription" s WHERE s."userId"=u AND NOT scc_auth_private.is_live_session(sub,s."sessionId");
   IF EXISTS(SELECT 1 FROM scc."RenewalPushSubscription" s WHERE s.endpoint=ep AND s."userId"<>u) OR (NOT EXISTS(SELECT 1 FROM scc."RenewalPushSubscription" s WHERE s.endpoint=ep) AND (SELECT count(*) FROM scc."RenewalPushSubscription" s WHERE s."userId"=u)>=3) THEN RETURN '{"status":"conflict"}'; END IF;
   INSERT INTO scc."RenewalPushSubscription"(endpoint,"userId","sessionId","vapidKey") VALUES(ep,u,sid,vk)
   ON CONFLICT(endpoint) DO UPDATE SET "sessionId"=sid,"vapidKey"=vk,"registeredAt"=clock_timestamp() WHERE scc."RenewalPushSubscription"."userId"=u;
   IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
  ELSIF act='revoke' THEN DELETE FROM scc."RenewalPushSubscription" s WHERE s.endpoint=ep AND s."userId"=u;
  END IF;
  RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT 1 FROM scc."RenewalPushSubscription" s WHERE s.endpoint=ep AND s."userId"=u AND s."sessionId"=sid AND s."vapidKey"=vk));
 END IF;
 IF act='inbox' THEN
  IF p<> '{"action":"inbox"}'::jsonb THEN RETURN '{"status":"invalid"}'; END IF;
  RETURN jsonb_build_object('status','ready','events',coalesce((SELECT jsonb_agg(x ORDER BY x->>'acknowledgedAt' NULLS FIRST,x->>'requestedAt' DESC) FROM (
    SELECT jsonb_build_object('id',n."batchId",'providerName',t.provider_name,'vehicleName',t.vehicle_name,'types',array_agg(n."documentType" ORDER BY n."documentType"),'expiresOn',n."expiresOn",'requestedAt',min(n."requestedAt"),'acknowledgedAt',min(n."acknowledgedAt")) x
    FROM scc."ProviderRenewalNotice" n CROSS JOIN LATERAL scc.renewal_notice_target(n."providerId",n."periodId") t
    WHERE n."recipientId"=u AND t.recipient=u AND n."expiresOn"=CASE n."documentType" WHEN 'ROAD_TAX' THEN t.tax WHEN 'COMPULSORY_INSURANCE' THEN t.compulsory ELSE t.insurance END
    GROUP BY n."batchId",t.provider_name,t.vehicle_name,n."expiresOn" ORDER BY min(n."acknowledgedAt") NULLS FIRST,min(n."requestedAt") DESC LIMIT 50) a),'[]'::jsonb));
 END IF;
 IF act='ack' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','id')) OR coalesce(p->>'id','') !~ uuidrx THEN RETURN '{"status":"invalid"}'; END IF;
  batch:=(p->>'id')::uuid;
  UPDATE scc."ProviderRenewalNotice" n SET "acknowledgedAt"=clock_timestamp() WHERE n."batchId"=batch AND n."recipientId"=u AND n."acknowledgedAt" IS NULL AND EXISTS(SELECT 1 FROM scc.renewal_notice_target(n."providerId",n."periodId") t WHERE t.recipient=u AND n."expiresOn"=CASE n."documentType" WHEN 'ROAD_TAX' THEN t.tax WHEN 'COMPULSORY_INSURANCE' THEN t.compulsory ELSE t.insurance END);
  GET DIAGNOSTICS n=ROW_COUNT;
  IF NOT EXISTS(SELECT 1 FROM scc."ProviderRenewalNotice" x CROSS JOIN LATERAL scc.renewal_notice_target(x."providerId",x."periodId") t WHERE x."batchId"=batch AND x."recipientId"=u AND t.recipient=u AND x."acknowledgedAt" IS NOT NULL AND x."expiresOn"=CASE x."documentType" WHEN 'ROAD_TAX' THEN t.tax WHEN 'COMPULSORY_INSURANCE' THEN t.compulsory ELSE t.insurance END) THEN RETURN '{"status":"denied"}'; END IF;
  IF n>0 THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'PROVIDER_RENEWAL_ACK','ProviderRenewalNotice',batch::text,clock_timestamp(),clock_timestamp()); END IF;
  RETURN jsonb_build_object('status','ready','id',batch,'acknowledgedAt',(SELECT min(n."acknowledgedAt") FROM scc."ProviderRenewalNotice" n WHERE n."batchId"=batch AND n."recipientId"=u));
 END IF;
 IF act NOT IN ('send','dispatch','finish') OR act IS NULL THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p->>'providerId','') !~ uuidrx THEN RETURN '{"status":"invalid"}'; END IF;
 pr:=(p->>'providerId')::uuid;
 PERFORM 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=u JOIN scc."GarageMembership" m ON m."garageId"=g.id AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,m;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(sub,sid),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF act='send' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','providerId','key','documentType','expiresOn','vapidKey')) THEN RETURN '{"status":"invalid"}'; END IF;
  key:=p->>'key';dt:=p->>'documentType';vk:=p->>'vapidKey';
  IF coalesce(key,'') !~ ('^[LO]:'||substring(uuidrx from 2)) OR coalesce(dt,'') NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','TAX_AND_COMPULSORY') OR coalesce(p->>'expiresOn','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR coalesce(vk,'') !~ '^[A-Za-z0-9_-]{87}$' THEN RETURN '{"status":"invalid"}'; END IF;
  BEGIN expiry:=(p->>'expiresOn')::date; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN '{"status":"invalid"}'; END;
  IF left(key,2)='L:' THEN SELECT l."periodId" INTO per FROM scc."ProviderVehicleLink" l WHERE l.id=substring(key from 3)::uuid AND l."providerId"=pr AND l.status='ACTIVE' AND l."revokedAt" IS NULL AND 'COMPLIANCE'=ANY(l."readCategories") FOR SHARE;
  ELSE SELECT o.id INTO per FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" o ON o."vehicleId"=v.id AND o."garageId"=v."garageId" AND o."endedAt" IS NULL JOIN scc."FleetOrganization" f ON f."garageId"=v."garageId" AND f.status='ACTIVE' JOIN scc."ProviderOrganizationGrant" g ON g."organizationId"=f.id AND g."providerId"=pr AND g.status='ACTIVE' AND g."revokedAt" IS NULL WHERE v.id=substring(key from 3)::uuid AND v.status='ACTIVE' FOR SHARE OF v,o,g,f; END IF;
  IF per IS NULL THEN RETURN '{"status":"denied"}'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('renewal:'||pr::text||':'||per::text,0));
  SELECT * INTO target FROM scc.renewal_notice_target(pr,per);
  IF NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
  IF expiry>(now() AT TIME ZONE 'Asia/Bangkok')::date+90 THEN RETURN '{"status":"conflict"}'; END IF;
  types:=CASE WHEN dt='TAX_AND_COMPULSORY' THEN ARRAY['ROAD_TAX','COMPULSORY_INSURANCE'] ELSE ARRAY[dt] END;
  IF EXISTS(SELECT 1 FROM unnest(types) t WHERE expiry IS DISTINCT FROM CASE t WHEN 'ROAD_TAX' THEN target.tax WHEN 'COMPULSORY_INSURANCE' THEN target.compulsory ELSE target.insurance END) THEN RETURN '{"status":"conflict"}'; END IF;
  IF NOT EXISTS(SELECT 1 FROM scc."RenewalPushSubscription" s JOIN scc."AppUser" a ON a.id=s."userId" WHERE s."userId"=target.recipient AND s."vapidKey"=vk AND scc_auth_private.is_live_session(a."authSubject",s."sessionId")) THEN RETURN jsonb_build_object('status','ready','notRegistered',true,'notices',scc.renewal_notice_status(pr,per)); END IF;
  batch:=gen_random_uuid();
  INSERT INTO scc."ProviderRenewalNotice"("providerId","periodId","recipientId","actorId","documentType","expiresOn","batchId") SELECT pr,per,target.recipient,u,t,expiry,batch FROM unnest(types) t ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n=ROW_COUNT;
  RETURN jsonb_build_object('status','ready','batchId',CASE WHEN n>0 THEN batch END,'notices',scc.renewal_notice_status(pr,per));
 END IF;
 -- Internal dispatch/finish only: HTTP never accepts these actions from clients.
 IF coalesce(p->>'id','') !~ uuidrx THEN RETURN '{"status":"invalid"}'; END IF;
 batch:=(p->>'id')::uuid;
 SELECT n."periodId" INTO per FROM scc."ProviderRenewalNotice" n WHERE n."batchId"=batch AND n."providerId"=pr AND n."actorId"=u LIMIT 1;
 IF per IS NULL THEN RETURN '{"status":"denied"}'; END IF;
 IF act='dispatch' THEN
  vk:=p->>'vapidKey';
  IF coalesce(vk,'') !~ '^[A-Za-z0-9_-]{87}$' THEN RETURN '{"status":"invalid"}'; END IF;
  UPDATE scc."ProviderRenewalNotice" n SET "dispatchStartedAt"=clock_timestamp() WHERE n."batchId"=batch AND n."providerId"=pr AND n."actorId"=u AND n."dispatchStartedAt" IS NULL AND n.outcome='pending' AND n."requestedAt">clock_timestamp()-interval '1 minute';
  IF NOT FOUND THEN RETURN '{"status":"conflict"}'; END IF;
  SELECT coalesce(jsonb_agg(s.endpoint),'[]'::jsonb) INTO tasks FROM scc."RenewalPushSubscription" s JOIN scc."AppUser" a ON a.id=s."userId"
  WHERE s."vapidKey"=vk AND scc_auth_private.is_live_session(a."authSubject",s."sessionId") AND EXISTS(SELECT 1 FROM scc."ProviderRenewalNotice" n CROSS JOIN LATERAL scc.renewal_notice_target(pr,per) t WHERE n."batchId"=batch AND n."recipientId"=s."userId" AND t.recipient=s."userId" AND n."expiresOn"=CASE n."documentType" WHEN 'ROAD_TAX' THEN t.tax WHEN 'COMPULSORY_INSURANCE' THEN t.compulsory ELSE t.insurance END);
  RETURN jsonb_build_object('status','ready','endpoints',tasks);
 END IF;
 result:=p->>'outcome';
 IF coalesce(result,'') NOT IN ('accepted','unconfirmed') THEN RETURN '{"status":"invalid"}'; END IF;
 UPDATE scc."ProviderRenewalNotice" n SET outcome=result,"acceptedAt"=CASE WHEN result='accepted' THEN clock_timestamp() END WHERE n."batchId"=batch AND n."providerId"=pr AND n."actorId"=u AND n."dispatchStartedAt" IS NOT NULL AND n.outcome='pending';
 RETURN jsonb_build_object('status','ready','notices',scc.renewal_notice_status(pr,per));
END $f$;
REVOKE ALL ON FUNCTION scc.renewal_notice_action(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.renewal_notice_action(uuid,uuid,jsonb) TO scc_app_login;

CREATE OR REPLACE FUNCTION scc.provider_customer_rows(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $rows$
DECLARE u uuid; pr uuid; d text; q text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; horizon integer; after_date date; after_key text; result jsonb; cursor_out jsonb; page_size integer:=100; act text; target_key text; doc_type text; dt text; doc_types text[]; expected_expiry date; target_kind text; target_id uuid; current_expiry date; contacted boolean; changed integer:=0;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('customerRows','customerFollowup') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE act WHEN 'customerRows' THEN ARRAY['action','providerId','due','query','after','pageSize'] ELSE ARRAY['action','providerId','key','documentType','expiresOn','contacted'] END)) THEN RETURN '{"status":"invalid"}'; END IF;
 IF act='customerRows' AND p ? 'pageSize' THEN IF jsonb_typeof(p->'pageSize') IS DISTINCT FROM 'number' OR p->>'pageSize' NOT IN ('50','100') THEN RETURN '{"status":"invalid"}'; END IF; page_size:=(p->>'pageSize')::integer; END IF;
 IF act='customerFollowup' THEN
  target_key:=p->>'key';doc_type:=p->>'documentType';
  IF coalesce(target_key,'') !~ '^[LIO]:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR doc_type IS NULL OR doc_type NOT IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','TAX_AND_COMPULSORY') OR jsonb_typeof(p->'contacted') IS DISTINCT FROM 'boolean' OR coalesce(p->>'expiresOn','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN '{"status":"invalid"}'; END IF;
  BEGIN expected_expiry:=(p->>'expiresOn')::date; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN '{"status":"invalid"}'; END; contacted:=(p->>'contacted')::boolean; doc_types:=CASE WHEN doc_type='TAX_AND_COMPULSORY' THEN ARRAY['ROAD_TAX','COMPULSORY_INSURANCE'] ELSE ARRAY[doc_type] END; page_size:=1;
 END IF;
 IF coalesce(p->>'providerId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN '{"status":"invalid"}'; END IF;
 pr:=(p->>'providerId')::uuid;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) e WHERE e.key IN ('due','query') AND (jsonb_typeof(e.value)<>'string' OR length(e.value#>>'{}')>120 OR e.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN '{"status":"invalid"}'; END IF;
 d:=CASE WHEN act='customerFollowup' THEN 'ALL' ELSE coalesce(p->>'due','DUE90') END;q:=nullif(lower(btrim(p->>'query')),'');
 IF d NOT IN ('ALL','OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90') THEN RETURN '{"status":"invalid"}'; END IF;
 IF d LIKE 'DUE%' THEN horizon:=substring(d from 4)::int; END IF;
 IF p->'after' IS NOT NULL AND p->'after'<>'null'::jsonb THEN
  IF jsonb_typeof(p->'after')<>'object' OR coalesce(p->'after'->>'key','') !~ '^[LIO]:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p->'after'->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN '{"status":"invalid"}'; END IF;
  BEGIN after_date:=(p->'after'->>'date')::date;after_key:=p->'after'->>'key'; EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN '{"status":"invalid"}'; END;
 END IF;
 PERFORM 1 FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION' AND g."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,gm;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 -- A follow-up marker is provider-local; it neither changes a document nor grants access.
 IF act='customerFollowup' THEN
  IF left(target_key,2)='I:' THEN
   PERFORM 1 FROM scc."ProviderVehicleIntake" i WHERE i.id=substring(target_key from 3)::uuid AND i."providerId"=pr AND i.state IN ('DRAFT','INVITED') FOR SHARE;
  ELSIF left(target_key,2)='L:' THEN
   PERFORM 1 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL WHERE l.id=substring(target_key from 3)::uuid AND l."providerId"=pr AND l.status='ACTIVE' FOR SHARE OF l,v,op;
  ELSE
   PERFORM 1 FROM scc."ProviderOrganizationGrant" g JOIN scc."FleetOrganization" f ON f.id=g."organizationId" AND f.status='ACTIVE' JOIN scc."Vehicle" v ON v."garageId"=f."garageId" AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL WHERE v.id=substring(target_key from 3)::uuid AND g."providerId"=pr AND g.status='ACTIVE' AND g."revokedAt" IS NULL FOR SHARE OF g,f,v,op;
   IF FOUND THEN PERFORM 1 FROM scc."ProviderVehicleLink" l WHERE l."providerId"=pr AND l."vehicleId"=substring(target_key from 3)::uuid AND l.status='ACTIVE' FOR SHARE; ELSE RETURN '{"status":"denied"}'; END IF;
  END IF;
  IF left(target_key,2)<>'O:' AND NOT FOUND THEN RETURN '{"status":"denied"}'; END IF;
 END IF;
 WITH org_vehicles AS (
 SELECT g.id grant_id,g."readCategories" read_categories,g."organizationId" org_id,f."displayName" owner_name,v.id vehicle_id,op.id period_id,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),'')) vehicle_name,concat_ws(' ',v.nickname,coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text) search_name
 FROM scc."ProviderOrganizationGrant" g JOIN scc."FleetOrganization" f ON f.id=g."organizationId" AND f.status='ACTIVE'
 JOIN scc."Garage" ga ON ga.id=f."garageId" AND ga.kind='ORGANIZATION' AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById")
 JOIN scc."Vehicle" v ON v."garageId"=ga.id AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE g."providerId"=pr AND g.status='ACTIVE' AND g."revokedAt" IS NULL
 ), base AS (
 SELECT 'L:'||l.id::text AS key,l.id AS id,'LINK'::text AS kind,l.status::text AS state,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),'')) END AS vehicle_name,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN CASE WHEN og.kind='ORGANIZATION' THEN f."displayName" WHEN l."ownerNameConsent" THEN ou."displayName" END END AS owner_name,
 l."customerGroup" AS customer_group, exp.tax,exp.compulsory,exp.insurance,NULL::uuid AS grant_id,l.id AS direct_link_id,NULL::uuid AS vehicle_id,l."customerOwnerName" AS customer_owner_name,CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN concat_ws(' ',v.nickname,coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text) END AS search_name,'PERIOD'::text AS scope_kind,op.id AS scope_id
 FROM scc."ProviderVehicleLink" l
 JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 LEFT JOIN scc."FleetOrganization" f ON f."garageId"=og.id
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 LEFT JOIN LATERAL (
 SELECT min(e."expiresOn") FILTER(WHERE e.type='ROAD_TAX') AS tax,min(e."expiresOn") FILTER(WHERE e.type='COMPULSORY_INSURANCE') AS compulsory,min(e."expiresOn") FILTER(WHERE e.type='VOLUNTARY_INSURANCE') AS insurance
 FROM scc."VehicleDocumentExpiry" e WHERE l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE'
 AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')
 ) exp ON true
 WHERE l."providerId"=pr AND NOT EXISTS(SELECT 1 FROM org_vehicles o WHERE o.vehicle_id=v.id AND o.period_id=op.id) AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 UNION ALL
 SELECT 'I:'||i.id::text,i.id,'INTAKE',CASE WHEN i.state='INVITED' AND i."expiresAt"<=clock_timestamp() THEN 'EXPIRED' WHEN i.state='DRAFT' AND EXISTS(SELECT 1 FROM scc."ProviderOwnerInviteLink" l WHERE l."intakeId"=i.id AND l."snapshotAt"=i."updatedAt" AND l."snapshotHash"=scc.provider_owner_intake_snapshot(i) AND l."revokedAt" IS NULL AND l."consumedAt" IS NULL AND l."expiresAt">clock_timestamp()) THEN 'INVITED' WHEN i.state='DRAFT' AND EXISTS(SELECT 1 FROM scc."ProviderOwnerInviteLink" l WHERE l."intakeId"=i.id AND l."snapshotAt"=i."updatedAt" AND l."snapshotHash"=scc.provider_owner_intake_snapshot(i) AND l."revokedAt" IS NULL AND l."consumedAt" IS NULL AND l."expiresAt"<=clock_timestamp()) THEN 'EXPIRED' ELSE i.state::text END,
 coalesce(i."vehicleName",nullif(concat_ws(' ',i.make,i.model,i."modelYear"::text),'')),i."ownerName",i."customerGroup",i."taxExpiresOn",i."compulsoryExpiresOn",i."insuranceExpiresOn",NULL::uuid,NULL::uuid,NULL::uuid,i."ownerName",concat_ws(' ',i."vehicleName",i.make,i.model,i."modelYear"::text),'INTAKE'::text,i.id
 FROM scc."ProviderVehicleIntake" i WHERE i."providerId"=pr AND i.state IN ('DRAFT','INVITED')
 UNION ALL
 SELECT 'O:'||o.vehicle_id::text,o.vehicle_id,'ORG','ACTIVE',o.vehicle_name,o.owner_name,l."customerGroup",exp.tax,exp.compulsory,exp.insurance,o.grant_id,l.id,o.vehicle_id,l."customerOwnerName",o.search_name,'PERIOD'::text,o.period_id
 FROM org_vehicles o LEFT JOIN scc."ProviderVehicleLink" l ON l."providerId"=pr AND l."vehicleId"=o.vehicle_id AND l."periodId"=o.period_id AND l.status='ACTIVE' AND l."revokedAt" IS NULL
 LEFT JOIN LATERAL (SELECT min(e."expiresOn") FILTER(WHERE e.type='ROAD_TAX') AS tax,min(e."expiresOn") FILTER(WHERE e.type='COMPULSORY_INSURANCE') AS compulsory,min(e."expiresOn") FILTER(WHERE e.type='VOLUNTARY_INSURANCE') AS insurance FROM scc."VehicleDocumentExpiry" e
 WHERE ('COMPLIANCE'=ANY(o.read_categories) OR 'COMPLIANCE'=ANY(l."readCategories")) AND e."vehicleId"=o.vehicle_id AND e."periodId"=o.period_id AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) exp ON true
 ), filtered AS (
 SELECT *,coalesce(least(tax,compulsory,insurance),'9999-12-31'::date) AS sort_date FROM base
 WHERE (target_key IS NULL OR key=target_key) AND (q IS NULL OR strpos(lower(concat_ws(' ',vehicle_name,owner_name,customer_group,customer_owner_name,search_name)),q)>0)
 AND (d='ALL' OR (d='OVERDUE' AND (tax<today OR compulsory<today OR insurance<today))
 OR (horizon IS NOT NULL AND (tax<=today+horizon OR compulsory<=today+horizon OR insurance<=today+horizon)))
 ), page AS (
 SELECT * FROM filtered WHERE after_key IS NULL OR (sort_date,key)>(after_date,after_key) ORDER BY sort_date,key LIMIT (page_size+1)
 ), visible AS (SELECT * FROM page ORDER BY sort_date,key LIMIT page_size)
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',key,'id',id,'kind',kind,'state',state,'vehicleName',vehicle_name,'ownerName',coalesce(owner_name,customer_owner_name),'tax',tax,'compulsory',compulsory,'insurance',insurance,'grantId',grant_id,'directLinkId',direct_link_id,'vehicleId',vehicle_id,'renewalNotices',CASE WHEN scope_kind='PERIOD' AND state='ACTIVE' THEN scc.renewal_notice_status(pr,scope_id) END,'followups',jsonb_build_object('tax',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'ROAD_TAX',tax),'compulsory',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'COMPULSORY_INSURANCE',compulsory),'insurance',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'VOLUNTARY_INSURANCE',insurance))) ORDER BY sort_date,key),'[]'::jsonb),
 CASE WHEN (SELECT count(*) FROM page)>page_size THEN (SELECT jsonb_build_object('date',sort_date,'key',key) FROM visible ORDER BY sort_date DESC,key DESC LIMIT 1) END, (SELECT scope_kind FROM visible LIMIT 1), (SELECT scope_id FROM visible LIMIT 1), (SELECT CASE doc_type WHEN 'ROAD_TAX' THEN tax WHEN 'COMPULSORY_INSURANCE' THEN compulsory WHEN 'VOLUNTARY_INSURANCE' THEN insurance WHEN 'TAX_AND_COMPULSORY' THEN CASE WHEN tax=compulsory THEN tax END END FROM visible LIMIT 1) INTO result,cursor_out,target_kind,target_id,current_expiry FROM visible;
 IF act='customerFollowup' THEN
  IF target_id IS NULL OR current_expiry IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
  IF current_expiry IS DISTINCT FROM expected_expiry THEN RETURN '{"status":"conflict"}'; END IF;
  FOREACH dt IN ARRAY doc_types LOOP
  changed:=0;
  IF contacted THEN
   IF scc.provider_renewal_contacted(pr,target_kind,target_id,dt,current_expiry) IS NULL THEN
    INSERT INTO scc."ProviderRenewalFollowup"("providerId","scopeKind","scopeId","documentType","expiresOn","actorId") VALUES(pr,target_kind,target_id,dt,current_expiry,u) ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS changed=ROW_COUNT;
   END IF;
  ELSE
   DELETE FROM scc."ProviderRenewalFollowup" f WHERE f."providerId"=pr AND f."documentType"=dt AND f."expiresOn"=current_expiry AND scc.provider_renewal_scope_matches(pr,target_kind,target_id,f."scopeKind",f."scopeId");
   GET DIAGNOSTICS changed=ROW_COUNT;
  END IF;
  IF changed>0 THEN INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,CASE WHEN contacted THEN 'PROVIDER_FOLLOWUP_MARK' ELSE 'PROVIDER_FOLLOWUP_CLEAR' END,'ProviderRenewalFollowup',pr::text||':'||target_kind||':'||target_id::text||':'||dt||':'||current_expiry::text,clock_timestamp(),clock_timestamp()); END IF;
  END LOOP;
  RETURN jsonb_build_object('status','ready','key',target_key,'documentType',doc_type,'expiresOn',current_expiry,'followups',(SELECT jsonb_object_agg(CASE t WHEN 'ROAD_TAX' THEN 'tax' WHEN 'COMPULSORY_INSURANCE' THEN 'compulsory' ELSE 'insurance' END,scc.provider_renewal_contacted(pr,target_kind,target_id,t,current_expiry)) FROM unnest(doc_types) t));
 END IF;
 RETURN jsonb_build_object('status','ready','rows',result,'next',cursor_out,'today',today);
END $rows$;
REVOKE ALL ON FUNCTION scc.provider_customer_rows(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.provider_customer_rows(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
