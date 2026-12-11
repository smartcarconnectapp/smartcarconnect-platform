-- A09 curated drafts. Add fields to existing Product, no model/table additions.
ALTER TABLE scc."Product"
 ADD COLUMN "curationCategoryCode" text,
 ADD COLUMN "curationListingUrl" text,
 ADD COLUMN "curationListingVariant" text,
 ADD COLUMN "curationImageUrl" text,
 ADD COLUMN "curationFitmentNote" text,
 ADD COLUMN "curationEvidenceId" uuid,
 ADD COLUMN "curationRevision" integer NOT NULL DEFAULT 0,
 ADD CONSTRAINT "Product_curationCategoryCode_fkey" FOREIGN KEY ("curationCategoryCode") REFERENCES scc."PartCategory"(code) ON DELETE RESTRICT ON UPDATE CASCADE,
 ADD CONSTRAINT "Product_curationEvidenceId_fkey" FOREIGN KEY ("curationEvidenceId") REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 ADD CONSTRAINT "ck_product_curation_metadata" CHECK (
 ("curationRevision"=0 AND num_nonnulls("curationCategoryCode","curationListingUrl","curationListingVariant","curationImageUrl","curationFitmentNote","curationEvidenceId")=0)
 OR ("curationRevision">0 AND "curationCategoryCode" IS NOT NULL AND "curationListingUrl" IS NOT NULL AND "curationListingVariant" IS NOT NULL AND "curationFitmentNote" IS NOT NULL AND "curationEvidenceId" IS NOT NULL));
CREATE FUNCTION scc.curated_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid;op uuid;act text;pid uuid;rid uuid;ev uuid;digest text;rev integer;old scc."Product"%ROWTYPE;prior scc."AuditEvent"%ROWTYPE;items jsonb;cats jsonb;more boolean;now_at timestamptz:=clock_timestamp();
BEGIN
 IF p_subject IS NULL OR p_session IS NULL OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 -- Serialize owner mutation and recheck live role; ordinary personal garage OWNER is not a platform operator.
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "activatedAt"<=statement_timestamp() AND "revokedAt" IS NULL FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSE
  IF act NOT IN ('create','edit','disable') OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  IF act='create' THEN pid:=rid;
  ELSE
   IF jsonb_typeof(p_payload->'productId') IS DISTINCT FROM 'string' OR (p_payload->>'productId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   pid:=(p_payload->>'productId')::uuid;rev:=(p_payload->>'expectedRevision')::int;
  END IF;
  IF act='disable' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision','title','category','listingUrl','listingVariant','imageUrl','fitmentNote','sourceReference','rightsNote')) OR (act='create' AND (p_payload?'productId' OR p_payload?'expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF EXISTS(SELECT 1 FROM unnest(ARRAY['title','category','listingUrl','listingVariant','imageUrl','fitmentNote','sourceReference','rightsNote']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF length(btrim(p_payload->>'title')) NOT BETWEEN 1 AND 200 OR length(btrim(p_payload->>'listingVariant')) NOT BETWEEN 1 AND 200 OR length(btrim(p_payload->>'fitmentNote')) NOT BETWEEN 1 AND 1000 OR length(btrim(p_payload->>'rightsNote')) NOT BETWEEN 1 AND 500 OR length(p_payload->>'listingUrl')>2048 OR length(p_payload->>'sourceReference')>2048 OR length(p_payload->>'imageUrl')>2048 THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF (p_payload->>'listingUrl') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$' OR (p_payload->>'sourceReference') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$' OR ((p_payload->>'imageUrl')<>'' AND (p_payload->>'imageUrl') !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]+/[^[:space:]]+$') OR NOT EXISTS(SELECT 1 FROM scc."PartCategory" WHERE code=p_payload->>'category') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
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
   IF act='disable' THEN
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
 RETURN jsonb_build_object('status','ready','items',items,'categories',cats,'truncated',more);
END $fn$;
REVOKE ALL ON FUNCTION scc.curated_products(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.curated_products(uuid,uuid,jsonb) FROM %I',r);END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.curated_products(uuid,uuid,jsonb) TO scc_app_login;
