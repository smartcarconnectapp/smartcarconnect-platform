-- M26: additive private categories; retain legacy scopes and support neutral new bookmarks.
BEGIN;
ALTER TABLE scc."SavedProduct" DROP CONSTRAINT "SavedProduct_scope_check", ADD CONSTRAINT "SavedProduct_scope_check" CHECK(scope IN ('VEHICLE','PERSONAL','UNCLASSIFIED'));
CREATE OR REPLACE FUNCTION scc.personal_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; act text; rid uuid; target uuid; item scc."SavedProduct"%ROWTYPE; ev scc."SavedProductEvent"%ROWTYPE;
 url_value text; title_value text; category_value text; scope_value text; expected integer; event_kind text; items jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 -- Serialize writes per actual account, not caller-selected user/garage.
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='export' THEN
  IF p_payload<>'{"action":"export"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'originalUrl',p."originalUrl",'title',p.title,'category',p.category,'scope',p.scope,'createdAt',p."createdAt",'updatedAt',p."updatedAt",'events',
    (SELECT coalesce(jsonb_agg(jsonb_build_object('kind',e.kind,'occurredAt',e."occurredAt") ORDER BY e."occurredAt",e.id),'[]'::jsonb) FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id)) ORDER BY p."createdAt",p.id),'[]'::jsonb) INTO items FROM scc."SavedProduct" p WHERE p."userId"=u;
  RETURN jsonb_build_object('status','ready','items',items,'exportedAt',now_at);
 ELSIF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF act='save' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','url','scope'))
   OR jsonb_typeof(p_payload->'url') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;

   OR (p_payload?'scope' AND jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;url_value:=btrim(p_payload->>'url');scope_value:=coalesce(p_payload->>'scope','VEHICLE');
  IF scope_value NOT IN ('VEHICLE','PERSONAL','UNCLASSIFIED') OR length(url_value) NOT BETWEEN 12 AND 2000
   OR url_value !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+
CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;

   OR url_value ~ '[[:space:][:cntrl:]]' OR position(chr(92) in url_value)>0 THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=rid;
  IF FOUND THEN
   IF item."userId"<>u OR item."originalUrl"<>url_value THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSIF scope_value<>'UNCLASSIFIED' AND EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value AND scope<>scope_value) THEN
   RETURN jsonb_build_object('status','conflict');
  ELSIF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value) THEN
   IF (SELECT count(*) FROM scc."SavedProduct" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   INSERT INTO scc."SavedProduct"(id,"userId","originalUrl",scope,"updatedAt") VALUES(rid,u,url_value,scope_value,now_at);
  END IF;
 ELSIF act IN ('edit','remove','click','confirmPurchase') THEN
  IF jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
 THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=target AND "userId"=u;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act IN ('edit','remove') THEN
   IF jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}
CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
 THEN RETURN jsonb_build_object('status','invalid');END IF;
   expected:=(p_payload->>'expectedRevision')::int;
   IF act='edit' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','expectedRevision','title','category','scope'))
     OR jsonb_typeof(p_payload->'title') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string'
     OR jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    title_value:=nullif(btrim(p_payload->>'title'),'');category_value:=nullif(btrim(p_payload->>'category'),'');scope_value:=p_payload->>'scope';
    IF length(title_value)>160 OR length(category_value)>60 OR scope_value NOT IN ('VEHICLE','PERSONAL','UNCLASSIFIED') THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF item.revision=expected THEN
     UPDATE scc."SavedProduct" SET title=title_value,category=category_value,scope=scope_value,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    ELSIF NOT (item.revision=expected+1 AND item.title IS NOT DISTINCT FROM title_value AND item.category IS NOT DISTINCT FROM category_value AND item.scope=scope_value) THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF item.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
    DELETE FROM scc."SavedProduct" WHERE id=target AND "userId"=u;
   END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','requestId'))
    OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
 THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;event_kind:=CASE act WHEN 'click' THEN 'REORDER_CLICK' ELSE 'PURCHASE_CONFIRMED' END;
   SELECT * INTO ev FROM scc."SavedProductEvent" WHERE id=rid;
   IF FOUND THEN
    IF ev."savedProductId"<>target OR ev.kind<>event_kind THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE INSERT INTO scc."SavedProductEvent"(id,"savedProductId",kind,"occurredAt") VALUES(rid,target,event_kind,now_at);END IF;
  END IF;
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'url',p."originalUrl",'title',p.title,'category',p.category,'scope',p.scope,'revision',p.revision,'createdAt',p."createdAt",'clickCount',stats.clicks,'purchaseCount',stats.purchases,'lastPurchase',stats.last_purchase) ORDER BY p."createdAt" DESC,p.id),'[]'::jsonb) INTO items
 FROM scc."SavedProduct" p CROSS JOIN LATERAL (
 SELECT count(*) FILTER (WHERE e.kind='REORDER_CLICK') clicks,count(*) FILTER (WHERE e.kind='PURCHASE_CONFIRMED') purchases,
 max(e."occurredAt") FILTER (WHERE e.kind='PURCHASE_CONFIRMED') last_purchase FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id
 ) stats WHERE p."userId"=u;
 RETURN jsonb_build_object('status','ready','items',items);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $fn$;

