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
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload?'scope' AND jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;url_value:=btrim(p_payload->>'url');scope_value:=coalesce(p_payload->>'scope','VEHICLE');
  IF scope_value NOT IN ('VEHICLE','PERSONAL','UNCLASSIFIED') OR length(url_value) NOT BETWEEN 12 AND 2000
   OR url_value !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+$'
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
ALTER TABLE scc."SavedProduct" ADD COLUMN "vehiclePeriodId" uuid REFERENCES scc."VehicleOwnershipPeriod"(id) ON DELETE SET NULL ON UPDATE CASCADE,
 ADD COLUMN "categoryId" uuid,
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

-- Reviewed central comparable groups; never derive equivalence from member labels or titles.
CREATE TABLE scc."CommerceComparisonGroup" (
 id uuid PRIMARY KEY, name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 "comparisonBasis" text NOT NULL CHECK(length(btrim("comparisonBasis")) BETWEEN 1 AND 500),
 "vehicleVariantId" uuid REFERENCES scc."VehicleVariant"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 active boolean NOT NULL DEFAULT false,
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL
);
CREATE TABLE scc."CommerceComparableOffer" (
 id uuid PRIMARY KEY, "groupId" uuid NOT NULL REFERENCES scc."CommerceComparisonGroup"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "offerId" uuid NOT NULL UNIQUE REFERENCES scc."Offer"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "evidenceId" uuid NOT NULL REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "reviewerId" uuid NOT NULL REFERENCES scc."PlatformOperator"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 brand text NOT NULL CHECK(length(btrim(brand)) BETWEEN 1 AND 120),
 specification text NOT NULL CHECK(length(btrim(specification)) BETWEEN 1 AND 500),
 "targetDigest" text NOT NULL CHECK("targetDigest"~'^[0-9a-f]{64}$'),
 "reviewedAt" timestamptz(3) NOT NULL, "expiresAt" timestamptz(3) NOT NULL CHECK("expiresAt">"reviewedAt"),
 active boolean NOT NULL DEFAULT false,
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL
);
CREATE INDEX "CommerceComparableOffer_groupId_active_idx" ON scc."CommerceComparableOffer"("groupId",active);
ALTER TABLE scc."CommerceComparisonGroup" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."CommerceComparableOffer" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."CommerceComparisonGroup",scc."CommerceComparableOffer" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Bind a reviewed membership to exact group criteria, variant, offer identity, specification and evidence.
CREATE FUNCTION scc.commerce_offer_evidence(p_offer uuid,p_evidence uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId"
 JOIN scc."Offer" o ON o.id=c."offerId" JOIN scc."Product" p ON p.id=o."productId"
 WHERE o.id=p_offer AND e.id=p_evidence AND c.state='APPROVED' AND e."reviewStatus"='VERIFIED'
 AND e."observedAt" BETWEEN statement_timestamp()-interval '7 days' AND statement_timestamp()
 AND c."targetDigest"=scc.a10_offer_digest(p.id,p."curationRevision",o."sellerId",o."externalItemId",o."externalVariantKey",o.url,o."observedAt")
 AND scc.a11_offer_reviewed(o.id))
