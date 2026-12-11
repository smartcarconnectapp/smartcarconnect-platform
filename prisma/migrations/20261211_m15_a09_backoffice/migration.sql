-- A09 dedicated backoffice, delegated catalog-only roles. No new tables or role seed.
CREATE FUNCTION scc.a09_operator_role(p_operator uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE authority text; roles text[];
BEGIN
 SELECT "authorityKind"::text INTO authority FROM scc."PlatformOperator" WHERE id=p_operator AND status='ACTIVE' AND "activatedAt"<=statement_timestamp() AND "revokedAt" IS NULL;
 IF authority='OWNER' THEN RETURN 'OWNER';END IF;
 IF authority IS DISTINCT FROM 'STAFF' THEN RETURN NULL;END IF;
 SELECT array_agg(r.code) INTO roles FROM scc."PlatformRoleAssignment" a JOIN scc."PlatformRole" r ON r.id=a."roleId" WHERE a."operatorId"=p_operator AND a.state='ACTIVE' AND a."revokedAt" IS NULL AND a."startsAt"<=statement_timestamp() AND (a."expiresAt" IS NULL OR a."expiresAt">statement_timestamp()) AND r.status='ACTIVE' AND r.code IN ('A09_CATALOG_ADMIN','A09_CATALOG_STAFF');
 IF cardinality(roles)=1 THEN RETURN CASE roles[1] WHEN 'A09_CATALOG_ADMIN' THEN 'ADMIN' WHEN 'A09_CATALOG_STAFF' THEN 'STAFF' END;END IF;
 RETURN NULL;
END $fn$;
REVOKE ALL ON FUNCTION scc.a09_operator_role(uuid) FROM PUBLIC;

CREATE FUNCTION scc.a09_backoffice(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;op uuid;cap text;act text;target uuid;target_subject uuid;target_op uuid;target_kind text;target_status text;assignment uuid;rid uuid;role_id uuid;role_code text;digest text;prior scc."AuditEvent"%ROWTYPE;members jsonb;now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=statement_timestamp() FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 cap:=scc.a09_operator_role(op);
 IF cap IS NULL THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='access' THEN
  IF p_payload<>'{"action":"access"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSE
  IF cap<>'OWNER' THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act NOT IN ('grant','revoke') OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','role','assignmentId')) OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR (p_payload->>k) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'accountId')::uuid;rid:=(p_payload->>'requestId')::uuid;
  IF target=u THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act='grant' THEN
   IF jsonb_typeof(p_payload->'role') IS DISTINCT FROM 'string' OR p_payload->>'role' NOT IN ('ADMIN','STAFF') OR p_payload?'assignmentId' THEN RETURN jsonb_build_object('status','invalid');END IF;
   role_code:='A09_CATALOG_'||(p_payload->>'role');
  ELSE
   IF p_payload?'role' OR jsonb_typeof(p_payload->'assignmentId') IS DISTINCT FROM 'string' OR (p_payload->>'assignmentId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   assignment:=(p_payload->>'assignmentId')::uuid;
  END IF;
  digest:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'A09_TEAM_'||act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM digest THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   -- Lock target operator before changing assignments: catalog writes hold this same row.
   SELECT id,"authorityKind"::text,status::text INTO target_op,target_kind,target_status FROM scc."PlatformOperator" WHERE "userId"=target FOR UPDATE;
   IF target_kind='OWNER' THEN RETURN jsonb_build_object('status','denied');END IF;
   IF act='grant' THEN
    SELECT "authSubject" INTO target_subject FROM scc."AppUser" WHERE id=target AND status='ACTIVE' FOR SHARE;
    IF target_subject IS NULL OR NOT EXISTS(SELECT 1 FROM auth.identities WHERE user_id=target_subject) OR NOT EXISTS(SELECT 1 FROM auth.sessions s WHERE s.user_id=target_subject AND scc_auth_private.is_live_session(target_subject,s.id)) THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF target_op IS NOT NULL AND (target_status<>'REVOKED' OR EXISTS(SELECT 1 FROM scc."PlatformRoleAssignment" WHERE "operatorId"=target_op AND state='ACTIVE')) THEN RETURN jsonb_build_object('status','conflict');END IF;
    INSERT INTO scc."PlatformRole"(id,code,name,description,status,"updatedAt") VALUES(gen_random_uuid(),role_code,p_payload->>'role','A09 catalog only','ACTIVE',now_at) ON CONFLICT(code) DO NOTHING;
    SELECT id INTO role_id FROM scc."PlatformRole" WHERE code=role_code AND status='ACTIVE' AND description='A09 catalog only';
    IF role_id IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF target_op IS NULL THEN
     target_op:=gen_random_uuid();
     INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") VALUES(target_op,target,'STAFF','ACTIVE',now_at,now_at);
    ELSE
     UPDATE scc."PlatformOperator" SET status='ACTIVE',"activatedAt"=now_at,"revokedAt"=NULL,"updatedAt"=now_at WHERE id=target_op;
    END IF;
    assignment:=gen_random_uuid();
    INSERT INTO scc."PlatformRoleAssignment"(id,"operatorId","roleId","grantedById",state,"startsAt",reason,"updatedAt") VALUES(assignment,target_op,role_id,op,'ACTIVE',now_at,'Owner-authorized A09 catalog delegation',now_at);
   ELSE
    IF target_op IS NULL OR target_status<>'ACTIVE' OR NOT EXISTS(SELECT 1 FROM scc."PlatformRoleAssignment" a JOIN scc."PlatformRole" r ON r.id=a."roleId" WHERE a.id=assignment AND a."operatorId"=target_op AND a.state='ACTIVE' AND a."revokedAt" IS NULL AND r.code IN ('A09_CATALOG_ADMIN','A09_CATALOG_STAFF')) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."PlatformRoleAssignment" SET state='REVOKED',"revokedAt"=now_at,"revokedById"=op,"updatedAt"=now_at WHERE id=assignment;
    IF NOT EXISTS(SELECT 1 FROM scc."PlatformRoleAssignment" WHERE "operatorId"=target_op AND state='ACTIVE') THEN UPDATE scc."PlatformOperator" SET status='REVOKED',"revokedAt"=now_at,"updatedAt"=now_at WHERE id=target_op;END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt") VALUES(rid,u,op,'A09_TEAM_'||act,'PlatformOperator',target_op::text,now_at,rid::text,jsonb_build_object('digest',digest,'accountId',target,'assignmentId',assignment,'role',role_code),now_at);
  END IF;
 END IF;
 members:='[]'::jsonb;
 IF cap='OWNER' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('accountId',o."userId",'role',CASE r.code WHEN 'A09_CATALOG_ADMIN' THEN 'ADMIN' ELSE 'STAFF' END,'assignmentId',a.id,'active',a.state='ACTIVE' AND o.status='ACTIVE') ORDER BY a."createdAt" DESC),'[]') INTO members
  FROM scc."PlatformOperator" o JOIN scc."PlatformRoleAssignment" a ON a."operatorId"=o.id JOIN scc."PlatformRole" r ON r.id=a."roleId"
  WHERE o."authorityKind"='STAFF' AND r.code IN ('A09_CATALOG_ADMIN','A09_CATALOG_STAFF');
 END IF;
 RETURN jsonb_build_object('status','ready','role',cap,'members',members);
END $fn$;
REVOKE ALL ON FUNCTION scc.a09_backoffice(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.a09_backoffice(uuid,uuid,jsonb),scc.a09_operator_role(uuid) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a09_backoffice(uuid,uuid,jsonb) TO scc_app_login;

CREATE OR REPLACE FUNCTION scc.curated_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;op uuid;cap text;act text;pid uuid;rid uuid;ev uuid;digest text;rev integer;old scc."Product"%ROWTYPE;prior scc."AuditEvent"%ROWTYPE;items jsonb;cats jsonb;more boolean;vsrc uuid;fsrc uuid;rsrc uuid;psrc uuid;mk uuid;md uuid;eng uuid;vid uuid;mf uuid;part uuid;fit uuid;catid uuid;spec uuid;task uuid;qty numeric;fluid boolean;why text;now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 -- Serialize owner mutation and recheck live role; ordinary personal garage OWNER is not a platform operator.
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND status='ACTIVE' AND "activatedAt"<=statement_timestamp() AND "revokedAt" IS NULL FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 cap:=scc.a09_operator_role(op);
 IF cap IS NULL OR (cap='STAFF' AND act NOT IN ('list','create','edit')) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSE
  IF act NOT IN ('create','edit','disable','approve','reject') OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  IF act='create' THEN pid:=rid;
  ELSE
   IF jsonb_typeof(p_payload->'productId') IS DISTINCT FROM 'string' OR (p_payload->>'productId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   pid:=(p_payload->>'productId')::uuid;rev:=(p_payload->>'expectedRevision')::int;
  END IF;
  IF act='approve' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision','manufacturer','partIdentity','make','model','engine','variant','yearFrom','yearTo','transmission','drivetrain','variantReference','fitmentReference','reviewReason','confirmed','specCode','viscosity','standard','requirementReference','specReference','quantity')) THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR EXISTS(SELECT 1 FROM unnest(ARRAY['manufacturer','partIdentity','make','model','engine','variant','transmission','drivetrain','variantReference','fitmentReference','reviewReason']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR length(btrim(p_payload->>k)) NOT BETWEEN 1 AND CASE WHEN k IN ('variantReference','fitmentReference') THEN 2048 WHEN k='reviewReason' THEN 1000 ELSE 160 END) THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF EXISTS(SELECT 1 FROM unnest(ARRAY['yearFrom','yearTo']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'number' OR (p_payload->>k) !~ '^[0-9]{4}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF (p_payload->>'yearFrom')::int<1886 OR (p_payload->>'yearTo')::int>extract(year FROM now_at)+1 OR (p_payload->>'yearFrom')::int>(p_payload->>'yearTo')::int OR EXISTS(SELECT 1 FROM unnest(ARRAY['variantReference','fitmentReference']) k WHERE (p_payload->>k) !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSIF act='reject' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision','reviewReason')) OR jsonb_typeof(p_payload->'reviewReason') IS DISTINCT FROM 'string' OR length(btrim(p_payload->>'reviewReason')) NOT BETWEEN 1 AND 1000 THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSIF act='disable' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision','title','category','listingUrl','listingVariant','imageUrl','fitmentNote','sourceReference','rightsNote')) OR (act='create' AND (p_payload?'productId' OR p_payload?'expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF EXISTS(SELECT 1 FROM unnest(ARRAY['title','category','listingUrl','listingVariant','imageUrl','fitmentNote','sourceReference','rightsNote']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF length(btrim(p_payload->>'title')) NOT BETWEEN 1 AND 200 OR length(btrim(p_payload->>'listingVariant')) NOT BETWEEN 1 AND 200 OR length(btrim(p_payload->>'fitmentNote')) NOT BETWEEN 1 AND 1000 OR length(btrim(p_payload->>'rightsNote')) NOT BETWEEN 1 AND 500 OR length(p_payload->>'listingUrl')>2048 OR length(p_payload->>'sourceReference')>2048 OR length(p_payload->>'imageUrl')>2048 THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF (p_payload->>'listingUrl') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$' OR (p_payload->>'sourceReference') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$' OR ((p_payload->>'imageUrl')<>'' AND (p_payload->>'imageUrl') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$') OR NOT EXISTS(SELECT 1 FROM scc."PartCategory" WHERE code=p_payload->>'category') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  PERFORM pg_advisory_xact_lock(90520261211);
  digest:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior."entityRef" IS DISTINCT FROM pid::text OR prior.action IS DISTINCT FROM 'A09_'||act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM digest THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   SELECT * INTO old FROM scc."Product" WHERE id=pid FOR UPDATE;
   IF act='create' THEN
    IF FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF NOT FOUND OR old."curationRevision"=0 OR old."curationRevision"<>rev OR old.status='RETIRED' OR (act='edit' AND (old.status<>'DRAFT' OR old."partId" IS NOT NULL)) THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   IF act IN ('approve','reject') THEN
    IF old.status<>'DRAFT' OR old."partId" IS NOT NULL OR NOT EXISTS(SELECT 1 FROM scc."CatalogReview" r WHERE r."productId"=pid AND r."evidenceId"=old."curationEvidenceId" AND r.state='PENDING') THEN RETURN jsonb_build_object('status','conflict');END IF;
    why:=btrim(p_payload->>'reviewReason');
    IF act='reject' THEN
     UPDATE scc."EvidenceSource" SET "reviewStatus"='REJECTED',"updatedAt"=now_at WHERE id=old."curationEvidenceId" AND "reviewStatus"='UNVERIFIED';
     UPDATE scc."CatalogReview" SET state='REJECTED',"reviewerId"=op,reason=why,"decidedAt"=now_at,"updatedAt"=now_at WHERE "productId"=pid AND state='PENDING';
     UPDATE scc."Product" SET "curationRevision"="curationRevision"+1,"updatedAt"=now_at WHERE id=pid;
    ELSE
     fluid:=old."curationCategoryCode" IN ('ENGINE_OIL','TRANSMISSION_FLUID','DIFFERENTIAL_FLUID','COOLANT');
     IF fluid THEN
      IF EXISTS(SELECT 1 FROM unnest(ARRAY['specCode','viscosity','standard','requirementReference','specReference','quantity']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string') OR length(btrim(p_payload->>'specCode')) NOT BETWEEN 1 AND 160 OR length(btrim(p_payload->>'standard')) NOT BETWEEN 1 AND 160 OR length(btrim(p_payload->>'viscosity'))>160 OR EXISTS(SELECT 1 FROM unnest(ARRAY['requirementReference','specReference']) k WHERE length(p_payload->>k)>2048 OR (p_payload->>k) !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$') OR (p_payload->>'quantity'<>'' AND (p_payload->>'quantity') !~ '^[0-9]{1,6}(\.[0-9]{1,4})?$') THEN RETURN jsonb_build_object('status','invalid');END IF;
      qty:=nullif(p_payload->>'quantity','')::numeric;IF qty IS NOT NULL AND qty<=0 THEN RETURN jsonb_build_object('status','invalid');END IF;
      SELECT id INTO task FROM scc."MaintenanceTask" WHERE code=old."curationCategoryCode" AND status='ACTIVE';
      IF task IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
     ELSIF p_payload ?| ARRAY['specCode','viscosity','standard','requirementReference','specReference','quantity'] THEN RETURN jsonb_build_object('status','invalid');END IF;
     BEGIN
      IF NOT EXISTS(SELECT 1 FROM scc."EvidenceSource" WHERE id=old."curationEvidenceId" AND "reviewStatus"='UNVERIFIED') THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='source conflict';END IF;
      SELECT id INTO catid FROM scc."PartCategory" WHERE code=old."curationCategoryCode";
      vsrc:=gen_random_uuid();fsrc:=gen_random_uuid();
      INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","rightsNote","reviewStatus","updatedAt") VALUES
       (vsrc,'Owner-reviewed vehicle identity',p_payload->>'variantReference',now_at,why,'VERIFIED',now_at),
       (fsrc,'Owner-reviewed product fitment',p_payload->>'fitmentReference',now_at,why,'VERIFIED',now_at);
      INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),lower(btrim(p_payload->>'make')),btrim(p_payload->>'make'),'ACTIVE',now_at) ON CONFLICT(code) DO NOTHING;
      SELECT id INTO mk FROM scc."VehicleMake" WHERE code=lower(btrim(p_payload->>'make')) AND status='ACTIVE';
      IF mk IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='make conflict';END IF;
      INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES(gen_random_uuid(),mk,lower(btrim(p_payload->>'model')),btrim(p_payload->>'model'),'ACTIVE',now_at) ON CONFLICT("makeId",code) DO NOTHING;
      SELECT id INTO md FROM scc."VehicleModel" WHERE "makeId"=mk AND code=lower(btrim(p_payload->>'model')) AND status='ACTIVE';
      IF md IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='model conflict';END IF;
      INSERT INTO scc."Engine"(id,"makeId",code,"evidenceId","updatedAt") VALUES(gen_random_uuid(),mk,upper(btrim(p_payload->>'engine')),vsrc,now_at) ON CONFLICT("makeId",code) DO NOTHING;
      SELECT en.id INTO eng FROM scc."Engine" en JOIN scc."EvidenceSource" e ON e.id=en."evidenceId" WHERE en."makeId"=mk AND en.code=upper(btrim(p_payload->>'engine')) AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=now_at AND length(btrim(e.reference))>0;
      IF eng IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='engine conflict';END IF;
      INSERT INTO scc."VehicleVariant"(id,"modelId","engineId",code,market,"yearFrom","yearTo",transmission,drivetrain,"evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),md,eng,upper(btrim(p_payload->>'variant')),'TH',(p_payload->>'yearFrom')::int,(p_payload->>'yearTo')::int,btrim(p_payload->>'transmission'),btrim(p_payload->>'drivetrain'),vsrc,'ACTIVE',now_at) ON CONFLICT("modelId",market,code) DO NOTHING;
      SELECT v.id INTO vid FROM scc."VehicleVariant" v JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" WHERE v."modelId"=md AND v.market='TH' AND v.code=upper(btrim(p_payload->>'variant')) AND v."engineId"=eng AND v."yearFrom"=(p_payload->>'yearFrom')::int AND v."yearTo"=(p_payload->>'yearTo')::int AND v.transmission=btrim(p_payload->>'transmission') AND v.drivetrain=btrim(p_payload->>'drivetrain') AND v.status='ACTIVE' AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=now_at AND length(btrim(e.reference))>0;
      IF vid IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='variant conflict';END IF;
      INSERT INTO scc."Manufacturer"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),lower(btrim(p_payload->>'manufacturer')),btrim(p_payload->>'manufacturer'),'ACTIVE',now_at) ON CONFLICT(code) DO NOTHING;
      SELECT id INTO mf FROM scc."Manufacturer" WHERE code=lower(btrim(p_payload->>'manufacturer')) AND status='ACTIVE';
      IF mf IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='manufacturer conflict';END IF;
      INSERT INTO scc."Part"(id,"manufacturerId","categoryId","partCode","normalizedCode",name,kind,status,"updatedAt") VALUES(gen_random_uuid(),mf,catid,btrim(p_payload->>'partIdentity'),upper(btrim(p_payload->>'partIdentity')),old.title,'UNKNOWN','ACTIVE',now_at) ON CONFLICT("manufacturerId","normalizedCode") DO NOTHING;
      SELECT id INTO part FROM scc."Part" WHERE "manufacturerId"=mf AND "normalizedCode"=upper(btrim(p_payload->>'partIdentity')) AND "categoryId"=catid AND status='ACTIVE';
      IF part IS NULL THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='part conflict';END IF;
      IF EXISTS(SELECT 1 FROM scc."PartCompatibility" f JOIN scc."EvidenceSource" e ON e.id=f."evidenceId" WHERE f."partId"=part AND f."variantId"=vid AND (f."validFrom" IS NULL OR f."validFrom"<=(now_at AT TIME ZONE 'Asia/Bangkok')::date) AND (f."validTo" IS NULL OR f."validTo">=(now_at AT TIME ZONE 'Asia/Bangkok')::date) AND (f."verificationStatus"<>'VERIFIED' OR e."reviewStatus"<>'VERIFIED' OR e."observedAt">now_at OR length(btrim(e.reference))=0 OR f."verifiedAt" IS NULL OR f."verifiedAt">now_at OR nullif(btrim(f.conditions),'') IS NOT NULL)) THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='fitment conflict';END IF;
      fit:=gen_random_uuid();
      INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId","verificationStatus","verifiedAt","updatedAt") VALUES(fit,part,vid,fsrc,'VERIFIED',now_at,now_at);
      IF fluid THEN
       INSERT INTO scc."LubricantSpecification"(id,code,"fluidType",viscosity,standard,"updatedAt") VALUES(gen_random_uuid(),upper(btrim(p_payload->>'specCode')),old."curationCategoryCode",nullif(btrim(p_payload->>'viscosity'),''),btrim(p_payload->>'standard'),now_at) ON CONFLICT(code) DO NOTHING;
       SELECT id INTO spec FROM scc."LubricantSpecification" WHERE code=upper(btrim(p_payload->>'specCode')) AND "fluidType"=old."curationCategoryCode" AND viscosity IS NOT DISTINCT FROM nullif(btrim(p_payload->>'viscosity'),'') AND standard=btrim(p_payload->>'standard');
       IF spec IS NULL OR EXISTS(SELECT 1 FROM scc."LubricantRequirement" r JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" WHERE r."variantId"=vid AND r."taskId"=task AND (r."specificationId"<>spec OR r.quantity IS DISTINCT FROM qty OR r.unit<>'L' OR r."verificationStatus"<>'VERIFIED' OR e."reviewStatus"<>'VERIFIED' OR nullif(btrim(r.condition),'') IS NOT NULL OR e."observedAt">now_at OR length(btrim(e.reference))=0)) OR EXISTS(SELECT 1 FROM scc."PartLubricantSpecification" r JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" WHERE r."partId"=part AND r."specificationId"=spec AND (r."verificationStatus"<>'VERIFIED' OR e."reviewStatus"<>'VERIFIED' OR e."observedAt">now_at OR length(btrim(e.reference))=0)) THEN RAISE EXCEPTION USING ERRCODE='P0901',MESSAGE='lubricant conflict';END IF;
       rsrc:=gen_random_uuid();psrc:=gen_random_uuid();
       INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","rightsNote","reviewStatus","updatedAt") VALUES(rsrc,'Owner-reviewed vehicle fluid requirement',p_payload->>'requirementReference',now_at,why,'VERIFIED',now_at),(psrc,'Owner-reviewed product fluid specification',p_payload->>'specReference',now_at,why,'VERIFIED',now_at);
       INSERT INTO scc."LubricantRequirement"(id,"variantId","taskId","specificationId","evidenceId",quantity,unit,"verificationStatus","updatedAt") VALUES(gen_random_uuid(),vid,task,spec,rsrc,qty,'L','VERIFIED',now_at);
       INSERT INTO scc."PartLubricantSpecification"(id,"partId","specificationId","evidenceId","verificationStatus","updatedAt") VALUES(gen_random_uuid(),part,spec,psrc,'VERIFIED',now_at);
      END IF;
      UPDATE scc."EvidenceSource" SET "reviewStatus"='VERIFIED',"updatedAt"=now_at WHERE id=old."curationEvidenceId";
      UPDATE scc."CatalogReview" SET state='APPROVED',"reviewerId"=op,reason=why,"decidedAt"=now_at,"updatedAt"=now_at WHERE "productId"=pid AND state='PENDING';
      INSERT INTO scc."CatalogReview"(id,"partCompatibilityId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt") VALUES(gen_random_uuid(),fit,fsrc,op,'APPROVED',digest,why,now_at,now_at);
      UPDATE scc."Product" SET status='ACTIVE',"manufacturerId"=mf,"partId"=part,"partEvidenceId"=old."curationEvidenceId","partVerificationStatus"='VERIFIED',"curationRevision"="curationRevision"+1,"updatedAt"=now_at WHERE id=pid;
     EXCEPTION WHEN SQLSTATE 'P0901' THEN RETURN jsonb_build_object('status','conflict','reason',SQLERRM);
     END;
    END IF;
   ELSIF act='disable' THEN
    UPDATE scc."Product" SET status='RETIRED',"curationRevision"="curationRevision"+1,"updatedAt"=now_at WHERE id=pid;
    UPDATE scc."CatalogReview" SET state='WITHDRAWN',"decidedAt"=now_at,"updatedAt"=now_at WHERE "productId"=pid AND state='PENDING';
   ELSE
    -- Text/URL references only: no fetch, no seller trust, no verification upgrade.
    ev:=gen_random_uuid();
    INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","rightsNote","reviewStatus","updatedAt") VALUES(ev,btrim(p_payload->>'title'),p_payload->>'sourceReference',now_at,btrim(p_payload->>'rightsNote'),'UNVERIFIED',now_at);
    IF act='create' THEN
     INSERT INTO scc."Product"(id,title,status,"curationCategoryCode","curationListingUrl","curationListingVariant","curationImageUrl","curationFitmentNote","curationEvidenceId","curationRevision","updatedAt") VALUES(pid,btrim(p_payload->>'title'),'DRAFT',p_payload->>'category',p_payload->>'listingUrl',btrim(p_payload->>'listingVariant'),nullif(p_payload->>'imageUrl',''),btrim(p_payload->>'fitmentNote'),ev,1,now_at);
    ELSE
     UPDATE scc."Product" SET title=btrim(p_payload->>'title'),"curationCategoryCode"=p_payload->>'category',"curationListingUrl"=p_payload->>'listingUrl',"curationListingVariant"=btrim(p_payload->>'listingVariant'),"curationImageUrl"=nullif(p_payload->>'imageUrl',''),"curationFitmentNote"=btrim(p_payload->>'fitmentNote'),"curationEvidenceId"=ev,"curationRevision"="curationRevision"+1,"updatedAt"=now_at WHERE id=pid;
     UPDATE scc."CatalogReview" SET state='WITHDRAWN',"decidedAt"=now_at,"updatedAt"=now_at WHERE "productId"=pid AND state='PENDING';
    END IF;
    INSERT INTO scc."CatalogReview"(id,"productId","evidenceId","reviewerId",state,"targetDigest",reason,"updatedAt") VALUES(gen_random_uuid(),pid,ev,op,'PENDING',digest,'A09 curated draft; actual evidence review required',now_at);
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt") VALUES(rid,u,op,'A09_'||act,'Product',pid::text,now_at,rid::text,jsonb_build_object('digest',digest),now_at);
  END IF;
 END IF;
 SELECT coalesce(jsonb_agg(j ORDER BY n) FILTER(WHERE n<=100),'[]'),count(*)>100 INTO items,more FROM (
 SELECT row_number() OVER(ORDER BY p."updatedAt" DESC,p.id) n,jsonb_build_object('id',p.id,'title',p.title,'status',p.status,'revision',p."curationRevision",'category',p."curationCategoryCode",'listingUrl',p."curationListingUrl",'listingVariant',p."curationListingVariant",'imageUrl',coalesce(p."curationImageUrl",''),'fitmentNote',p."curationFitmentNote",'sourceReference',e.reference,'rightsNote',e."rightsNote",'evidenceStatus',e."reviewStatus") j
 FROM scc."Product" p JOIN scc."EvidenceSource" e ON e.id=p."curationEvidenceId" WHERE p."curationRevision">0 ORDER BY p."updatedAt" DESC,p.id LIMIT 101) q;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',code,'name',name) ORDER BY name),'[]') INTO cats FROM scc."PartCategory";
 RETURN jsonb_build_object('status','ready','items',items,'categories',cats,'truncated',more,'role',cap);
END $fn$;
