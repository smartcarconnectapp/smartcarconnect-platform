-- Business ecosystem candidate. Existing verification, owner admission, permissions and GPS unchanged.
BEGIN;
CREATE TYPE scc."ServiceProviderKind" AS ENUM ('INSPECTION_STATION','INSURANCE_OFFICE','REPAIR_SHOP','SERVICE_CENTER','OTHER');
ALTER TABLE scc."ServiceProvider" ADD COLUMN "providerKind" scc."ServiceProviderKind";
CREATE OR REPLACE FUNCTION scc.a16_partner_workspace(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; pr uuid; g uuid; n text; act text; t timestamptz; a jsonb; cursor_id uuid; next_id uuid; records_out jsonb; query_text text; group_text text; due_filter text; state_filter text; due_type text; today date:=(statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date; lid uuid; provider_kind scc."ServiceProviderKind";
pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('register','workspaces','portfolio','group') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key<>ALL(CASE act WHEN 'register' THEN ARRAY['action','providerId','name','providerKind'] WHEN 'portfolio' THEN ARRAY['action','providerId','after','query','group','due','dueType','state'] WHEN 'group' THEN ARRAY['action','providerId','linkId','group'] ELSE ARRAY['action'] END)) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF act='workspaces' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',sp.id,'name',sp.name,'verification',sp."verificationStatus",'providerKind',sp."providerKind") ORDER BY sp.name,sp.id),'[]'::jsonb) INTO a
  FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
  WHERE sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  RETURN jsonb_build_object('status','ready','workspaces',a);
 END IF;
 IF coalesce(p->>'providerId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 pr:=(p->>'providerId')::uuid;
 IF act='register' THEN
  IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p ? 'providerKind' THEN
   IF jsonb_typeof(p->'providerKind') IS DISTINCT FROM 'string' OR p->>'providerKind' NOT IN ('INSPECTION_STATION','INSURANCE_OFFICE','REPAIR_SHOP','SERVICE_CENTER','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
   provider_kind:=(p->>'providerKind')::scc."ServiceProviderKind";
  END IF;
  n:=btrim(p->>'name');
  IF length(n)<1 OR length(n)>120 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
  JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE sp.id=pr AND sp.name=n AND (provider_kind IS NULL OR sp."providerKind"=provider_kind) AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED';
  IF FOUND THEN RETURN jsonb_build_object('status','ready','providerId',pr); END IF;
  IF EXISTS(SELECT 1 FROM scc."ServiceProvider" WHERE id=pr) THEN RETURN jsonb_build_object('status','conflict'); END IF;
  t:=date_trunc('milliseconds',clock_timestamp());g:=gen_random_uuid();
  INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION',n,u,t);
  INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t);
  INSERT INTO scc."ServiceProvider"(id,name,"organizationGarageId","updatedAt","providerKind") VALUES(pr,n,g,t,provider_kind);
  INSERT INTO scc."ServiceLocation"(id,"providerId",name,"updatedAt") VALUES(gen_random_uuid(),pr,n,t);
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A16_REGISTER','ServiceProvider',pr::text,t,t);
  RETURN jsonb_build_object('status','ready','providerId',pr);
 END IF;
 SELECT ga.id INTO g FROM scc."ServiceProvider" sp JOIN scc."Garage" ga ON ga.id=sp."organizationGarageId" AND ga.kind='ORGANIZATION' AND ga."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 WHERE sp.id=pr AND sp.status<>'RETIRED' AND sp."verificationStatus"<>'REJECTED' FOR SHARE OF sp,ga,gm;
 IF NOT FOUND OR scc_auth_private.is_live_session(p_subject,p_session) IS DISTINCT FROM true THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='group' THEN
  IF coalesce(p->>'linkId','')!~*pat OR NOT(p ? 'group') OR jsonb_typeof(p->'group') NOT IN ('string','null') OR length(p->>'group')>120 OR p->>'group'~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  lid:=(p->>'linkId')::uuid;
  UPDATE scc."ProviderVehicleLink" l SET "customerGroup"=nullif(btrim(p->>'group'),''),"updatedAt"=clock_timestamp()
  WHERE l.id=lid AND l."providerId"=pr AND l.status='ACTIVE' AND EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL JOIN scc."Garage" ga ON ga.id=v."garageId" JOIN scc."AppUser" au ON au.id=ga."createdById" AND au.status='ACTIVE' WHERE v.id=l."vehicleId" AND op.id=l."periodId" AND v.status='ACTIVE' AND scc.a17_vehicle_owner_admission(ga.id,ga."createdById"));
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  RETURN jsonb_build_object('status','ready','id',lid);
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each(p) j WHERE j.key IN ('query','group','due','dueType','state') AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120 OR j.value#>>'{}'~'[[:cntrl:]]')) THEN RETURN jsonb_build_object('status','invalid'); END IF;
 query_text:=nullif(lower(btrim(p->>'query')),'');group_text:=nullif(btrim(p->>'group'),'');due_filter:=coalesce(p->>'due','ALL');state_filter:=coalesce(p->>'state','ALL');due_type:=coalesce(p->>'dueType','ALL');
 IF due_filter NOT IN ('ALL','OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90','UNKNOWN') OR state_filter NOT IN ('ALL','ACTIVE','PENDING') OR due_type NOT IN ('ALL','ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') THEN RETURN jsonb_build_object('status','invalid'); END IF;
 IF p->>'after' IS NOT NULL THEN
  IF p->>'after' !~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;cursor_id:=(p->>'after')::uuid;
 END IF;
 -- Pagination by the relationship ID, not a copy of the vehicle table. No pending vehicle facts.
 SELECT coalesce(jsonb_agg(q.item ORDER BY q.id),'[]'::jsonb),(array_agg(q.id ORDER BY q.id DESC))[1] INTO records_out,next_id
 FROM (
 SELECT l.id,jsonb_build_object('id',l.id,'state',l.status,'categories',l."readCategories",'writeCategories',l."writeCategories",'customerGroup',l."customerGroup",'awaiting',CASE WHEN l.status='PENDING' THEN CASE WHEN l."providerAcceptedAt" IS NULL THEN 'PROVIDER' ELSE 'OWNER' END ELSE NULL END,
 'vehicleId',CASE WHEN l.status='ACTIVE' THEN v.id END,
 'basic',CASE WHEN l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") THEN jsonb_build_object('make',coalesce(mk.name,v."enteredMake"),'model',coalesce(md.name,v."enteredModel"),'year',v."modelYear",'nickname',v.nickname,'ownerName',CASE WHEN og.kind='ORGANIZATION' THEN (SELECT f."displayName" FROM scc."FleetOrganization" f WHERE f."garageId"=og.id) ELSE NULL END) END,
 'compliance',CASE WHEN l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'type',e.type,'expiresOn',e."expiresOn",'own',e."providerLinkId"=l.id) ORDER BY e.type),'[]'::jsonb) FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE')) END,
 'serviceHistory',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',sr.id,'performedAt',sr."performedAt",'workType',sr."workType",'parts',(SELECT coalesce(jsonb_agg(jsonb_build_object('description',sl.description,'quantity',sl.quantity::text,'brand',sl."brandSnapshot") ORDER BY sl.id),'[]'::jsonb) FROM scc."ServiceLine" sl WHERE sl."serviceRecordId"=sr.id AND sl."lineType"='PART')) ORDER BY sr."performedAt" DESC,sr.id),'[]'::jsonb) FROM (SELECT * FROM scc."ServiceRecord" s WHERE s."vehicleId"=v.id AND s."periodId"=op.id AND s.status='ACTIVE' ORDER BY s."performedAt" DESC,s.id LIMIT 10) sr) END,
 'lastService',CASE WHEN l.status='ACTIVE' AND 'SERVICE'=ANY(l."readCategories") THEN (SELECT sr."performedAt" FROM scc."ServiceRecord" sr WHERE sr."vehicleId"=v.id AND sr."periodId"=op.id AND sr.status='ACTIVE' ORDER BY sr."performedAt" DESC,sr.id LIMIT 1) END,
 'lastFuel',CASE WHEN l.status='ACTIVE' AND 'FUEL'=ANY(l."readCategories") THEN (SELECT jsonb_build_object('litres',fr.litres::text,'occurredAt',ex."occurredAt") FROM scc."FuelRecord" fr JOIN scc."Expense" ex ON ex.id=fr."expenseId" AND ex."vehicleId"=v.id AND ex."periodId"=op.id AND ex.status='ACTIVE' WHERE fr."vehicleId"=v.id AND fr."periodId"=op.id ORDER BY ex."occurredAt" DESC,ex.id LIMIT 1) END,
 'odometer',CASE WHEN l.status='ACTIVE' AND 'ODOMETER'=ANY(l."readCategories") THEN (SELECT o."valueKm" FROM scc."OdometerRecord" o WHERE o."vehicleId"=v.id AND o."periodId"=op.id AND o.source<>'CALCULATED' AND o."verificationStatus"<>'REJECTED' AND NOT EXISTS(SELECT 1 FROM scc."OdometerRecord" n WHERE n."correctionOfId"=o.id) ORDER BY o."occurredAt" DESC,o.id LIMIT 1) END) item
 FROM scc."ProviderVehicleLink" l JOIN scc."Vehicle" v ON v.id=l."vehicleId" AND v.status='ACTIVE'
 JOIN scc."VehicleOwnershipPeriod" op ON op.id=l."periodId" AND op."vehicleId"=v.id AND op."garageId"=v."garageId" AND op."endedAt" IS NULL
 JOIN scc."Garage" og ON og.id=v."garageId" AND scc.a17_vehicle_owner_admission(og.id,og."createdById")
 JOIN scc."AppUser" ou ON ou.id=og."createdById" AND ou.status='ACTIVE'
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId" LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId"
 WHERE l."providerId"=pr AND (cursor_id IS NULL OR l.id>cursor_id) AND (l.status='ACTIVE' OR (l.status='PENDING' AND l."expiresAt">clock_timestamp()))
 AND (state_filter='ALL' OR l.status::text=state_filter)
 AND (group_text IS NULL OR l."customerGroup"=group_text)
 AND (query_text IS NULL OR strpos(lower(coalesce(l."customerGroup",'')),query_text)>0 OR (l.status='ACTIVE' AND 'BASIC'=ANY(l."readCategories") AND strpos(lower(concat_ws(' ',v.nickname,coalesce(mk.name,v."enteredMake"),coalesce(md.name,v."enteredModel"),v."modelYear"::text,CASE WHEN og.kind='ORGANIZATION' THEN (SELECT f."displayName" FROM scc."FleetOrganization" f WHERE f."garageId"=og.id) ELSE NULL END)),query_text)>0))
 AND (due_filter='ALL' OR (l.status='ACTIVE' AND 'COMPLIANCE'=ANY(l."readCategories") AND (
  (due_filter IN ('OVERDUE','DUE7','DUE15','DUE30','DUE60','DUE90') AND EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type IN ('ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION') AND (due_type='ALL' OR e.type::text=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE') AND (CASE WHEN due_filter='OVERDUE' THEN e."expiresOn"<today ELSE e."expiresOn" BETWEEN today AND today+substring(due_filter from 4)::int END)))
  OR (due_filter='UNKNOWN' AND EXISTS(SELECT 1 FROM unnest(ARRAY['ROAD_TAX','COMPULSORY_INSURANCE','VOLUNTARY_INSURANCE','INSPECTION']) dt WHERE (due_type='ALL' OR dt=due_type) AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" e WHERE e."vehicleId"=v.id AND e."periodId"=op.id AND e.status='ACTIVE' AND e.type::text=dt AND e."expiresOn" IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleDocumentExpiry" n WHERE n."supersedesId"=e.id AND n.status='ACTIVE'))))
 )))
 ORDER BY l.id LIMIT 100 FOR SHARE OF l,v,op,og,ou
 ) q;
 RETURN jsonb_build_object('status','ready','links',records_out,'next',CASE WHEN jsonb_array_length(records_out)=100 THEN next_id END);
END $fn$;
REVOKE ALL ON FUNCTION scc.a16_partner_workspace(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a16_partner_workspace(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
