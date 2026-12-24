-- Owner-only company vehicle profile, same canonical Vehicle row/active period and catalog policy as personal garage.
BEGIN;
CREATE OR REPLACE FUNCTION scc.a17_company_vehicle_details(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; org uuid; vid uuid; pid uuid; act text; car scc."Vehicle"%ROWTYPE; p_details jsonb; mk uuid; md uuid; vr uuid; y integer; now_at timestamptz:=statement_timestamp(); catalog jsonb; result jsonb;
 pat constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p IS NULL OR jsonb_typeof(p)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 act:=p->>'action';
 IF act IS NULL OR act NOT IN ('companyVehicleDetails','editCompanyVehicleDetails') OR
 EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE k<>ALL(CASE WHEN act='companyVehicleDetails' THEN ARRAY['action','organizationId','vehicleId','periodId'] ELSE ARRAY['action','organizationId','vehicleId','periodId','version','details'] END)) OR
 coalesce(p->>'organizationId','')!~*pat OR coalesce(p->>'vehicleId','')!~*pat OR coalesce(p->>'periodId','')!~*pat THEN RETURN jsonb_build_object('status','invalid'); END IF;
 org:=(p->>'organizationId')::uuid;vid:=(p->>'vehicleId')::uuid;pid:=(p->>'periodId')::uuid;
 SELECT f."garageId" INTO g FROM scc."FleetOrganization" f JOIN scc."Garage" ga ON ga.id=f."garageId" AND ga.kind='ORGANIZATION' WHERE f.id=org AND f.status='ACTIVE' FOR SHARE OF f,ga;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 PERFORM 1 FROM scc."FleetMembership" fm WHERE fm."garageId"=g AND fm."userId"=u AND fm.role='OWNER' AND fm.status='ACTIVE' AND fm."revokedAt" IS NULL FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT v.* INTO car FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op.id=pid AND op."endedAt" IS NULL
 WHERE v.id=vid AND v."garageId"=g AND v.status='ACTIVE' FOR UPDATE OF v FOR SHARE OF op;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF act='editCompanyVehicleDetails' THEN
  IF jsonb_typeof(p->'version') IS DISTINCT FROM 'string' OR length(p->>'version')>64 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p->>'version' IS DISTINCT FROM car."updatedAt"::text THEN RETURN jsonb_build_object('status','conflict'); END IF;
  p_details:=p->'details';
  IF p_details IS NULL OR jsonb_typeof(p_details)<>'object' OR NOT(p_details ?& ARRAY['nickname','make','model','variant','engine','transmission','drivetrain','vehicleType','modelYear','makeId','modelId','variantId']) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_each(p_details) j WHERE j.key NOT IN ('nickname','make','model','variant','engine','transmission','drivetrain','vehicleType','modelYear','makeId','modelId','variantId') OR (j.key<>'modelYear' AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120))) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF coalesce(btrim(p_details->>'nickname'),'')='' AND coalesce(btrim(p_details->>'make'),'')='' AND coalesce(btrim(p_details->>'model'),'')='' AND p_details->>'makeId' IS NULL THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p_details->>'vehicleType' IS NOT NULL AND p_details->>'vehicleType' NOT IN ('CAR','PICKUP','MOTORCYCLE','HYBRID','EV','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p_details->>'modelYear' IS NOT NULL THEN
   IF jsonb_typeof(p_details->'modelYear')<>'number' OR (p_details->>'modelYear') !~ '^[0-9]{4}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   y:=(p_details->>'modelYear')::integer;
   IF y<1886 OR y>extract(year FROM now_at)+1 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_each(p_details) j WHERE j.key IN ('makeId','modelId','variantId') AND jsonb_typeof(j.value)<>'null' AND (j.value#>>'{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  mk:=(p_details->>'makeId')::uuid; md:=(p_details->>'modelId')::uuid; vr:=(p_details->>'variantId')::uuid;
  IF (mk IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."VehicleMake" WHERE id=mk AND status='ACTIVE'))
   OR (md IS NOT NULL AND (mk IS NULL OR NOT EXISTS(SELECT 1 FROM scc."VehicleModel" WHERE id=md AND "makeId"=mk AND status='ACTIVE')))
   OR (vr IS NOT NULL AND (md IS NULL OR NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" vv JOIN scc."EvidenceSource" e ON e.id=vv."evidenceId" AND e."reviewStatus"='VERIFIED' LEFT JOIN scc."Engine" en ON en.id=vv."engineId" WHERE vv.id=vr AND vv."modelId"=md AND vv.status='ACTIVE' AND (en.id IS NULL OR en."makeId"=mk) AND (y IS NULL OR ((vv."yearFrom" IS NULL OR y>=vv."yearFrom") AND (vv."yearTo" IS NULL OR y<=vv."yearTo"))))))
   OR (mk IS NOT NULL AND nullif(btrim(p_details->>'make'),'') IS NOT NULL)
   OR (md IS NOT NULL AND nullif(btrim(p_details->>'model'),'') IS NOT NULL)
   OR (vr IS NOT NULL AND (nullif(btrim(p_details->>'variant'),'') IS NOT NULL OR nullif(btrim(p_details->>'engine'),'') IS NOT NULL OR nullif(btrim(p_details->>'transmission'),'') IS NOT NULL OR nullif(btrim(p_details->>'drivetrain'),'') IS NOT NULL))
  THEN RETURN jsonb_build_object('status','invalid'); END IF;
  now_at:=greatest(date_trunc('milliseconds',clock_timestamp()),car."updatedAt"+interval '1 millisecond');
  UPDATE scc."Vehicle" SET nickname=nullif(btrim(p_details->>'nickname'),''),"enteredMake"=nullif(btrim(p_details->>'make'),''),"enteredModel"=nullif(btrim(p_details->>'model'),''),"enteredVariant"=nullif(btrim(p_details->>'variant'),''),"enteredEngine"=nullif(btrim(p_details->>'engine'),''),"enteredTransmission"=nullif(btrim(p_details->>'transmission'),''),"enteredDrivetrain"=nullif(btrim(p_details->>'drivetrain'),''),"makeId"=mk,"modelId"=md,"variantId"=vr,"enteredVehicleType"=p_details->>'vehicleType',"modelYear"=y,"updatedAt"=now_at WHERE id=vid AND "garageId"=g;
  INSERT INTO scc."AuditEvent"(id,"actorId",action,"entityType","entityRef","occurredAt","updatedAt") VALUES(gen_random_uuid(),u,'A17_EDIT_VEHICLE','Vehicle',vid::text,now_at,now_at);
 END IF;
 SELECT jsonb_build_object('id',v.id,'periodId',pid,'nickname',v.nickname,'make',v."enteredMake",'model',v."enteredModel",'variant',v."enteredVariant",'engine',v."enteredEngine",'transmission',v."enteredTransmission",'drivetrain',v."enteredDrivetrain",'makeId',v."makeId",'modelId',v."modelId",'variantId',v."variantId",'catalogMake',vm.name,'catalogModel',mo.name,'catalogVariant',vv.code,'vehicleType',v."enteredVehicleType",'modelYear',v."modelYear",'version',v."updatedAt"::text)
 INTO result FROM scc."Vehicle" v LEFT JOIN scc."VehicleMake" vm ON vm.id=v."makeId" LEFT JOIN scc."VehicleModel" mo ON mo.id=v."modelId" LEFT JOIN scc."VehicleVariant" vv ON vv.id=v."variantId" WHERE v.id=vid AND v."garageId"=g;
 SELECT jsonb_build_object(
 'makes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY name,id) FROM scc."VehicleMake" WHERE status='ACTIVE'),'[]'::jsonb),
 'models',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'makeId',m."makeId",'name',m.name) ORDER BY m.name,m.id) FROM scc."VehicleModel" m JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' WHERE m.status='ACTIVE'),'[]'::jsonb),
 'variants',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'modelId',v."modelId",'code',v.code,'market',v.market,'yearFrom',v."yearFrom",'yearTo',v."yearTo",'engine',en.code,'transmission',v.transmission,'drivetrain',v.drivetrain) ORDER BY v.code,v.id) FROM scc."VehicleVariant" v JOIN scc."VehicleModel" m ON m.id=v."modelId" AND m.status='ACTIVE' JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' LEFT JOIN scc."Engine" en ON en.id=v."engineId" WHERE v.status='ACTIVE' AND (en.id IS NULL OR en."makeId"=a.id)),'[]'::jsonb)
 ) INTO catalog;
 RETURN jsonb_build_object('status','ready','vehicle',result,'catalog',catalog);
