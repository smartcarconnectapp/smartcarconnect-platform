-- A02 personal garage operation; additive owner-entered data, never published as catalog.
BEGIN;
ALTER TABLE scc."Vehicle" ADD COLUMN "enteredMake" text, ADD COLUMN "enteredModel" text, ADD COLUMN "enteredVariant" text, ADD COLUMN "enteredEngine" text, ADD COLUMN "enteredVehicleType" text;
ALTER TABLE scc."Vehicle" ADD CONSTRAINT ck_vehicle_entered_type CHECK ("enteredVehicleType" IS NULL OR "enteredVehicleType" IN ('CAR','PICKUP','MOTORCYCLE','HYBRID','EV','OTHER'));
CREATE UNIQUE INDEX personal_garage_creator_key ON scc."Garage"("createdById") WHERE kind='PERSONAL';
CREATE FUNCTION scc.personal_garage(p_subject uuid,p_session uuid,p_action text,p_vehicle uuid,p_details jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; g uuid; selected uuid; vehicle_status scc."VehicleStatus"; result jsonb; y integer; now_at timestamptz:=statement_timestamp();
BEGIN
 IF p_action IS NULL OR p_action NOT IN ('list','create','edit','select','archive','restore') OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT scc_auth_private.is_live_session(p_subject,p_session) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO g FROM scc."Garage" WHERE "createdById"=u AND kind='PERSONAL';
 IF g IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."GarageMembership" m WHERE m."garageId"=g AND m."userId"=u AND m.role='OWNER' AND m.status='ACTIVE' AND m."revokedAt" IS NULL) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF p_action IN ('create','edit') THEN
  IF p_vehicle IS NULL OR p_details IS NULL OR jsonb_typeof(p_details)<>'object' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF EXISTS(SELECT 1 FROM jsonb_each(p_details) j WHERE j.key NOT IN ('nickname','make','model','variant','engine','vehicleType','modelYear') OR (j.key<>'modelYear' AND (jsonb_typeof(j.value) NOT IN ('string','null') OR length(j.value#>>'{}')>120))) THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF coalesce(btrim(p_details->>'nickname'),'')='' AND coalesce(btrim(p_details->>'make'),'')='' AND coalesce(btrim(p_details->>'model'),'')='' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p_details->>'vehicleType' IS NOT NULL AND p_details->>'vehicleType' NOT IN ('CAR','PICKUP','MOTORCYCLE','HYBRID','EV','OTHER') THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF p_details->>'modelYear' IS NOT NULL THEN
   IF jsonb_typeof(p_details->'modelYear')<>'number' OR (p_details->>'modelYear') !~ '^[0-9]{4}$' THEN RETURN jsonb_build_object('status','invalid'); END IF;
   y:=(p_details->>'modelYear')::integer;
   IF y<1886 OR y>extract(year FROM now_at)+1 THEN RETURN jsonb_build_object('status','invalid'); END IF;
  END IF;
 END IF;
 IF p_action='create' THEN
  IF EXISTS(SELECT 1 FROM scc."Vehicle" WHERE id=p_vehicle) THEN
   IF NOT EXISTS(SELECT 1 FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=p_vehicle AND v."garageId"=g AND v.status='ACTIVE'
    AND v.nickname IS NOT DISTINCT FROM nullif(btrim(p_details->>'nickname'),'') AND v."enteredMake" IS NOT DISTINCT FROM nullif(btrim(p_details->>'make'),'') AND v."enteredModel" IS NOT DISTINCT FROM nullif(btrim(p_details->>'model'),'') AND v."enteredVariant" IS NOT DISTINCT FROM nullif(btrim(p_details->>'variant'),'') AND v."enteredEngine" IS NOT DISTINCT FROM nullif(btrim(p_details->>'engine'),'') AND v."enteredVehicleType" IS NOT DISTINCT FROM p_details->>'vehicleType' AND v."modelYear" IS NOT DISTINCT FROM y) THEN RETURN jsonb_build_object('status','denied'); END IF;
  ELSE
   IF g IS NULL THEN
    g:=gen_random_uuid();
    INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','โรงรถของฉัน',u,now_at);
    INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',now_at);
   END IF;
   INSERT INTO scc."Vehicle"(id,"garageId",nickname,"enteredMake","enteredModel","enteredVariant","enteredEngine","enteredVehicleType","modelYear","updatedAt") VALUES(p_vehicle,g,nullif(btrim(p_details->>'nickname'),''),nullif(btrim(p_details->>'make'),''),nullif(btrim(p_details->>'model'),''),nullif(btrim(p_details->>'variant'),''),nullif(btrim(p_details->>'engine'),''),p_details->>'vehicleType',y,now_at);
   INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(gen_random_uuid(),p_vehicle,g,now_at,now_at);
   UPDATE scc."UserPreference" SET "lastVehicleId"=p_vehicle,"updatedAt"=now_at WHERE "userId"=u;
  END IF;
 ELSIF p_action<>'list' THEN
  SELECT v.status INTO vehicle_status FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v.id=p_vehicle AND v."garageId"=g AND v.status IN ('ACTIVE','ARCHIVED') FOR UPDATE OF v;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF p_action='edit' AND vehicle_status='ACTIVE' THEN
   UPDATE scc."Vehicle" SET nickname=nullif(btrim(p_details->>'nickname'),''),"enteredMake"=nullif(btrim(p_details->>'make'),''),"enteredModel"=nullif(btrim(p_details->>'model'),''),"enteredVariant"=nullif(btrim(p_details->>'variant'),''),"enteredEngine"=nullif(btrim(p_details->>'engine'),''),"enteredVehicleType"=p_details->>'vehicleType',"modelYear"=y,"updatedAt"=now_at WHERE id=p_vehicle;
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',v.id,'periodId',op.id,'nickname',v.nickname,'make',v."enteredMake",'model',v."enteredModel",'variant',v."enteredVariant",'engine',v."enteredEngine",'vehicleType',v."enteredVehicleType",'modelYear',v."modelYear",'status',v.status) ORDER BY v."createdAt",v.id),'[]'::jsonb) INTO result FROM scc."Vehicle" v JOIN scc."VehicleOwnershipPeriod" op ON op."vehicleId"=v.id AND op."garageId"=g AND op."endedAt" IS NULL WHERE v."garageId"=g AND v.status IN ('ACTIVE','ARCHIVED');
 RETURN jsonb_build_object('status','ready','garageId',g,'selectedVehicleId',selected,'vehicles',result);
END $fn$;
REVOKE ALL ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) FROM %I',r); END IF; END LOOP; END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) TO scc_app_login;
COMMIT;
