-- One-use private owner invitation; provisional data never grants ownership before verified explicit claim.
BEGIN;
CREATE TABLE scc."ProviderOwnerInviteLink" (
 "intakeId" uuid PRIMARY KEY REFERENCES scc."ProviderVehicleIntake"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "tokenHash" text NOT NULL UNIQUE CHECK ("tokenHash" ~ '^[0-9a-f]{64}$'),
 "createdById" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "snapshotAt" timestamptz(3) NOT NULL,
 "snapshotHash" text NOT NULL CHECK ("snapshotHash" ~ '^[0-9a-f]{64}$'),
 "issuedAt" timestamptz(3) NOT NULL,
 "expiresAt" timestamptz(3) NOT NULL CHECK ("expiresAt">"issuedAt"),
 "revokedAt" timestamptz(3),
 "consumedAt" timestamptz(3),
 "consumedById" uuid REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 CONSTRAINT provider_owner_invite_state CHECK (("consumedAt" IS NULL AND "consumedById" IS NULL) OR ("consumedAt" IS NOT NULL AND "consumedById" IS NOT NULL AND "revokedAt" IS NULL))
);
CREATE INDEX "ProviderOwnerInviteLink_createdById_idx" ON scc."ProviderOwnerInviteLink"("createdById");
CREATE INDEX "ProviderOwnerInviteLink_consumedById_idx" ON scc."ProviderOwnerInviteLink"("consumedById");
ALTER TABLE scc."ProviderOwnerInviteLink" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."ProviderOwnerInviteLink" FORCE ROW LEVEL SECURITY;
CREATE POLICY provider_owner_invite_migration ON scc."ProviderOwnerInviteLink" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON TABLE scc."ProviderOwnerInviteLink" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.provider_owner_intake_snapshot(x scc."ProviderVehicleIntake") RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT encode(sha256(convert_to(jsonb_build_array(x.id,x."providerId",x."vehicleName",x."ownerName",x.make,x.model,x."modelYear",x."customerGroup",x."serviceProposals",x."insuranceExpiresOn",x."compulsoryExpiresOn",x."taxExpiresOn")::text,'UTF8')),'hex')
$fn$;
REVOKE ALL ON FUNCTION scc.provider_owner_intake_snapshot(scc."ProviderVehicleIntake") FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.provider_owner_invite_action(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; partner uuid; sp_name text; act text; iid uuid; token text; h text; t timestamptz:=date_trunc('milliseconds',clock_timestamp()); is_open boolean; x scc."ProviderVehicleIntake"%ROWTYPE; inv scc."ProviderOwnerInviteLink"%ROWTYPE; r jsonb; owned jsonb; company jsonb; personal_limited boolean; company_limited boolean;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN '{"status":"invalid"}'; END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('ownerLinkStatus','ownerLinkIssue','ownerLinkRevoke','ownerLinkPreview','ownerLinkClaim') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE WHEN act='ownerLinkClaim' THEN ARRAY['action','token','newVehicle','vehicleId','companyId','periodId','importDates','importServices','categories','ownerNameConsent'] WHEN act='ownerLinkPreview' THEN ARRAY['action','token'] ELSE ARRAY['action','intakeId'] END)) THEN RETURN '{"status":"invalid"}';END IF;
 IF act IN ('ownerLinkStatus','ownerLinkIssue','ownerLinkRevoke') THEN
  IF coalesce(p->>'intakeId','')!~pat THEN RETURN '{"status":"invalid"}';END IF;iid:=(p->>'intakeId')::uuid;
 ELSE
  token:=p->>'token';IF coalesce(token,'')!~'^[0-9a-f]{64}$' THEN RETURN '{"status":"invalid"}';END IF;
  h:=encode(sha256(convert_to(token,'UTF8')),'hex');
  SELECT "intakeId" INTO iid FROM scc."ProviderOwnerInviteLink" WHERE "tokenHash"=h;IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 END IF;
 -- All mutating paths take the same intake lock before the link row.
 SELECT * INTO x FROM scc."ProviderVehicleIntake" WHERE id=iid FOR UPDATE;IF NOT FOUND THEN RETURN '{"status":"denied"}';END IF;
 SELECT g."createdById",sp.name INTO partner,sp_name FROM scc."ServiceProvider" sp JOIN scc."Garage" g ON g.id=sp."organizationGarageId" AND g.kind='ORGANIZATION'
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=g."createdById" AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 JOIN scc."AppUser" au ON au.id=g."createdById" AND au.status='ACTIVE' AND au."authSubject" IS NOT NULL
 WHERE sp.id=x."providerId" AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,g,gm,au;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}';END IF;
 SELECT * INTO inv FROM scc."ProviderOwnerInviteLink" WHERE "intakeId"=iid FOR UPDATE;
 t:=date_trunc('milliseconds',clock_timestamp());
 is_open:=coalesce(inv."intakeId" IS NOT NULL AND inv."expiresAt">t AND inv."revokedAt" IS NULL AND inv."consumedAt" IS NULL AND x.state='DRAFT' AND inv."snapshotAt"=x."updatedAt" AND inv."snapshotHash"=scc.provider_owner_intake_snapshot(x),false);
 IF act IN ('ownerLinkStatus','ownerLinkIssue','ownerLinkRevoke') THEN
  IF partner IS DISTINCT FROM u THEN RETURN '{"status":"denied"}';END IF;
  IF act='ownerLinkStatus' THEN RETURN jsonb_build_object('status','ready','open',is_open,'expiresAt',CASE WHEN is_open THEN inv."expiresAt" END,'legacyPending',x.state='INVITED' AND x."expiresAt">t,'claimed',x.state='CLAIMED');END IF;
  IF x.state IN ('CLAIMED','CANCELLED') OR (x.state='INVITED' AND x."expiresAt">t) THEN RETURN '{"status":"conflict"}';END IF;
  IF act='ownerLinkRevoke' THEN
   IF is_open THEN UPDATE scc."ProviderOwnerInviteLink" SET "revokedAt"=t WHERE "intakeId"=iid;INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'PROVIDER_OWNER_LINK_REVOKE','ProviderVehicleIntake',iid::text,t,t);END IF;
   RETURN '{"status":"ready","open":false}';
  END IF;
  -- Expired legacy invitation can be replaced without cancelling its provisional row.
  IF x.state='INVITED' THEN UPDATE scc."ProviderVehicleIntake" SET state='DRAFT',"recipientId"=NULL,"expiresAt"=NULL,"updatedAt"=t WHERE id=iid RETURNING * INTO x;END IF;
  token:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');h:=encode(sha256(convert_to(token,'UTF8')),'hex');
  INSERT INTO scc."ProviderOwnerInviteLink"("intakeId","tokenHash","createdById","snapshotAt","snapshotHash","issuedAt","expiresAt") VALUES(iid,h,u,x."updatedAt",scc.provider_owner_intake_snapshot(x),t,t+interval '48 hours')
  ON CONFLICT ("intakeId") DO UPDATE SET "tokenHash"=excluded."tokenHash","createdById"=excluded."createdById","snapshotAt"=excluded."snapshotAt","snapshotHash"=excluded."snapshotHash","issuedAt"=excluded."issuedAt","expiresAt"=excluded."expiresAt","revokedAt"=NULL,"consumedAt"=NULL,"consumedById"=NULL;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'PROVIDER_OWNER_LINK_ISSUE','ProviderVehicleIntake',iid::text,t,t);
  RETURN jsonb_build_object('status','ready','open',true,'token',token,'expiresAt',t+interval '48 hours');
 END IF;
 IF partner=u OR inv."tokenHash" IS DISTINCT FROM h THEN RETURN '{"status":"denied"}';END IF;
 -- Safe idempotent response for the very same confirmed account, without re-granting anything.
 IF inv."consumedAt" IS NOT NULL THEN IF inv."consumedById"=u AND x.state='CLAIMED' THEN RETURN '{"status":"ready","state":"CLAIMED"}'; ELSE RETURN '{"status":"denied"}';END IF;END IF;
 IF NOT is_open THEN RETURN '{"status":"denied"}';END IF;
 IF act='ownerLinkPreview' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'title',c.title) ORDER BY c.title,c.id),'[]'::jsonb) INTO owned FROM (
   SELECT v.id,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),''),'รถส่วนตัว') title
   FROM scc."Vehicle" v JOIN scc."Garage" ga ON ga.id=v."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=u JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
   LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId" WHERE v.status='ACTIVE' ORDER BY title,v.id LIMIT 201) c;
  personal_limited:=jsonb_array_length(owned)>200;IF personal_limited THEN owned:=owned-200;END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'title',c.title,'companyId',c.org_id,'companyName',c.org_name,'periodId',c.pid) ORDER BY c.org_name,c.title,c.id),'[]'::jsonb) INTO company FROM (SELECT v.id,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',v."enteredMake",v."enteredModel"),''),'รถบริษัท') title,f.id org_id,f."displayName" org_name,op.id pid FROM scc."FleetOrganization" f JOIN scc."FleetMembership" fm ON fm."garageId"=f."garageId" AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL JOIN scc."Vehicle" v ON v."garageId"=f."garageId" AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=f."garageId" AND op."endedAt" IS NULL WHERE f.status='ACTIVE' ORDER BY f."displayName",title,v.id LIMIT 201) c;
  company_limited:=jsonb_array_length(company)>200;IF company_limited THEN company:=company-200;END IF;
  RETURN jsonb_build_object('status','ready','state','OPEN','providerName',sp_name,'vehicleName',coalesce(x."vehicleName",nullif(concat_ws(' ',x.make,x.model,x."modelYear"::text),''),'รถลูกค้า'),'taxExpiresOn',x."taxExpiresOn",'compulsoryExpiresOn',x."compulsoryExpiresOn",'insuranceExpiresOn',x."insuranceExpiresOn",'serviceCount',jsonb_array_length(x."serviceProposals"),'owned',owned,'ownedHasMore',personal_limited,'companyVehicles',company,'companyVehiclesHasMore',company_limited,'expiresAt',inv."expiresAt");
 END IF;
 IF p ? 'categories' AND jsonb_typeof(p->'categories') IS DISTINCT FROM 'array' THEN RETURN '{"status":"invalid"}'; END IF;
 -- Bind only inside the explicit claim transaction. Existing admission is reused and any failure rolls back binding.
 BEGIN
  UPDATE scc."ProviderVehicleIntake" SET state='INVITED',"recipientId"=u,"expiresAt"=inv."expiresAt","updatedAt"=t WHERE id=iid;
  r:=scc.a16_intake(p_subject,p_session,(p-'token'-'action')||jsonb_build_object('action','claim','intakeId',iid,'categories',coalesce(p->'categories','["BASIC","COMPLIANCE"]'::jsonb)));
  IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'state' IS DISTINCT FROM 'CLAIMED' THEN RAISE EXCEPTION 'claim not completed' USING ERRCODE='P0087';END IF;
  UPDATE scc."ProviderOwnerInviteLink" SET "consumedAt"=t,"consumedById"=u WHERE "intakeId"=iid;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'PROVIDER_OWNER_LINK_CLAIM','ProviderVehicleIntake',iid::text,t,t);
 EXCEPTION WHEN SQLSTATE 'P0087' THEN RETURN coalesce(r,'{"status":"conflict"}'::jsonb);END;
 RETURN '{"status":"ready","state":"CLAIMED"}';
END $fn$;
REVOKE ALL ON FUNCTION scc.provider_owner_invite_action(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.provider_owner_invite_action(uuid,uuid,jsonb) TO scc_app_login;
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',key,'id',id,'kind',kind,'state',state,'vehicleName',vehicle_name,'ownerName',coalesce(owner_name,customer_owner_name),'tax',tax,'compulsory',compulsory,'insurance',insurance,'grantId',grant_id,'directLinkId',direct_link_id,'vehicleId',vehicle_id,'followups',jsonb_build_object('tax',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'ROAD_TAX',tax),'compulsory',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'COMPULSORY_INSURANCE',compulsory),'insurance',scc.provider_renewal_contacted(pr,scope_kind,scope_id,'VOLUNTARY_INSURANCE',insurance))) ORDER BY sort_date,key),'[]'::jsonb),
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
