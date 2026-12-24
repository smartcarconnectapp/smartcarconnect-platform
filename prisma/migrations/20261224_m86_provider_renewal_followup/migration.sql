-- Provider-owned follow-up metadata only; exact current expiry, canonical ownership period and provider scope.
BEGIN;
CREATE TABLE scc."ProviderRenewalFollowup" (
 "providerId" uuid NOT NULL REFERENCES scc."ServiceProvider"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "scopeKind" text NOT NULL CHECK ("scopeKind" IN ('INTAKE','PERIOD')),
 "scopeId" uuid NOT NULL,
 "documentType" text NOT NULL CHECK ("documentType" IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE')),
 "expiresOn" date NOT NULL,
 "actorId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "contactedAt" timestamptz(3) NOT NULL DEFAULT now(),
 PRIMARY KEY ("providerId","scopeKind","scopeId","documentType","expiresOn")
);
CREATE INDEX "ProviderRenewalFollowup_actorId_idx" ON scc."ProviderRenewalFollowup"("actorId");
ALTER TABLE scc."ProviderRenewalFollowup" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."ProviderRenewalFollowup" FORCE ROW LEVEL SECURITY;
CREATE POLICY provider_followup_migration ON scc."ProviderRenewalFollowup" FOR ALL TO scc_migration_login USING(true) WITH CHECK(true);
REVOKE ALL ON TABLE scc."ProviderRenewalFollowup" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
-- Internal only: preserve a provisional mark when the same provider intake is claimed for the same period.
CREATE FUNCTION scc.provider_renewal_scope_matches(pr uuid,kind text,sid uuid,fkind text,fid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT (kind=fkind AND sid=fid) OR (kind='PERIOD' AND fkind='INTAKE' AND EXISTS(
  SELECT 1 FROM scc."ProviderVehicleIntake" i JOIN scc."ProviderVehicleLink" l ON l.id=i."linkId" AND l."providerId"=pr AND l."periodId"=sid
  WHERE i.id=fid AND i."providerId"=pr AND i.state='CLAIMED'))
$fn$;
REVOKE ALL ON FUNCTION scc.provider_renewal_scope_matches(uuid,text,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.provider_renewal_contacted(pr uuid,kind text,sid uuid,dt text,expiry date)
RETURNS timestamptz LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT max(x."contactedAt") FROM (
 SELECT f."contactedAt" FROM scc."ProviderRenewalFollowup" f WHERE f."providerId"=pr AND f."scopeKind"=kind AND f."scopeId"=sid AND f."documentType"=dt AND f."expiresOn"=expiry
 UNION ALL
 SELECT f."contactedAt" FROM scc."ProviderVehicleLink" l JOIN scc."ProviderVehicleIntake" i ON i."linkId"=l.id AND i."providerId"=pr AND i.state='CLAIMED'
 JOIN scc."ProviderRenewalFollowup" f ON f."providerId"=pr AND f."scopeKind"='INTAKE' AND f."scopeId"=i.id AND f."documentType"=dt AND f."expiresOn"=expiry
 WHERE kind='PERIOD' AND l."providerId"=pr AND l."periodId"=sid
 ) x
$fn$;
REVOKE ALL ON FUNCTION scc.provider_renewal_contacted(uuid,text,uuid,text,date) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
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
 SELECT 'I:'||i.id::text,i.id,'INTAKE',CASE WHEN i.state='INVITED' AND i."expiresAt"<=clock_timestamp() THEN 'EXPIRED' ELSE i.state::text END,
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