$$;
REVOKE ALL ON FUNCTION scc.commerce_offer_evidence(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.commerce_comparison_digest(p_member uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT encode(sha256(convert_to(jsonb_build_array(g.id,g.name,g."comparisonBasis",g."vehicleVariantId",m.brand,m.specification,
  m."evidenceId",e.reference,e."observedAt",m."reviewerId",m."reviewedAt",m."expiresAt",
  o.id,o."productId",o."marketplaceId",o."sellerId",o."externalItemId",o."externalVariantKey",o.url,p.title,p."curationRevision",p."partId",p."partEvidenceId",p."partVerificationStatus")::text,'UTF8')),'hex')
 FROM scc."CommerceComparableOffer" m JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN scc."Offer" o ON o.id=m."offerId" JOIN scc."Product" p ON p.id=o."productId"
 JOIN scc."EvidenceSource" e ON e.id=m."evidenceId" WHERE m.id=p_member
$$;
CREATE FUNCTION scc.commerce_comparison_members(p_group uuid,p_variant uuid)
RETURNS TABLE(member_id uuid,offer_id uuid,product_id uuid,brand text,specification text,title text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT m.id,o.id,p.id,m.brand,m.specification,p.title
 FROM scc."CommerceComparableOffer" m JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN scc."Offer" o ON o.id=m."offerId" JOIN scc."Product" p ON p.id=o."productId"
 JOIN scc."EvidenceSource" e ON e.id=m."evidenceId"
 JOIN scc."PlatformOperator" reviewer ON reviewer.id=m."reviewerId" AND reviewer."authorityKind"='OWNER' AND reviewer.status='ACTIVE' AND reviewer."revokedAt" IS NULL
 WHERE g.id=p_group AND g.active AND m.active AND m."reviewedAt"<=statement_timestamp() AND m."expiresAt">statement_timestamp()
 AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=m."reviewedAt" AND length(btrim(e.reference))>0
 AND m."targetDigest"=scc.commerce_comparison_digest(m.id) AND scc.commerce_offer_evidence(o.id,m."evidenceId")
 AND ((g."vehicleVariantId" IS NULL AND p."partId" IS NULL AND p."curationCategoryCode" IS NULL)
 OR (g."vehicleVariantId"=p_variant AND p."partId" IS NOT NULL AND p."partVerificationStatus"='VERIFIED'
 AND EXISTS(SELECT 1 FROM scc."PartCompatibility" pc JOIN scc."EvidenceSource" pe ON pe.id=pc."evidenceId"
 WHERE pc."partId"=p."partId" AND pc."variantId"=p_variant AND pc."verificationStatus"='VERIFIED'
 AND pe."reviewStatus"='VERIFIED' AND pe."observedAt"<=statement_timestamp() AND coalesce(btrim(pc.conditions),'')=''
 AND (pc."validFrom" IS NULL OR pc."validFrom"<=CURRENT_DATE) AND (pc."validTo" IS NULL OR pc."validTo">=CURRENT_DATE))))
$$;

CREATE FUNCTION scc.commerce_compare_options(p_saved uuid,p_user uuid,p_subject uuid,p_session uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path=pg_catalog AS $$
 WITH source AS (
 SELECT p.id, o.id offer_id, m."groupId" group_id, v."variantId" variant_id,v.id vehicle_id,cat.code category_code
 FROM scc."SavedProduct" p JOIN scc.a11_policy_account() a ON p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion"
 JOIN scc."Seller" s ON s."marketplaceId"=a."marketplaceId" AND s."externalSellerId"=p."matchSellerId"
 JOIN scc."Offer" o ON o."marketplaceId"=a."marketplaceId" AND o."sellerId"=s.id AND o."externalItemId"=p."matchItemId" AND o."externalVariantKey"=p."matchVariantId"
 JOIN scc."CommerceComparableOffer" m ON m."offerId"=o.id
 JOIN scc."Product" pr ON pr.id=o."productId"
 LEFT JOIN scc."Part" part ON part.id=pr."partId"
 LEFT JOIN scc."PartCategory" cat ON cat.id=part."categoryId"
 LEFT JOIN scc."VehicleOwnershipPeriod" op ON op.id=p."vehiclePeriodId" AND op."endedAt" IS NULL
 LEFT JOIN scc."Garage" ga ON ga.id=op."garageId" AND ga.kind='PERSONAL' AND ga."createdById"=p_user
 LEFT JOIN scc."GarageMembership" gm ON gm."garageId"=ga.id AND gm."userId"=p_user AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
 LEFT JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=ga.id AND v.status='ACTIVE' AND gm.id IS NOT NULL
 WHERE p.id=p_saved AND p."userId"=p_user AND p."matchExpiresAt">statement_timestamp()
 ), reviewed_source AS MATERIALIZED (
 SELECT s.*,src.brand,src.specification,src.title,src.product_id,g.name,g."comparisonBasis",
 g."vehicleVariantId" IS NOT NULL AS automotive,
 CASE WHEN g."vehicleVariantId" IS NOT NULL AND s.vehicle_id IS NOT NULL AND s.category_code IS NOT NULL
 THEN scc.personal_product_matches(p_subject,p_session,s.vehicle_id,jsonb_build_object('category',s.category_code))
 ELSE NULL END AS fitment
 FROM source s JOIN scc."CommerceComparisonGroup" g ON g.id=s.group_id
 JOIN LATERAL scc.commerce_comparison_members(s.group_id,s.variant_id) src ON src.offer_id=s.offer_id
 ), original AS (
 SELECT * FROM reviewed_source r WHERE NOT r.automotive OR
 (r.fitment->>'variantKnown'='true' AND EXISTS(SELECT 1 FROM jsonb_array_elements(r.fitment->'matches') a WHERE a->>'productId'=r.product_id::text))
 ), alternatives AS (
 SELECT x.offer_id,x.brand,x.specification,x.title
 FROM original o JOIN LATERAL scc.commerce_comparison_members(o.group_id,o.variant_id) x ON x.offer_id<>o.offer_id AND x.product_id<>o.product_id
 WHERE lower(btrim(x.brand))<>lower(btrim(o.brand))
 AND (NOT o.automotive OR EXISTS(SELECT 1 FROM jsonb_array_elements(o.fitment->'matches') a WHERE a->>'productId'=x.product_id::text))
 AND (SELECT count(*) FROM scc.a11_eligible_links() l WHERE l.offer_id=x.offer_id)=1
 ORDER BY x.brand,x.title,x.offer_id LIMIT 20
 )
 SELECT CASE WHEN (SELECT count(*) FROM original)=1 AND EXISTS(SELECT 1 FROM alternatives) THEN
 jsonb_build_object('group',(SELECT name FROM original),'basis',(SELECT "comparisonBasis" FROM original),
 'original',(SELECT jsonb_build_object('title',title,'brand',brand,'specification',specification) FROM original),
 'alternatives',(SELECT jsonb_agg(jsonb_build_object('offerId',offer_id,'title',title,'brand',brand,'specification',specification) ORDER BY brand,title,offer_id) FROM alternatives))
 ELSE NULL END
$$;
REVOKE ALL ON FUNCTION scc.commerce_comparison_digest(uuid),scc.commerce_comparison_members(uuid,uuid),scc.commerce_compare_options(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb; vehicles jsonb; chosen_period uuid; bookmark scc."SavedProduct"%ROWTYPE; comparison jsonb; selected_offer uuid; destination text;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('compare','compareOpen') THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','offerId'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;
  IF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE id=target AND "userId"=u) THEN RETURN jsonb_build_object('status','denied');END IF;
  comparison:=scc.commerce_compare_options(target,u,p_subject,p_session);
  IF act='compareOpen' THEN
   IF jsonb_typeof(p_payload->'offerId') IS DISTINCT FROM 'string' OR (p_payload->>'offerId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   selected_offer:=(p_payload->>'offerId')::uuid;
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(comparison->'alternatives') x WHERE x->>'offerId'=selected_offer::text) THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT CASE WHEN count(*)=1 THEN min(link_url) END INTO destination FROM scc.a11_eligible_links() WHERE offer_id=selected_offer;
   IF destination IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
   comparison:=jsonb_build_object('destination',destination,'disclosure','แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์นี้');
  ELSIF p_payload?'offerId' THEN RETURN jsonb_build_object('status','invalid');END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='vehicleAssociation' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','periodId'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$'
   OR NOT (p_payload?'periodId') THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF p_payload->'periodId'<>'null'::jsonb THEN
   IF jsonb_typeof(p_payload->'periodId') IS DISTINCT FROM 'string' OR (p_payload->>'periodId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   chosen_period:=(p_payload->>'periodId')::uuid;
  END IF;
  target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
  SELECT * INTO bookmark FROM scc."SavedProduct" WHERE id=target AND "userId"=u FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  IF chosen_period IS NOT NULL THEN
   PERFORM 1 FROM scc."VehicleOwnershipPeriod" op JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
   JOIN scc."Garage" g ON g.id=op."garageId" AND g.kind='PERSONAL' AND g."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   WHERE op.id=chosen_period AND op."endedAt" IS NULL FOR SHARE OF op,v,g,gm;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF bookmark.revision=expected THEN
   UPDATE scc."SavedProduct" SET "vehiclePeriodId"=chosen_period,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
  ELSIF NOT (bookmark.revision=expected+1 AND bookmark."vehiclePeriodId" IS NOT DISTINCT FROM chosen_period) THEN RETURN jsonb_build_object('status','conflict');END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('periodId',op.id,'title',coalesce(nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),nullif(btrim(v.nickname),''),'รถของฉัน')) ORDER BY v."createdAt",v.id),'[]'::jsonb) INTO vehicles
 FROM scc."VehicleOwnershipPeriod" op JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=op."garageId" AND g.kind='PERSONAL' AND g."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE op."endedAt" IS NULL;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId",'compareAvailable',CASE WHEN act='export' THEN false ELSE scc.commerce_compare_options(p.id,u,p_subject,p_session) IS NOT NULL END,'vehiclePeriodId',CASE WHEN act='export' OR EXISTS(SELECT 1 FROM jsonb_array_elements(vehicles) a WHERE a->>'periodId'=p."vehiclePeriodId"::text) THEN p."vehiclePeriodId" ELSE NULL END) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories,'ownedVehicles',vehicles)||CASE WHEN act IN ('compare','compareOpen') THEN jsonb_build_object('comparison',comparison) ELSE '{}'::jsonb END;
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) TO scc_app_login;

