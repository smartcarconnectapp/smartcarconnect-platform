-- Dynamic current owned organization vehicles; mixed-use personal vehicles excluded.
BEGIN;
CREATE OR REPLACE FUNCTION scc.provider_customer_rows(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $rows$
DECLARE u uuid; pr uuid; d text; q text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; horizon integer; after_date date; after_key text; result jsonb; cursor_out jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN '{"status":"denied"}'; END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' OR p->>'action' IS DISTINCT FROM 'customerRows' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k NOT IN ('action','providerId','due','query','after')) THEN RETURN '{"status":"invalid"}'; END IF;
 IF coalesce(p->>'providerId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN '{"status":"invalid"}'; END IF;
 pr:=(p->>'providerId')::uuid;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) e WHERE e.key IN ('due','query') AND (jsonb_typeof(e.value)<>'string' OR length(e.value#>>'{}')>120 OR e.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN '{"status":"invalid"}'; END IF;
 d:=coalesce(p->>'due','DUE90');q:=nullif(lower(btrim(p->>'query')),'');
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
 WITH org_vehicles AS (
 SELECT g.id grant_id,g."readCategories" read_categories,g."organizationId" org_id,f."displayName" owner_name,v.id vehicle_id,op.id period_id,coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),'')) vehicle_name
 FROM scc."ProviderOrganizationGrant" g JOIN scc."FleetOrganization" f ON f.id=g."organizationId" AND f.status='ACTIVE'
 JOIN scc."Garage" ga ON ga.id=f."garageId" AND ga.kind='ORGANIZATION' AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById")
 JOIN scc."Vehicle" v ON v."garageId"=ga.id AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE g."providerId"=pr AND g.status='ACTIVE' AND g."revokedAt" IS NULL
 ), base AS (
 SELECT 'L:'||l.id::text AS key,l.id AS id,'LINK'::text AS kind,l.status::text AS state,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN coalesce(nullif(v.nickname,''),nullif(concat_ws(' ',coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text),'')) END AS vehicle_name,
 CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN CASE WHEN og.kind='ORGANIZATION' THEN f."displayName" ELSE NULL END END AS owner_name,
 l."customerGroup" AS customer_group, exp.tax,exp.compulsory,exp.insurance,NULL::uuid AS grant_id,l.id AS direct_link_id,NULL::uuid AS vehicle_id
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
 coalesce(i."vehicleName",nullif(concat_ws(' ',i.make,i.model,i."modelYear"::text),'')),i."ownerName",i."customerGroup",i."taxExpiresOn",i."compulsoryExpiresOn",i."insuranceExpiresOn",NULL::uuid,NULL::uuid,NULL::uuid
 FROM scc."ProviderVehicleIntake" i WHERE i."providerId"=pr AND i.state IN ('DRAFT','INVITED')
 UNION ALL
 SELECT 'O:'||o.vehicle_id::text,o.vehicle_id,'ORG','ACTIVE',o.vehicle_name,o.owner_name,l."customerGroup",exp.tax,exp.compulsory,exp.insurance,o.grant_id,l.id,o.vehicle_id
 FROM org_vehicles o LEFT JOIN scc."ProviderVehicleLink" l ON l."providerId"=pr AND l."vehicleId"=o.vehicle_id AND l."periodId"=o.period_id AND l.status='ACTIVE' AND l."revokedAt" IS NULL
 LEFT JOIN LATERAL (SELECT min(e."expiresOn") FILTER(WHERE e.type='ROAD_TAX') AS tax,min(e."expiresOn") FILTER(WHERE e.type='COMPULSORY_INSURANCE') AS compulsory,min(e."expiresOn") FILTER(WHERE e.type='VOLUNTARY_INSURANCE') AS insurance FROM scc."VehicleDocumentExpiry" e
 WHERE ('COMPLIANCE'=ANY(o.read_categories) OR 'COMPLIANCE'=ANY(l."readCategories")) AND e."vehicleId"=o.vehicle_id AND e."periodId"=o.period_id AND e.status='ACTIVE' AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) exp ON true
 ), filtered AS (
 SELECT *,coalesce(least(tax,compulsory,insurance),'9999-12-31'::date) AS sort_date FROM base
 WHERE (q IS NULL OR strpos(lower(concat_ws(' ',vehicle_name,owner_name,customer_group)),q)>0)
 AND (d='ALL' OR (d='OVERDUE' AND (tax<today OR compulsory<today OR insurance<today))
 OR (horizon IS NOT NULL AND (tax BETWEEN today AND today+horizon OR compulsory BETWEEN today AND today+horizon OR insurance BETWEEN today AND today+horizon)))
 ), page AS (
 SELECT * FROM filtered WHERE after_key IS NULL OR (sort_date,key)>(after_date,after_key) ORDER BY sort_date,key LIMIT 101
 ), visible AS (SELECT * FROM page ORDER BY sort_date,key LIMIT 100)
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',key,'id',id,'kind',kind,'state',state,'vehicleName',vehicle_name,'ownerName',coalesce(owner_name,customer_group),'tax',tax,'compulsory',compulsory,'insurance',insurance,'grantId',grant_id,'directLinkId',direct_link_id,'vehicleId',vehicle_id) ORDER BY sort_date,key),'[]'::jsonb),
 CASE WHEN (SELECT count(*) FROM page)>100 THEN (SELECT jsonb_build_object('date',sort_date,'key',key) FROM visible ORDER BY sort_date DESC,key DESC LIMIT 1) END INTO result,cursor_out FROM visible;
 RETURN jsonb_build_object('status','ready','rows',result,'next',cursor_out,'today',today);
END $rows$;
COMMIT;