CREATE TABLE scc."SavedProductCategory" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 60 AND name=btrim(name)),
 "normalizedName" text NOT NULL CHECK("normalizedName"=lower(normalize(btrim(name),NFC))),
 "iconKey" text NOT NULL DEFAULT 'package' CHECK("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 UNIQUE("userId","normalizedName"), UNIQUE(id,"userId")
);
ALTER TABLE scc."SavedProductCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProductCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."SavedProduct" ADD COLUMN "categoryId" uuid,
 ADD CONSTRAINT "SavedProduct_categoryId_userId_fkey" FOREIGN KEY("categoryId","userId")
 REFERENCES scc."SavedProductCategory"(id,"userId") ON DELETE NO ACTION ON UPDATE CASCADE;
CREATE INDEX "SavedProduct_userId_categoryId_idx" ON scc."SavedProduct"("userId","categoryId");

-- One owner-scoped normalized category per existing meaningful legacy label.
INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
SELECT gen_random_uuid(),"userId",min(btrim(category)),lower(normalize(btrim(category),NFC)),statement_timestamp()
FROM scc."SavedProduct" WHERE nullif(btrim(category),'') IS NOT NULL
GROUP BY "userId",lower(normalize(btrim(category),NFC));
UPDATE scc."SavedProduct" p SET "categoryId"=c.id,category=c.name
FROM scc."SavedProductCategory" c
WHERE p."userId"=c."userId" AND lower(normalize(btrim(p.category),NFC))=c."normalizedName";
UPDATE scc."SavedProduct" SET category=NULL WHERE btrim(category)='';

-- Preserve old clients and one writer: old free-text category becomes a compatibility projection.
-- The canonical category ID is always resolved from the authenticated writer's private owner.
CREATE FUNCTION scc.commerce_saved_category_sync() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c scc."SavedProductCategory"%ROWTYPE; label text; k text;
BEGIN
 label:=nullif(btrim(NEW.category),'');
 IF label IS NULL THEN NEW.category:=NULL;NEW."categoryId":=NULL;RETURN NEW;END IF;
 IF length(label)>60 THEN RAISE EXCEPTION 'invalid category' USING ERRCODE='23514';END IF;
 k:=lower(normalize(label,NFC));
 SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 IF NOT FOUND THEN
  IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId")>=200 THEN
   RAISE EXCEPTION 'category limit' USING ERRCODE='23514';
  END IF;
  INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","updatedAt")
  VALUES(gen_random_uuid(),NEW."userId",label,k,statement_timestamp())
  ON CONFLICT ("userId","normalizedName") DO NOTHING;
  SELECT * INTO STRICT c FROM scc."SavedProductCategory" WHERE "userId"=NEW."userId" AND "normalizedName"=k;
 END IF;
 NEW."categoryId":=c.id;NEW.category:=c.name;RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION scc.commerce_saved_category_sync() FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE TRIGGER commerce_saved_category_sync BEFORE INSERT OR UPDATE OF category,"categoryId","userId"
ON scc."SavedProduct" FOR EACH ROW EXECUTE FUNCTION scc.commerce_saved_category_sync();

-- Preserve the exact M18 identity and link policy; no duplicate reorder/event writer.
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO commerce_saved_products_m18;
REVOKE ALL ON FUNCTION scc.commerce_saved_products_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId") ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
