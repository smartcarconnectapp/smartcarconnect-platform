-- A02 personal garage operation; additive owner-entered data, never published as catalog.
BEGIN;
ALTER TABLE scc."Vehicle" ADD COLUMN "enteredMake" text, ADD COLUMN "enteredModel" text, ADD COLUMN "enteredVariant" text, ADD COLUMN "enteredEngine" text, ADD COLUMN "enteredTransmission" text, ADD COLUMN "enteredDrivetrain" text, ADD COLUMN "enteredVehicleType" text;
ALTER TABLE scc."Vehicle" ADD CONSTRAINT ck_vehicle_entered_type CHECK ("enteredVehicleType" IS NULL OR "enteredVehicleType" IN ('CAR','PICKUP','MOTORCYCLE','HYBRID','EV','OTHER'));
CREATE UNIQUE INDEX personal_garage_creator_key ON scc."Garage"("createdById") WHERE kind='PERSONAL';
CREATE FUNCTION scc.personal_garage(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_details jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; selected uuid; vehicle_status scc."VehicleStatus"; result jsonb; catalog jsonb; mk uuid; md uuid; vr uuid; y integer; now_at timestamptz:=statement_timestamp();
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('list','create','edit','select','archive','restore') OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO g FROM scc."Garage" WHERE "createdById"=u AND kind='PERSONAL';
 IF g IS NOT NULL THEN
  PERFORM 1 FROM scc."GarageMembership" m WHERE m."garageId"=g AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 END IF;
 IF p_action IN ('create','edit') THEN
  IF p_vehicle IS NULL OR p_details IS NULL OR jsonb_typeof(p_details)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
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
 END IF;
 IF p_action='create' THEN
  IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=p_vehicle) THEN
   IF NOT EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=p_vehicle AND v."garageId"=g AND v.status='ACTIVE'
    AND v.nickname IS NOT DISTINCT FROM nullif(btrim(p_details->>'nickname'),'') AND v."enteredMake" IS NOT DISTINCT FROM nullif(btrim(p_details->>'make'),'') AND v."enteredModel" IS NOT DISTINCT FROM nullif(btrim(p_details->>'model'),'') AND v."enteredVariant" IS NOT DISTINCT FROM nullif(btrim(p_details->>'variant'),'') AND v."enteredEngine" IS NOT DISTINCT FROM nullif(btrim(p_details->>'engine'),'') AND v."enteredVehicleType" IS NOT DISTINCT FROM p_details->>'vehicleType' AND v."modelYear" IS NOT DISTINCT FROM y AND v."makeId" IS NOT DISTINCT FROM mk AND v."modelId" IS NOT DISTINCT FROM md AND v."variantId" IS NOT DISTINCT FROM vr AND v."enteredTransmission" IS NOT DISTINCT FROM nullif(btrim(p_details->>'transmission'),'') AND v."enteredDrivetrain" IS NOT DISTINCT FROM nullif(btrim(p_details->>'drivetrain'),'')) THEN RETURN jsonb_build_object('status','denied'); END IF;
  ELSE
   IF g IS NULL THEN
    g:=gen_random_uuid();
    INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','โรงรถของฉัน',u,now_at);
    INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',now_at);
   END IF;
   INSERT INTO scc."Vehicle"(id,"garageId",nickname,"enteredMake","enteredModel","enteredVariant","enteredEngine","enteredTransmission","enteredDrivetrain","enteredVehicleType","modelYear","makeId","modelId","variantId","updatedAt") VALUES(p_vehicle,g,nullif(btrim(p_details->>'nickname'),''),nullif(btrim(p_details->>'make'),''),nullif(btrim(p_details->>'model'),''),nullif(btrim(p_details->>'variant'),''),nullif(btrim(p_details->>'engine'),''),nullif(btrim(p_details->>'transmission'),''),nullif(btrim(p_details->>'drivetrain'),''),p_details->>'vehicleType',y,mk,md,vr,now_at);
   INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,g,now_at,now_at);
   UPDATE scc."UserPreference" SET "lastVehicleId"=p_vehicle,"updatedAt"=now_at WHERE "userId"=u;
  END IF;
 ELSIF p_action<>'list' THEN
  SELECT v.status INTO vehicle_status FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=p_vehicle AND v."garageId"=g AND v.status IN ('ACTIVE','ARCHIVED') FOR UPDATE OF v;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF p_action='edit' AND vehicle_status='ACTIVE' THEN
   UPDATE scc."Vehicle" SET nickname=nullif(btrim(p_details->>'nickname'),''),"enteredMake"=nullif(btrim(p_details->>'make'),''),"enteredModel"=nullif(btrim(p_details->>'model'),''),"enteredVariant"=nullif(btrim(p_details->>'variant'),''),"enteredEngine"=nullif(btrim(p_details->>'engine'),''),"enteredTransmission"=nullif(btrim(p_details->>'transmission'),''),"enteredDrivetrain"=nullif(btrim(p_details->>'drivetrain'),''),"makeId"=mk,"modelId"=md,"variantId"=vr,"enteredVehicleType"=p_details->>'vehicleType',"modelYear"=y,"updatedAt"=now_at WHERE id=p_vehicle;
  ELSIF p_action='select' AND vehicle_status='ACTIVE' THEN
   UPDATE scc."UserPreference" SET "lastVehicleId"=p_vehicle,"updatedAt"=now_at WHERE "userId"=u;
  ELSIF p_action='archive' THEN
   UPDATE scc."Vehicle" SET status='ARCHIVED',"updatedAt"=now_at WHERE id=p_vehicle AND status='ACTIVE';
  ELSIF p_action='restore' THEN
   UPDATE scc."Vehicle" SET status='ACTIVE',"updatedAt"=now_at WHERE id=p_vehicle AND status='ARCHIVED';
  ELSE RETURN jsonb_build_object('status','invalid'); END IF;
 END IF;
 SELECT v.id INTO selected FROM scc."UserPreference" p JOIN scc."Vehicle" v ON v.id=p."lastVehicleId" AND v."garageId"=g AND v.status='ACTIVE' JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE p."userId"=u;
 IF selected IS NULL THEN
  SELECT v.id INTO selected FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v."garageId"=g AND v.status='ACTIVE' ORDER BY v."createdAt",v.id LIMIT 1;
  IF p_action<>'list' THEN UPDATE scc."UserPreference" SET "lastVehicleId"=selected,"updatedAt"=now_at WHERE "userId"=u; END IF;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'periodId',op.id,'nickname',v.nickname,'make',v."enteredMake",'model',v."enteredModel",'variant',v."enteredVariant",'engine',v."enteredEngine",'transmission',v."enteredTransmission",'drivetrain',v."enteredDrivetrain",'makeId',v."makeId",'modelId',v."modelId",'variantId',v."variantId",'catalogMake',vm.name,'catalogModel',mo.name,'catalogVariant',vv.code,'vehicleType',v."enteredVehicleType",'modelYear',v."modelYear",'status',v.status) ORDER BY v."createdAt",v.id),'[]'::jsonb) INTO result FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL LEFT JOIN scc."VehicleMake" vm ON vm.id=v."makeId" LEFT JOIN scc."VehicleModel" mo ON mo.id=v."modelId" LEFT JOIN scc."VehicleVariant" vv ON vv.id=v."variantId" WHERE v."garageId"=g AND v.status IN ('ACTIVE','ARCHIVED');
 SELECT jsonb_build_object(
 'makes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY name,id) FROM scc."VehicleMake" WHERE status='ACTIVE'),'[]'::jsonb),
 'models',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'makeId',m."makeId",'name',m.name) ORDER BY m.name,m.id) FROM scc."VehicleModel" m JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' WHERE m.status='ACTIVE'),'[]'::jsonb),
 'variants',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'modelId',v."modelId",'code',v.code,'market',v.market,'yearFrom',v."yearFrom",'yearTo',v."yearTo",'engine',en.code,'transmission',v.transmission,'drivetrain',v.drivetrain) ORDER BY v.code,v.id) FROM scc."VehicleVariant" v JOIN scc."VehicleModel" m ON m.id=v."modelId" AND m.status='ACTIVE' JOIN scc."VehicleMake" a ON a.id=m."makeId" AND a.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' LEFT JOIN scc."Engine" en ON en.id=v."engineId" WHERE v.status='ACTIVE' AND (en.id IS NULL OR en."makeId"=a.id)),'[]'::jsonb)
 ) INTO catalog;
 RETURN jsonb_build_object('status','ready','garageId',g,'selectedVehicleId',selected,'vehicles',result,'catalog',catalog);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) TO scc_app_login;

