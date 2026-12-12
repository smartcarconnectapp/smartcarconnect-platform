BEGIN;
-- A10: private user bookmarks and explicit activity, not shared catalog or Expense.
CREATE TABLE scc."SavedProduct" (
 id uuid PRIMARY KEY, "userId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 "originalUrl" text NOT NULL, title text, category text, scope text NOT NULL DEFAULT 'VEHICLE',
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL,
 CHECK(scope IN ('VEHICLE','PERSONAL')), CHECK(title IS NULL OR length(title) BETWEEN 1 AND 160),
 CHECK(category IS NULL OR length(category) BETWEEN 1 AND 60),
 CHECK(length("originalUrl") BETWEEN 12 AND 2000 AND "originalUrl" ~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+$'
 AND "originalUrl" !~ '[[:space:][:cntrl:]]' AND position(chr(92) in "originalUrl")=0)
);
CREATE INDEX "SavedProduct_userId_scope_createdAt_idx" ON scc."SavedProduct"("userId",scope,"createdAt");
CREATE TABLE scc."SavedProductEvent" (
 id uuid PRIMARY KEY, "savedProductId" uuid NOT NULL REFERENCES scc."SavedProduct"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 kind text NOT NULL CHECK(kind IN ('REORDER_CLICK','PURCHASE_CONFIRMED')),
 "occurredAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX "SavedProductEvent_savedProductId_kind_occurredAt_idx" ON scc."SavedProductEvent"("savedProductId",kind,"occurredAt");
ALTER TABLE scc."SavedProduct" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."SavedProductEvent" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."SavedProduct",scc."SavedProductEvent" FROM PUBLIC,scc_app_login;
CREATE FUNCTION scc.personal_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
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
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload?'scope' AND jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;url_value:=btrim(p_payload->>'url');scope_value:=coalesce(p_payload->>'scope','VEHICLE');
  IF scope_value NOT IN ('VEHICLE','PERSONAL') OR length(url_value) NOT BETWEEN 12 AND 2000
   OR url_value !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+$'
   OR url_value ~ '[[:space:][:cntrl:]]' OR position(chr(92) in url_value)>0 THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=rid;
  IF FOUND THEN
   IF item."userId"<>u OR item."originalUrl"<>url_value THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSIF EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value AND scope<>scope_value) THEN
   RETURN jsonb_build_object('status','conflict');
  ELSIF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value) THEN
   IF (SELECT count(*) FROM scc."SavedProduct" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   INSERT INTO scc."SavedProduct"(id,"userId","originalUrl",scope,"updatedAt") VALUES(rid,u,url_value,scope_value,now_at);
  END IF;
 ELSIF act IN ('edit','remove','click','confirmPurchase') THEN
  IF jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=target AND "userId"=u;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act IN ('edit','remove') THEN
   IF jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   expected:=(p_payload->>'expectedRevision')::int;
   IF act='edit' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','expectedRevision','title','category','scope'))
     OR jsonb_typeof(p_payload->'title') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string'
     OR jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    title_value:=nullif(btrim(p_payload->>'title'),'');category_value:=nullif(btrim(p_payload->>'category'),'');scope_value:=p_payload->>'scope';
    IF length(title_value)>160 OR length(category_value)>60 OR scope_value NOT IN ('VEHICLE','PERSONAL') THEN RETURN jsonb_build_object('status','invalid');END IF;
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
    OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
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
REVOKE ALL ON FUNCTION scc.personal_saved_products(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON scc."SavedProduct",scc."SavedProductEvent" FROM %I',r);
 EXECUTE format('REVOKE ALL ON FUNCTION scc.personal_saved_products(uuid,uuid,jsonb) FROM %I',r);
 END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.personal_saved_products(uuid,uuid,jsonb) TO scc_app_login;

-- A10 owner-only seller/offer review; no delegation inheritance from A09.
-- Shopee canonical direct listing is the first reviewed provider contract. Saved links are separate.
CREATE FUNCTION scc.a10_offer_digest(p_product uuid,p_revision int,p_seller uuid,p_item text,p_variant text,p_url text,p_observed timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $fn$
 SELECT encode(sha256(convert_to(jsonb_build_array(p_product,p_revision,p_seller,p_item,p_variant,p_url,extract(epoch FROM p_observed))::text,'UTF8')),'hex')
$fn$;
REVOKE ALL ON FUNCTION scc.a10_offer_digest(uuid,int,uuid,text,text,text,timestamptz) FROM PUBLIC;

CREATE FUNCTION scc.a10_catalog_offers(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; act text; pid uuid; rid uuid; oid uuid; sid uuid; mid uuid; es uuid; eo uuid; prior scc."AuditEvent"%ROWTYPE;
 pr scc."Product"%ROWTYPE; offer_row scc."Offer"%ROWTYPE; ids text[]; seller_name text; seller_ref text; offer_ref text; reason_value text; variant_key text;
 digest text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp()); items jsonb; match_data jsonb; released boolean; more boolean;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act='pull' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','vehicleId','category'))
   OR jsonb_typeof(p_payload->'vehicleId') IS DISTINCT FROM 'string' OR (p_payload->>'vehicleId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
  match_data:=scc.personal_product_matches(p_subject,p_session,(p_payload->>'vehicleId')::uuid,jsonb_build_object('category',p_payload->>'category'));
  IF match_data->>'status'<>'ready' THEN RETURN match_data;END IF;
  -- No release is seeded. Owner-authorized real fitment qualification is required before activation.
  SELECT coalesce((SELECT state='ACTIVE' AND "rolloutPercent"=100 AND ("startsAt" IS NULL OR "startsAt"<=now_at) AND ("endsAt" IS NULL OR "endsAt">now_at)
   FROM scc."FeatureRelease" WHERE "featureKey"='A10_CURATED_FITMENT' AND environment='DEV' ORDER BY version DESC LIMIT 1),false) INTO released;
  IF NOT released THEN RETURN jsonb_build_object('status','ready','items','[]'::jsonb,'releaseReady',false,'variantKnown',match_data->'variantKnown');END IF;
  SELECT coalesce(jsonb_agg(x.item ORDER BY x.id),'[]'::jsonb) INTO items FROM (
   SELECT o.id,jsonb_build_object('id',o.id,'title',p.title,'seller',s."displayName",'variant',p."curationListingVariant",'url',o.url,'observedAt',o."observedAt") item
   FROM jsonb_array_elements(match_data->'matches') m
   JOIN scc."Product" p ON p.id=(m->>'productId')::uuid AND p.status='ACTIVE'
   JOIN scc."Offer" o ON o."productId"=p.id AND o.availability='AVAILABLE' AND o.url=p."curationListingUrl"
   JOIN scc."Seller" s ON s.id=o."sellerId" AND s.status='ACTIVE' AND s."marketplaceId"=o."marketplaceId"
   JOIN scc."Marketplace" mp ON mp.id=o."marketplaceId" AND mp.code='SHOPEE_TH' AND mp.status='ACTIVE'
   WHERE o."observedAt" BETWEEN now_at-interval '7 days' AND now_at
   AND o.url=('https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId")
   AND EXISTS(SELECT 1 FROM scc."CatalogReview" r JOIN scc."EvidenceSource" e ON e.id=r."evidenceId"
     WHERE r."offerId"=o.id AND r.state='APPROVED' AND e."reviewStatus"='VERIFIED' AND e."observedAt" BETWEEN now_at-interval '7 days' AND now_at
       AND r."targetDigest"=scc.a10_offer_digest(p.id,p."curationRevision",s.id,o."externalItemId",o."externalVariantKey",o.url,o."observedAt"))
   AND EXISTS(SELECT 1 FROM scc."SellerEvidence" se JOIN scc."EvidenceSource" e ON e.id=se."evidenceId"
      JOIN scc."CatalogReview" r ON r."sellerId"=s.id AND r."evidenceId"=e.id
      WHERE se."sellerId"=s.id AND se.status='VERIFIED' AND e."reviewStatus"='VERIFIED' AND r.state='APPROVED'
        AND e."observedAt" BETWEEN now_at-interval '7 days' AND now_at)
   ORDER BY o.id LIMIT 100
  ) x;
  RETURN jsonb_build_object('status','ready','items',items,'releaseReady',true,'variantKnown',match_data->'variantKnown');
 END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE'
 AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF act IN ('review','withdrawOffer','withdrawSeller') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;digest:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'A10_'||act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM digest THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='review' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','productId','expectedRevision','sellerName','sellerReference','offerReference','variantKey','reason','confirmed'))
     OR jsonb_typeof(p_payload->'productId') IS DISTINCT FROM 'string' OR (p_payload->>'productId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$'
     OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
     OR EXISTS(SELECT 1 FROM unnest(ARRAY['sellerName','sellerReference','offerReference','variantKey','reason']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
    pid:=(p_payload->>'productId')::uuid;
    SELECT * INTO pr FROM scc."Product" WHERE id=pid AND status IN ('DRAFT','ACTIVE') FOR UPDATE;
    IF NOT FOUND OR pr."curationRevision"<>(p_payload->>'expectedRevision')::int THEN RETURN jsonb_build_object('status','conflict');END IF;
    ids:=regexp_match(pr."curationListingUrl",'^https://shopee\.co\.th/product/([0-9]{1,30})/([0-9]{1,30})$');
    seller_name:=btrim(p_payload->>'sellerName');seller_ref:=btrim(p_payload->>'sellerReference');offer_ref:=btrim(p_payload->>'offerReference');variant_key:=btrim(p_payload->>'variantKey');reason_value:=btrim(p_payload->>'reason');
    IF ids IS NULL OR nullif(btrim(pr."curationListingVariant"),'') IS NULL OR length(seller_name) NOT BETWEEN 1 AND 160 OR length(variant_key) NOT BETWEEN 1 AND 160 OR length(reason_value) NOT BETWEEN 10 AND 1000
     OR length(seller_ref) NOT BETWEEN 12 AND 2000 OR length(offer_ref) NOT BETWEEN 12 AND 2000
     OR seller_ref !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th)/[^[:space:][:cntrl:]]+$'
     OR offer_ref IS DISTINCT FROM pr."curationListingUrl"
     OR position(chr(92) in seller_ref)>0 THEN RETURN jsonb_build_object('status','invalid');END IF;
    -- Same listing/variant cannot be repointed to a different curated product.
    SELECT id INTO mid FROM scc."Marketplace" WHERE code='SHOPEE_TH' FOR UPDATE;
    IF NOT FOUND THEN
     INSERT INTO scc."Marketplace"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),'SHOPEE_TH','Shopee Thailand','ACTIVE',now_at) RETURNING id INTO mid;
    ELSIF NOT EXISTS(SELECT 1 FROM scc."Marketplace" WHERE id=mid AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
    SELECT id INTO sid FROM scc."Seller" WHERE "marketplaceId"=mid AND "externalSellerId"=ids[1] FOR UPDATE;
    IF sid IS NULL THEN
     INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),mid,ids[1],seller_name,'ACTIVE',now_at) RETURNING id INTO sid;
    END IF;
    SELECT * INTO offer_row FROM scc."Offer" WHERE "marketplaceId"=mid AND "sellerId"=sid AND "externalItemId"=ids[2] AND "externalVariantKey"=variant_key FOR UPDATE;
    IF FOUND AND offer_row."productId"<>pid THEN
     -- Raise a caught exception to roll back any prior work in this invocation.
     RAISE EXCEPTION 'offer identity conflict' USING ERRCODE='23505';
    END IF;
    UPDATE scc."Seller" SET "displayName"=seller_name,status='ACTIVE',"updatedAt"=now_at WHERE id=sid;
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt") VALUES(gen_random_uuid(),'A10 owner-reviewed seller','Shopee Thailand',seller_ref,now_at,'Reference only; owner observation, no authenticity guarantee','VERIFIED',now_at) RETURNING id INTO es;
    UPDATE scc."CatalogReview" SET state='WITHDRAWN',"updatedAt"=now_at WHERE "sellerId"=sid AND state='APPROVED';
    INSERT INTO scc."SellerEvidence"(id,"sellerId","evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),sid,es,'VERIFIED',now_at);
    INSERT INTO scc."CatalogReview"(id,"sellerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt") VALUES(gen_random_uuid(),sid,es,op,'APPROVED',digest,reason_value,now_at,now_at);
    IF offer_row.id IS NULL THEN
     INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
      VALUES(gen_random_uuid(),mid,sid,pid,ids[2],variant_key,'THB',pr."curationListingUrl",'AVAILABLE',now_at,now_at) RETURNING id INTO oid;
    ELSE
     oid:=offer_row.id;UPDATE scc."Offer" SET url=pr."curationListingUrl",availability='AVAILABLE',"observedAt"=now_at,"updatedAt"=now_at WHERE id=oid;
    END IF;
    -- A curated product represents one concrete selected listing/variant, not interchangeable offers.
    UPDATE scc."Offer" SET availability='UNAVAILABLE',"updatedAt"=now_at WHERE "productId"=pid AND id<>oid AND availability='AVAILABLE';
    UPDATE scc."CatalogReview" SET state='WITHDRAWN',"updatedAt"=now_at WHERE "offerId" IN (SELECT id FROM scc."Offer" WHERE "productId"=pid) AND state='APPROVED';
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt") VALUES(gen_random_uuid(),'A10 owner-reviewed listing/variant','Shopee Thailand',offer_ref,now_at,'Reference only; selected variant and availability observed','VERIFIED',now_at) RETURNING id INTO eo;
    INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
     VALUES(gen_random_uuid(),oid,eo,op,'APPROVED',scc.a10_offer_digest(pid,pr."curationRevision",sid,ids[2],variant_key,pr."curationListingUrl",now_at),reason_value,now_at,now_at);
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','offerId','expectedObservedAt'))
      OR jsonb_typeof(p_payload->'offerId') IS DISTINCT FROM 'string' OR (p_payload->>'offerId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      OR jsonb_typeof(p_payload->'expectedObservedAt') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    oid:=(p_payload->>'offerId')::uuid;SELECT * INTO offer_row FROM scc."Offer" WHERE id=oid FOR UPDATE;
    IF NOT FOUND OR to_char(offer_row."observedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') IS DISTINCT FROM p_payload->>'expectedObservedAt' THEN RETURN jsonb_build_object('status','conflict');END IF;
    sid:=offer_row."sellerId";
    IF act='withdrawSeller' THEN
     UPDATE scc."Seller" SET status='RETIRED',"updatedAt"=now_at WHERE id=sid;
     UPDATE scc."CatalogReview" SET state='WITHDRAWN',"updatedAt"=now_at WHERE "sellerId"=sid AND state='APPROVED';
     UPDATE scc."SellerEvidence" SET status='REJECTED',"updatedAt"=now_at WHERE "sellerId"=sid AND status='VERIFIED';
     UPDATE scc."Offer" SET availability='UNAVAILABLE',"updatedAt"=now_at WHERE "sellerId"=sid;
     UPDATE scc."CatalogReview" SET state='WITHDRAWN',"updatedAt"=now_at WHERE "offerId" IN (SELECT id FROM scc."Offer" WHERE "sellerId"=sid) AND state='APPROVED';
    ELSE
     UPDATE scc."Offer" SET availability='UNAVAILABLE',"updatedAt"=now_at WHERE id=oid;
     UPDATE scc."CatalogReview" SET state='WITHDRAWN',"updatedAt"=now_at WHERE "offerId"=oid AND state='APPROVED';
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
    VALUES(rid,u,op,'A10_'||act,'Offer',oid::text,now_at,rid::text,jsonb_build_object('digest',digest),now_at);
  END IF;
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 SELECT coalesce(jsonb_agg(x.item ORDER BY x.updated DESC,x.id),'[]'::jsonb),count(*)>100 INTO items,more FROM (
  SELECT p.id,p."updatedAt" updated,jsonb_build_object('id',p.id,'title',p.title,'status',p.status,'revision',p."curationRevision",'url',p."curationListingUrl",'variant',p."curationListingVariant",
    'offers',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'seller',s."displayName",'sellerStatus',s.status,'variantKey',o."externalVariantKey",'availability',o.availability,'observedAt',to_char(o."observedAt" AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) ORDER BY o."observedAt" DESC),'[]'::jsonb)
       FROM scc."Offer" o JOIN scc."Seller" s ON s.id=o."sellerId" WHERE o."productId"=p.id)) item
  FROM scc."Product" p WHERE p."curationRevision">0 AND p."curationListingUrl" ~ '^https://shopee\.co\.th/product/[0-9]{1,30}/[0-9]{1,30}$' ORDER BY p."updatedAt" DESC,p.id LIMIT 101
 ) x;
 RETURN jsonb_build_object('status','ready','items',items,'truncated',more);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $fn$;
REVOKE ALL ON FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN
 EXECUTE format('REVOKE ALL ON FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb),scc.a10_offer_digest(uuid,int,uuid,text,text,text,timestamptz) FROM %I',r);
 END IF;END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