-- Exact approved offer evidence, not just any historical approved review.
-- Owner workbench: central catalog reviews and privacy-safe demand, not financial reporting.
ALTER FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) RENAME TO commerce_central_admin_m18;
REVOKE ALL ON FUNCTION scc.commerce_central_admin_m18(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act IN ('comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='comparisonGroupCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','name','basis','variantId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'basis') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    label:=btrim(p_payload->>'name');basis:=btrim(p_payload->>'basis');
    IF length(label) NOT BETWEEN 1 AND 120 OR length(basis) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->>'variantId' IS NOT NULL THEN
     IF (p_payload->>'variantId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     chosen_variant:=(p_payload->>'variantId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" WHERE id=chosen_variant AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    gid:=rid;
    INSERT INTO scc."CommerceComparisonGroup"(id,name,"comparisonBasis","vehicleVariantId",active,"updatedAt") VALUES(gid,label,basis,chosen_variant,true,now_at);
   ELSIF act IN ('comparisonMemberDraft','comparisonMemberEdit') THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId','offerId','evidenceId','brand','specification','memberId','expectedDigest')) OR EXISTS(SELECT 1 FROM unnest(ARRAY['groupId','offerId','evidenceId']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR (p_payload->>k) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') OR jsonb_typeof(p_payload->'brand') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'specification') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;oid:=(p_payload->>'offerId')::uuid;evidence:=(p_payload->>'evidenceId')::uuid;
    brand_value:=btrim(p_payload->>'brand');spec:=btrim(p_payload->>'specification');
    IF length(brand_value) NOT BETWEEN 1 AND 120 OR length(spec) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF NOT EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" WHERE id=gid AND active) OR NOT scc.a11_offer_reviewed(oid)
      OR NOT scc.commerce_offer_evidence(oid,evidence) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF act='comparisonMemberEdit' THEN
     IF coalesce(p_payload->>'memberId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p_payload->>'expectedDigest','') !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=(p_payload->>'memberId')::uuid;
     UPDATE scc."CommerceComparableOffer" SET "groupId"=gid,"evidenceId"=evidence,"reviewerId"=op,brand=brand_value,specification=spec,active=false,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE id=mid AND "offerId"=oid AND "targetDigest"=p_payload->>'expectedDigest';
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload?'memberId' OR p_payload?'expectedDigest' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=rid;
     INSERT INTO scc."CommerceComparableOffer"(id,"groupId","offerId","evidenceId","reviewerId",brand,specification,"targetDigest","reviewedAt","expiresAt",active,"updatedAt")
    VALUES(mid,gid,oid,evidence,op,brand_value,spec,repeat('0',64),now_at,now_at+interval '7 days',false,now_at);
    END IF;
    UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
   ELSIF act='comparisonGroupDisable' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId')) OR (p_payload->>'groupId') IS NULL OR (p_payload->>'groupId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;
    UPDATE scc."CommerceComparisonGroup" SET active=false,"updatedAt"=now_at WHERE id=gid AND active;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','memberId','expectedDigest','confirmed')) OR (p_payload->>'memberId') IS NULL OR (p_payload->>'memberId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    mid:=(p_payload->>'memberId')::uuid;
    IF act='comparisonMemberDisable' THEN
     UPDATE scc."CommerceComparableOffer" SET active=false,"updatedAt"=now_at WHERE id=mid AND active;
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR coalesce(p_payload->>'expectedDigest','') !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     UPDATE scc."CommerceComparableOffer" m SET active=true,"reviewerId"=op,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE m.id=mid AND (NOT m.active OR m."expiresAt"<=now_at) AND m."targetDigest"=p_payload->>'expectedDigest' AND m."targetDigest"=scc.commerce_comparison_digest(mid)
     AND scc.commerce_offer_evidence(m."offerId",m."evidenceId")
     AND EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" g WHERE g.id=m."groupId" AND g.active);
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
     UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceComparison',coalesce(mid,gid)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  r:=scc.commerce_central_admin_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active) ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'groupId',m."groupId",'offerId',m."offerId",'evidenceId',m."evidenceId",'brand',m.brand,'specification',m.specification,'active',m.active,'digest',m."targetDigest",'expiresAt',m."expiresAt") ORDER BY m.id),'[]'::jsonb) INTO members FROM (SELECT * FROM scc."CommerceComparableOffer" ORDER BY id LIMIT 400) m;
 -- Only verified, currently authorized exact identities; fixed threshold, no member filters.
 WITH cohort AS (
 SELECT p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant,
 count(DISTINCT p."userId") savers,
 count(DISTINCT p."userId") FILTER(WHERE EXISTS(SELECT 1 FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id AND e.kind='REORDER_CLICK')) reorderers
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">now_at
 JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
 GROUP BY 1,2,3 HAVING count(DISTINCT p."userId")>=5
 ), ranked AS (
 SELECT c.*,t.task_key,t.task_status,
 CASE WHEN EXISTS(
 SELECT 1 FROM scc.a11_policy_account() a JOIN scc."Seller" seller_row ON seller_row."marketplaceId"=a."marketplaceId" AND seller_row."externalSellerId"=c.seller
 JOIN scc."Offer" o ON o."marketplaceId"=a."marketplaceId" AND o."sellerId"=seller_row.id AND o."externalItemId"=c.item AND o."externalVariantKey"=c.variant
 JOIN scc."CommerceComparableOffer" m ON m."offerId"=o.id JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") original ON original.offer_id=o.id
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") alt ON alt.product_id<>original.product_id AND lower(btrim(alt.brand))<>lower(btrim(original.brand))
 WHERE (SELECT count(*) FROM scc.a11_eligible_links() l WHERE l.offer_id=alt.offer_id)=1
 ) THEN 'CENTRAL_AVAILABLE' ELSE 'MISSING' END comparison_status,
 CASE WHEN c.savers>=50 THEN 4 WHEN c.savers>=20 THEN 3 WHEN c.savers>=10 THEN 2 ELSE 1 END band_rank
 FROM cohort c JOIN scc.a11_tasks() t ON (t.seller,t.item,t.variant)=(c.seller,c.item,c.variant)
 ORDER BY band_rank DESC,c.seller,c.item,c.variant LIMIT 200
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('taskKey',task_key,'sellerId',seller,'itemId',item,'variantId',variant,'savedBand',CASE WHEN savers>=50 THEN '50+' WHEN savers>=20 THEN '20–49' WHEN savers>=10 THEN '10–19' ELSE '5–9' END,'reorderBand',CASE WHEN reorderers>=50 AND savers-reorderers>=5 THEN '50+' WHEN reorderers>=20 AND savers-reorderers>=5 THEN '20–49' WHEN reorderers>=10 AND savers-reorderers>=5 THEN '10–19' WHEN reorderers>=5 AND savers-reorderers>=5 THEN '5–9' ELSE NULL END,'linkStatus',task_status,'comparisonStatus',comparison_status) ORDER BY band_rank DESC,seller,item,variant),'[]'::jsonb) INTO demand FROM ranked;
 RETURN r||jsonb_build_object('comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
REVOKE ALL ON FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