-- Separate private identifier operation, only encrypted envelopes are accepted or returned to API.
CREATE FUNCTION scc.personal_vehicle_identifiers(p_subject uuid,p_session uuid,p_vehicle uuid,p_action text,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; r text; v text; k text; now_at timestamptz:=statement_timestamp();
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('read','write') OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT ga.id INTO g FROM scc."Garage" ga JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id JOIN scc."Vehicle" ve ON ve."garageId"=ga.id JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=ve.id AND op."garageId"=ga.id AND op."endedAt" IS NULL
 WHERE ga.kind='PERSONAL' AND ga."createdById"=u AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL AND ve.id=p_vehicle AND ve.status='ACTIVE' FOR SHARE OF gm,ve,op;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_action='write' THEN
  IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF (SELECT count(*) FROM jsonb_each(p_payload))<>3 OR NOT(p_payload ?& ARRAY['registrationCiphertext','vinCiphertext','keyVersion']) OR p_payload->>'keyVersion' IS DISTINCT FROM 'v1'
   OR EXISTS(SELECT 1 FROM jsonb_each(p_payload) j WHERE j.key<>'keyVersion' AND (jsonb_typeof(j.value) NOT IN ('null','string') OR (jsonb_typeof(j.value)='string' AND (length(j.value#>>'{}')>555 OR (j.value#>>'{}') !~ '^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{2,}$'))))
  THEN RETURN jsonb_build_object('status','invalid'); END IF;
  INSERT INTO scc."VehiclePrivateIdentifier"(id,"vehicleId","registrationCiphertext","vinCiphertext","keyVersion","updatedAt")
  VALUES(gen_random_uuid(),p_vehicle,p_payload->>'registrationCiphertext',p_payload->>'vinCiphertext','v1',now_at)
  ON CONFLICT ("vehicleId") DO UPDATE SET "registrationCiphertext"=excluded."registrationCiphertext","vinCiphertext"=excluded."vinCiphertext","keyVersion"=excluded."keyVersion","updatedAt"=now_at;
 END IF;
 SELECT "registrationCiphertext","vinCiphertext","keyVersion" INTO r,v,k FROM scc."VehiclePrivateIdentifier" WHERE "vehicleId"=p_vehicle;
 RETURN jsonb_build_object('status','ready','registrationCiphertext',r,'vinCiphertext',v,'keyVersion',k);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb) TO scc_app_login;
COMMIT;