END $fn$;
REVOKE ALL ON FUNCTION scc.a17_company_vehicle_details(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a17_company_vehicle_details(uuid,uuid,jsonb) TO scc_app_login;

-- Preserve the original fleet authorization/pagination; resolve catalog labels only for the rows already returned.
CREATE OR REPLACE FUNCTION scc.a17_fleet_vehicle_display(p_subject uuid,p_session uuid,p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE r jsonb; rows jsonb;
BEGIN
 IF p->>'action' IS DISTINCT FROM 'vehicles' THEN RETURN jsonb_build_object('status','invalid'); END IF;
 r:=scc.a17_fleet(p_subject,p_session,p);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r; END IF;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('make',coalesce(mk.name,x.item->>'make'),'model',coalesce(md.name,x.item->>'model')) ORDER BY x.ord),'[]'::jsonb)
 INTO rows FROM jsonb_array_elements(r->'vehicles') WITH ORDINALITY x(item,ord)
 LEFT JOIN scc."VehicleOwnershipPeriod" op ON op.id=(x.item->>'periodId')::uuid AND op."vehicleId"=(x.item->>'id')::uuid AND op."endedAt" IS NULL
 LEFT JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 LEFT JOIN scc."VehicleMake" mk ON mk.id=v."makeId"
 LEFT JOIN scc."VehicleModel" md ON md.id=v."modelId";
 RETURN jsonb_set(r,'{vehicles}',rows);
END $fn$;
REVOKE ALL ON FUNCTION scc.a17_fleet_vehicle_display(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a17_fleet_vehicle_display(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
