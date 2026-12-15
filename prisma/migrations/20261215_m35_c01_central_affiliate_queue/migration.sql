BEGIN;

-- Keep trusted variant matching and all existing eligibility and release checks.
-- For a plain public product URL only, reuse an independently reviewed single-variant mapping.
CREATE OR REPLACE FUNCTION scc.a11_effective_saved(p_id uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN count(*)=1 THEN min(l.link_url) END
 FROM scc.a11_policy_account() a
 JOIN scc."SavedProduct" p ON p.id=p_id
 LEFT JOIN LATERAL regexp_match(p."originalUrl",
   '^https://(?:www\.)?shopee\.co\.th/product/([1-9][0-9]{0,29})/([1-9][0-9]{0,29})/?$') AS m(parts) ON true
 JOIN scc.a11_eligible_links() l ON (
   (p."matchMarketplace"='SHOPEE_TH'
     AND p."matchPolicyVersion"=a."authorizationPolicyVersion"
     AND p."matchExpiresAt">statement_timestamp()
     AND (l.seller,l.item,l.variant)=(p."matchSellerId",p."matchItemId",p."matchVariantId"))
   OR
   (p."matchMarketplace" IS NULL
     AND (l.seller,l.item,l.variant)=(m.parts[1],m.parts[2],'SINGLE_VERIFIED')
     AND NOT EXISTS (
       SELECT 1 FROM scc."Offer" other_offer
       JOIN scc."Offer" matched_offer ON matched_offer.id=l.offer_id
       WHERE other_offer."marketplaceId"=matched_offer."marketplaceId"
         AND other_offer."sellerId"=matched_offer."sellerId"
         AND other_offer."externalItemId"=matched_offer."externalItemId"
         AND other_offer."externalVariantKey"<>'SINGLE_VERIFIED'
     ))
 )
$$;

CREATE OR REPLACE FUNCTION scc.a11_report_saved_link(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $
DECLARE u uuid; pid uuid; rid uuid; saved scc."SavedProduct"%ROWTYPE; prior scc."AuditEvent"%ROWTYPE;
 effective_url text; link_count bigint; lid uuid; latest_action text; dig text; already_open boolean:=false;
 r jsonb; enriched jsonb; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object'
 OR p_payload->>'action' IS DISTINCT FROM 'reportLink'
 OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','requestId','consent'))
 OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
 OR p_payload->'consent' IS DISTINCT FROM 'true'::jsonb
 OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/Owner checks, audited writes, and report stewardship.
CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 category_id uuid; parent_id uuid; category_name text;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; public_tasks jsonb; public_missing bigint; submitted_tasks jsonb; submitted_missing bigint;
 aid uuid; market_id uuid; seller_id uuid; product_id uuid; offer_id uuid; se_id uuid; oe_id uuid; link_id uuid;
 seller_key text; item_key text; variant_key text; public_title text; seller_name text; listing_url text; short_url text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
 report_target uuid;
 report_decision text;
 expected_reported_at timestamptz;
 latest_reported_at timestamptz;
 latest_action text;
 review_at timestamptz;
 link_status text;
 link_reports jsonb;
BEGIN
 -- Route the owner device operations before acquiring the legacy shared account lock.
 IF p_payload->>'action' IN ('pushStatus','pushRegister','pushRevoke','pushRetry','pushOwnerFinish') THEN
  r:=scc.a11_pa02_owner_push(p_subject,p_session,p_payload);
  RETURN r||jsonb_build_object('accounts','[]'::jsonb,'offers','[]'::jsonb,'links','[]'::jsonb,'observations','[]'::jsonb,'activationEnabled',false,'payoutEnabled',false);
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='retireLink' AND p_payload?'expectedReportedAt' THEN
  -- Owner-only, audited disposition. A report is a signal, not proof of link health.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId','expectedReportedAt','decision','confirmed'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string'
   OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedReportedAt') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_payload->'decision') IS DISTINCT FROM 'string'
   OR p_payload->>'decision' NOT IN ('ACKNOWLEDGE','RETIRE')
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  report_target:=(p_payload->>'linkId')::uuid;
  report_decision:=p_payload->>'decision';
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  BEGIN
   expected_reported_at:=(p_payload->>'expectedReportedAt')::timestamptz;
  EXCEPTION WHEN OTHERS THEN
   RETURN jsonb_build_object('status','invalid');
  END;
  PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-review-request:'||rid::text,0));
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u
    OR prior."platformOperatorId" IS DISTINCT FROM op
    OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT_REVIEWED'
    OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
    OR prior."entityRef" IS DISTINCT FROM report_target::text
    OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
    OR prior."safeMetadata"->>'decision' IS DISTINCT FROM report_decision
   THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||report_target::text,0));
   SELECT e.action,e."occurredAt" INTO latest_action,latest_reported_at
   FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
   ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1;
   IF latest_action IS DISTINCT FROM 'A11_LINK_REPORT'
    OR latest_reported_at IS DISTINCT FROM expected_reported_at
   THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT l.status INTO link_status FROM scc."AffiliateLink" l WHERE l.id=report_target FOR UPDATE;
   IF link_status IS DISTINCT FROM 'ACTIVE' THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF report_decision='RETIRE' THEN
    UPDATE scc."AffiliateLink" SET status='RETIRED',"updatedAt"=now_at WHERE id=report_target AND status='ACTIVE';
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
    INTO review_at FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_LINK_REPORT_REVIEWED','AffiliateLink',report_target::text,review_at,rid::text,
    jsonb_build_object('digest',dig,'decision',report_decision,'policyVersion','A11_LINK_REPORT_REVIEW_V1'),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='publicListing' THEN
  -- Independent OWNER public-source intake, never a SavedProduct lookup or provider qualification.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl','confirmed'))
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload->>'accountId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;aid:=(p_payload->>'accountId')::uuid;
  seller_key:=p_payload->>'sellerId';item_key:=p_payload->>'itemId';variant_key:=p_payload->>'variantId';
  public_title:=btrim(p_payload->>'publicTitle');seller_name:=btrim(p_payload->>'sellerName');short_url:=btrim(p_payload->>'providerUrl');
  IF seller_key !~ '^[1-9][0-9]{0,29}$' OR item_key !~ '^[1-9][0-9]{0,29}$' OR NOT (variant_key='SINGLE_VERIFIED' OR variant_key~'^[1-9][0-9]{0,29}$')
   OR length(public_title) NOT BETWEEN 1 AND 160 OR length(seller_name) NOT BETWEEN 1 AND 160
   OR (short_url<>'' AND short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  listing_url:='https://shopee.co.th/product/'||seller_key||'/'||item_key;
  SELECT a."marketplaceId" INTO market_id FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.id=aid AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE' FOR UPDATE OF a;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'PA02_publicListing' OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   SELECT id INTO seller_id FROM scc."Seller" WHERE "marketplaceId"=market_id AND "externalSellerId"=seller_key FOR UPDATE;
   IF seller_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."Seller" WHERE id=seller_id AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF seller_id IS NULL THEN
    INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),market_id,seller_key,seller_name,'ACTIVE',now_at) RETURNING id INTO seller_id;
   END IF;
   SELECT o.id,o."productId" INTO offer_id,product_id FROM scc."Offer" o WHERE o."marketplaceId"=market_id AND o."sellerId"=seller_id AND o."externalItemId"=item_key AND o."externalVariantKey"=variant_key FOR UPDATE;
   IF offer_id IS NULL THEN
    -- Neutral product, no false automotive fitment or merchant price.
    INSERT INTO scc."Product"(id,title,"updatedAt") VALUES(gen_random_uuid(),public_title,now_at) RETURNING id INTO product_id;
    INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
    VALUES(gen_random_uuid(),market_id,seller_id,product_id,item_key,variant_key,'THB',listing_url,'AVAILABLE',now_at,now_at) RETURNING id INTO offer_id;
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public seller review','Shopee Thailand','https://shopee.co.th/shop/'||seller_key,now_at,'Owner reviewed public seller; no private source','VERIFIED',now_at) RETURNING id INTO se_id;
    INSERT INTO scc."SellerEvidence"(id,"sellerId","evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),seller_id,se_id,'VERIFIED',now_at);
    INSERT INTO scc."CatalogReview"(id,"sellerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),seller_id,se_id,op,'APPROVED',dig,'Owner reviewed public seller',now_at,now_at);
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public offer review','Shopee Thailand',listing_url,now_at,'Owner reviewed exact listing and variant; no fitment','VERIFIED',now_at) RETURNING id INTO oe_id;
    INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),offer_id,oe_id,op,'APPROVED',scc.a10_offer_digest(product_id,0,seller_id,item_key,variant_key,listing_url,now_at),'Owner reviewed exact public offer',now_at,now_at);
   ELSIF NOT scc.a11_offer_reviewed(offer_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF short_url<>'' THEN
    SELECT l.id INTO link_id FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l."offerId"=offer_id AND l.status='DRAFT' AND l."shortUrl"=short_url;
    IF link_id IS NULL THEN
     IF EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l.status<>'RETIRED' AND (l."offerId"=offer_id OR l."shortUrl"=short_url)) THEN RAISE EXCEPTION 'PA02 conflicting link' USING ERRCODE='23505';END IF;
     INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"updatedAt")
     VALUES(gen_random_uuid(),aid,market_id,offer_id,short_url,gen_random_uuid()::text,'DRAFT',now_at) RETURNING id INTO link_id;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'PA02_publicListing','Offer',offer_id::text,now_at,rid::text,jsonb_build_object('digest',dig,'accountId',aid),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('centralCategoryCreate','centralGroupCategory') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='centralCategoryCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','name','parentId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR NOT (p_payload?'parentId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    category_name:=btrim(p_payload->>'name');
    IF length(category_name) NOT BETWEEN 1 AND 80 OR category_name~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->'parentId'<>'null'::jsonb THEN
     IF jsonb_typeof(p_payload->'parentId') IS DISTINCT FROM 'string' OR (p_payload->>'parentId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     parent_id:=(p_payload->>'parentId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" c WHERE c.id=parent_id AND c."parentId" IS NULL) THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    IF (SELECT count(*) FROM scc."CommerceCentralCategory")>=200 THEN RETURN jsonb_build_object('status','conflict');END IF;
    INSERT INTO scc."CommerceCentralCategory"(id,name,"normalizedName","parentId") VALUES(rid,category_name,lower(normalize(category_name,NFC)),parent_id);
    category_id:=rid;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','groupId','categoryId','expectedCategoryId'))
     OR jsonb_typeof(p_payload->'groupId') IS DISTINCT FROM 'string' OR (p_payload->>'groupId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR NOT (p_payload?'categoryId') OR NOT (p_payload?'expectedCategoryId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF EXISTS(SELECT 1 FROM unnest(ARRAY['categoryId','expectedCategoryId']) AS fields(k) WHERE p_payload->fields.k<>'null'::jsonb AND (jsonb_typeof(p_payload->fields.k) IS DISTINCT FROM 'string' OR (p_payload->>fields.k)!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;category_id:=(p_payload->>'categoryId')::uuid;
    IF category_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" WHERE id=category_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."CommerceComparisonGroup" SET "centralCategoryId"=category_id,"updatedAt"=now_at WHERE id=gid AND active AND "centralCategoryId" IS NOT DISTINCT FROM (p_payload->>'expectedCategoryId')::uuid;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceCentralCategory',coalesce(gid,category_id)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active,'centralCategoryId',"centralCategoryId") ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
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
 -- Only explicitly owner-submitted public offers, independent from private demand.
 WITH intake AS (
 SELECT a.id account_id,o.id offer_id,min(ev."occurredAt") queued_at
 FROM scc."AuditEvent" ev JOIN scc."Offer" o ON ev."entityRef"=o.id::text
 JOIN scc."AffiliateAccount" a ON ev."safeMetadata"->>'accountId'=a.id::text AND a."marketplaceId"=o."marketplaceId"
 JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 WHERE ev.action='PA02_publicListing' AND ev."entityType"='Offer' AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
 GROUP BY a.id,o.id
 ), classified AS (
 SELECT i.*,p.title,s."displayName" seller_name,s."externalSellerId" seller_key,o."externalItemId" item_key,o."externalVariantKey" variant_key,'https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId" url,
 CASE WHEN NOT scc.a11_offer_reviewed(o.id) THEN 'BLOCKED'
 WHEN NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=i.account_id AND l."offerId"=o.id AND l.status<>'RETIRED') THEN 'MISSING'
 ELSE 'UNDER_REVIEW' END task_state
 FROM intake i JOIN scc."Offer" o ON o.id=i.offer_id JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Product" p ON p.id=o."productId"
 WHERE s."externalSellerId"~'^[1-9][0-9]{0,29}$' AND o."externalItemId"~'^[1-9][0-9]{0,29}$' AND (o."externalVariantKey"='SINGLE_VERIFIED' OR o."externalVariantKey"~'^[1-9][0-9]{0,29}$')
 )
 SELECT (SELECT count(*) FROM classified WHERE task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('accountId',page.account_id,'offerId',page.offer_id,'title',page.title,'sellerName',page.seller_name,'sellerId',page.seller_key,'itemId',page.item_key,'variantId',page.variant_key,'listingUrl',page.url,'status',page.task_state,'queuedAt',page.queued_at) ORDER BY page.queued_at DESC,page.offer_id,page.account_id)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.offer_id,c.account_id LIMIT 200) page),'[]'::jsonb)
 INTO public_missing,public_tasks;
 -- Explicit public submissions are not private demand and never expose the submitter, saved URL or variant.
 -- Expired identifiers are removed on authenticated Owner queue reads as well as the member's own reads.
 DELETE FROM scc."CommerceListingSubmission" WHERE "expiresAt"<=now_at;
 WITH submitted AS (
  SELECT x."sellerId" seller_key,x."itemId" item_key,min(x."createdAt") queued_at
  FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id JOIN scc."AppUser" au ON au.id=c."userId" AND au.status='ACTIVE'
  WHERE c.purpose='COMMERCE_PUBLIC_LISTING' AND scc.pa02_listing_permission(c."userId",c."policyVersion",c."grantedAt",now_at) AND c."revokedAt" IS NULL AND c."grantedAt"<=now_at AND x."expiresAt">now_at
  GROUP BY x."sellerId",x."itemId"
 ), saved_listings AS (
  SELECT m.parts[1] AS seller_key, m.parts[2] AS item_key
  FROM scc."SavedProduct" p
  JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
  CROSS JOIN LATERAL regexp_match(p."originalUrl",
    '^https://(?:www\.)?shopee\.co\.th/product/([1-9][0-9]{0,29})/([1-9][0-9]{0,29})/?
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
) AS m(parts)
 ), public_identities AS (
  SELECT seller_key,item_key FROM submitted
  UNION
  SELECT seller_key,item_key FROM saved_listings
 ), classified AS (
  SELECT s.*,NULL::timestamptz AS queued_at,'MISSING'::text AS task_state
  FROM public_identities s
  WHERE scc.a11_pa02_public_missing(s.seller_key,s.item_key)
    AND NOT EXISTS (
      SELECT 1 FROM scc.a11_eligible_links() l
      WHERE (l.seller,l.item,l.variant)=(s.seller_key,s.item_key,'SINGLE_VERIFIED')
    )
 )
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

COMMIT;

 OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/Owner checks, audited writes, and report stewardship.
CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 category_id uuid; parent_id uuid; category_name text;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; public_tasks jsonb; public_missing bigint; submitted_tasks jsonb; submitted_missing bigint;
 aid uuid; market_id uuid; seller_id uuid; product_id uuid; offer_id uuid; se_id uuid; oe_id uuid; link_id uuid;
 seller_key text; item_key text; variant_key text; public_title text; seller_name text; listing_url text; short_url text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
 report_target uuid;
 report_decision text;
 expected_reported_at timestamptz;
 latest_reported_at timestamptz;
 latest_action text;
 review_at timestamptz;
 link_status text;
 link_reports jsonb;
BEGIN
 -- Route the owner device operations before acquiring the legacy shared account lock.
 IF p_payload->>'action' IN ('pushStatus','pushRegister','pushRevoke','pushRetry','pushOwnerFinish') THEN
  r:=scc.a11_pa02_owner_push(p_subject,p_session,p_payload);
  RETURN r||jsonb_build_object('accounts','[]'::jsonb,'offers','[]'::jsonb,'links','[]'::jsonb,'observations','[]'::jsonb,'activationEnabled',false,'payoutEnabled',false);
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='retireLink' AND p_payload?'expectedReportedAt' THEN
  -- Owner-only, audited disposition. A report is a signal, not proof of link health.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId','expectedReportedAt','decision','confirmed'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string'
   OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedReportedAt') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_payload->'decision') IS DISTINCT FROM 'string'
   OR p_payload->>'decision' NOT IN ('ACKNOWLEDGE','RETIRE')
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  report_target:=(p_payload->>'linkId')::uuid;
  report_decision:=p_payload->>'decision';
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  BEGIN
   expected_reported_at:=(p_payload->>'expectedReportedAt')::timestamptz;
  EXCEPTION WHEN OTHERS THEN
   RETURN jsonb_build_object('status','invalid');
  END;
  PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-review-request:'||rid::text,0));
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u
    OR prior."platformOperatorId" IS DISTINCT FROM op
    OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT_REVIEWED'
    OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
    OR prior."entityRef" IS DISTINCT FROM report_target::text
    OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
    OR prior."safeMetadata"->>'decision' IS DISTINCT FROM report_decision
   THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||report_target::text,0));
   SELECT e.action,e."occurredAt" INTO latest_action,latest_reported_at
   FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
   ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1;
   IF latest_action IS DISTINCT FROM 'A11_LINK_REPORT'
    OR latest_reported_at IS DISTINCT FROM expected_reported_at
   THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT l.status INTO link_status FROM scc."AffiliateLink" l WHERE l.id=report_target FOR UPDATE;
   IF link_status IS DISTINCT FROM 'ACTIVE' THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF report_decision='RETIRE' THEN
    UPDATE scc."AffiliateLink" SET status='RETIRED',"updatedAt"=now_at WHERE id=report_target AND status='ACTIVE';
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
    INTO review_at FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_LINK_REPORT_REVIEWED','AffiliateLink',report_target::text,review_at,rid::text,
    jsonb_build_object('digest',dig,'decision',report_decision,'policyVersion','A11_LINK_REPORT_REVIEW_V1'),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='publicListing' THEN
  -- Independent OWNER public-source intake, never a SavedProduct lookup or provider qualification.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl','confirmed'))
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload->>'accountId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;aid:=(p_payload->>'accountId')::uuid;
  seller_key:=p_payload->>'sellerId';item_key:=p_payload->>'itemId';variant_key:=p_payload->>'variantId';
  public_title:=btrim(p_payload->>'publicTitle');seller_name:=btrim(p_payload->>'sellerName');short_url:=btrim(p_payload->>'providerUrl');
  IF seller_key !~ '^[1-9][0-9]{0,29}$' OR item_key !~ '^[1-9][0-9]{0,29}$' OR NOT (variant_key='SINGLE_VERIFIED' OR variant_key~'^[1-9][0-9]{0,29}$')
   OR length(public_title) NOT BETWEEN 1 AND 160 OR length(seller_name) NOT BETWEEN 1 AND 160
   OR (short_url<>'' AND short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  listing_url:='https://shopee.co.th/product/'||seller_key||'/'||item_key;
  SELECT a."marketplaceId" INTO market_id FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.id=aid AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE' FOR UPDATE OF a;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'PA02_publicListing' OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   SELECT id INTO seller_id FROM scc."Seller" WHERE "marketplaceId"=market_id AND "externalSellerId"=seller_key FOR UPDATE;
   IF seller_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."Seller" WHERE id=seller_id AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF seller_id IS NULL THEN
    INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),market_id,seller_key,seller_name,'ACTIVE',now_at) RETURNING id INTO seller_id;
   END IF;
   SELECT o.id,o."productId" INTO offer_id,product_id FROM scc."Offer" o WHERE o."marketplaceId"=market_id AND o."sellerId"=seller_id AND o."externalItemId"=item_key AND o."externalVariantKey"=variant_key FOR UPDATE;
   IF offer_id IS NULL THEN
    -- Neutral product, no false automotive fitment or merchant price.
    INSERT INTO scc."Product"(id,title,"updatedAt") VALUES(gen_random_uuid(),public_title,now_at) RETURNING id INTO product_id;
    INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
    VALUES(gen_random_uuid(),market_id,seller_id,product_id,item_key,variant_key,'THB',listing_url,'AVAILABLE',now_at,now_at) RETURNING id INTO offer_id;
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public seller review','Shopee Thailand','https://shopee.co.th/shop/'||seller_key,now_at,'Owner reviewed public seller; no private source','VERIFIED',now_at) RETURNING id INTO se_id;
    INSERT INTO scc."SellerEvidence"(id,"sellerId","evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),seller_id,se_id,'VERIFIED',now_at);
    INSERT INTO scc."CatalogReview"(id,"sellerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),seller_id,se_id,op,'APPROVED',dig,'Owner reviewed public seller',now_at,now_at);
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public offer review','Shopee Thailand',listing_url,now_at,'Owner reviewed exact listing and variant; no fitment','VERIFIED',now_at) RETURNING id INTO oe_id;
    INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),offer_id,oe_id,op,'APPROVED',scc.a10_offer_digest(product_id,0,seller_id,item_key,variant_key,listing_url,now_at),'Owner reviewed exact public offer',now_at,now_at);
   ELSIF NOT scc.a11_offer_reviewed(offer_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF short_url<>'' THEN
    SELECT l.id INTO link_id FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l."offerId"=offer_id AND l.status='DRAFT' AND l."shortUrl"=short_url;
    IF link_id IS NULL THEN
     IF EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l.status<>'RETIRED' AND (l."offerId"=offer_id OR l."shortUrl"=short_url)) THEN RAISE EXCEPTION 'PA02 conflicting link' USING ERRCODE='23505';END IF;
     INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"updatedAt")
     VALUES(gen_random_uuid(),aid,market_id,offer_id,short_url,gen_random_uuid()::text,'DRAFT',now_at) RETURNING id INTO link_id;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'PA02_publicListing','Offer',offer_id::text,now_at,rid::text,jsonb_build_object('digest',dig,'accountId',aid),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('centralCategoryCreate','centralGroupCategory') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='centralCategoryCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','name','parentId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR NOT (p_payload?'parentId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    category_name:=btrim(p_payload->>'name');
    IF length(category_name) NOT BETWEEN 1 AND 80 OR category_name~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->'parentId'<>'null'::jsonb THEN
     IF jsonb_typeof(p_payload->'parentId') IS DISTINCT FROM 'string' OR (p_payload->>'parentId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     parent_id:=(p_payload->>'parentId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" c WHERE c.id=parent_id AND c."parentId" IS NULL) THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    IF (SELECT count(*) FROM scc."CommerceCentralCategory")>=200 THEN RETURN jsonb_build_object('status','conflict');END IF;
    INSERT INTO scc."CommerceCentralCategory"(id,name,"normalizedName","parentId") VALUES(rid,category_name,lower(normalize(category_name,NFC)),parent_id);
    category_id:=rid;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','groupId','categoryId','expectedCategoryId'))
     OR jsonb_typeof(p_payload->'groupId') IS DISTINCT FROM 'string' OR (p_payload->>'groupId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR NOT (p_payload?'categoryId') OR NOT (p_payload?'expectedCategoryId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF EXISTS(SELECT 1 FROM unnest(ARRAY['categoryId','expectedCategoryId']) AS fields(k) WHERE p_payload->fields.k<>'null'::jsonb AND (jsonb_typeof(p_payload->fields.k) IS DISTINCT FROM 'string' OR (p_payload->>fields.k)!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;category_id:=(p_payload->>'categoryId')::uuid;
    IF category_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" WHERE id=category_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."CommerceComparisonGroup" SET "centralCategoryId"=category_id,"updatedAt"=now_at WHERE id=gid AND active AND "centralCategoryId" IS NOT DISTINCT FROM (p_payload->>'expectedCategoryId')::uuid;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceCentralCategory',coalesce(gid,category_id)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active,'centralCategoryId',"centralCategoryId") ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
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
 -- Only explicitly owner-submitted public offers, independent from private demand.
 WITH intake AS (
 SELECT a.id account_id,o.id offer_id,min(ev."occurredAt") queued_at
 FROM scc."AuditEvent" ev JOIN scc."Offer" o ON ev."entityRef"=o.id::text
 JOIN scc."AffiliateAccount" a ON ev."safeMetadata"->>'accountId'=a.id::text AND a."marketplaceId"=o."marketplaceId"
 JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 WHERE ev.action='PA02_publicListing' AND ev."entityType"='Offer' AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
 GROUP BY a.id,o.id
 ), classified AS (
 SELECT i.*,p.title,s."displayName" seller_name,s."externalSellerId" seller_key,o."externalItemId" item_key,o."externalVariantKey" variant_key,'https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId" url,
 CASE WHEN NOT scc.a11_offer_reviewed(o.id) THEN 'BLOCKED'
 WHEN NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=i.account_id AND l."offerId"=o.id AND l.status<>'RETIRED') THEN 'MISSING'
 ELSE 'UNDER_REVIEW' END task_state
 FROM intake i JOIN scc."Offer" o ON o.id=i.offer_id JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Product" p ON p.id=o."productId"
 WHERE s."externalSellerId"~'^[1-9][0-9]{0,29}$' AND o."externalItemId"~'^[1-9][0-9]{0,29}$' AND (o."externalVariantKey"='SINGLE_VERIFIED' OR o."externalVariantKey"~'^[1-9][0-9]{0,29}$')
 )
 SELECT (SELECT count(*) FROM classified WHERE task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('accountId',page.account_id,'offerId',page.offer_id,'title',page.title,'sellerName',page.seller_name,'sellerId',page.seller_key,'itemId',page.item_key,'variantId',page.variant_key,'listingUrl',page.url,'status',page.task_state,'queuedAt',page.queued_at) ORDER BY page.queued_at DESC,page.offer_id,page.account_id)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.offer_id,c.account_id LIMIT 200) page),'[]'::jsonb)
 INTO public_missing,public_tasks;
 -- Explicit public submissions are not private demand and never expose the submitter, saved URL or variant.
 -- Expired identifiers are removed on authenticated Owner queue reads as well as the member's own reads.
 DELETE FROM scc."CommerceListingSubmission" WHERE "expiresAt"<=now_at;
 WITH submitted AS (
  SELECT x."sellerId" seller_key,x."itemId" item_key,min(x."createdAt") queued_at
  FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id JOIN scc."AppUser" au ON au.id=c."userId" AND au.status='ACTIVE'
  WHERE c.purpose='COMMERCE_PUBLIC_LISTING' AND scc.pa02_listing_permission(c."userId",c."policyVersion",c."grantedAt",now_at) AND c."revokedAt" IS NULL AND c."grantedAt"<=now_at AND x."expiresAt">now_at
  GROUP BY x."sellerId",x."itemId"
 ), saved_listings AS (
  SELECT m.parts[1] AS seller_key, m.parts[2] AS item_key
  FROM scc."SavedProduct" p
  JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
  CROSS JOIN LATERAL regexp_match(p."originalUrl",
    '^https://(?:www\.)?shopee\.co\.th/product/([1-9][0-9]{0,29})/([1-9][0-9]{0,29})/?
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
) AS m(parts)
 ), public_identities AS (
  SELECT seller_key,item_key FROM submitted
  UNION
  SELECT seller_key,item_key FROM saved_listings
 ), classified AS (
  SELECT s.*,NULL::timestamptz AS queued_at,'MISSING'::text AS task_state
  FROM public_identities s
  WHERE scc.a11_pa02_public_missing(s.seller_key,s.item_key)
    AND NOT EXISTS (
      SELECT 1 FROM scc.a11_eligible_links() l
      WHERE (l.seller,l.item,l.variant)=(s.seller_key,s.item_key,'SINGLE_VERIFIED')
    )
 )
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

COMMIT;

 THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 pid:=(p_payload->>'id')::uuid;rid:=(p_payload->>'requestId')::uuid;
 dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
 -- Serialize retries sharing the same idempotency key before checking the audit ledger.
 PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-request:'||rid::text,0));
 SELECT * INTO saved FROM scc."SavedProduct" WHERE id=pid AND "userId"=u FOR SHARE;
 IF NOT FOUND THEN
  RETURN jsonb_build_object('status','denied');
 END IF;
 effective_url:=scc.a11_effective_saved(pid);
 IF effective_url IS NULL THEN
  RETURN jsonb_build_object('status','conflict');
 END IF;
 SELECT count(*),(array_agg(l.id))[1] INTO link_count,lid
 FROM scc.a11_eligible_links() e
 JOIN scc."AffiliateLink" l ON l."offerId"=e.offer_id AND l."shortUrl"=e.link_url
 WHERE e.link_url=effective_url AND l.status='ACTIVE';
 IF link_count<>1 OR lid IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
 PERFORM 1 FROM scc."AffiliateLink" WHERE id=lid AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc.a11_effective_saved(pid) IS DISTINCT FROM effective_url THEN RETURN jsonb_build_object('status','conflict');END IF;
 -- Different members may report the same central link concurrently. Keep one open queue item.
 PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||lid::text,0));
 -- AuditEvent timestamps have millisecond precision; preserve strict ordering under the link lock.
 SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
 INTO now_at FROM scc."AuditEvent" e
 WHERE e."entityType"='AffiliateLink' AND e."entityRef"=lid::text
 AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
 SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
 IF FOUND THEN
  IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS NOT NULL
  OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT' OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
  OR prior."entityRef" IS DISTINCT FROM lid::text OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
  THEN RETURN jsonb_build_object('status','conflict');END IF;
  already_open:=true;
 ELSE
  SELECT e.action INTO latest_action FROM scc."AuditEvent" e
  WHERE e."entityType"='AffiliateLink' AND e."entityRef"=lid::text
  AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
  ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1;
  IF latest_action='A11_LINK_REPORT' THEN
   already_open:=true;
  ELSE
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,NULL,'A11_LINK_REPORT','AffiliateLink',lid::text,now_at,rid::text,
    jsonb_build_object('digest',dig,'consent',true,'reason','USER_REPORTED_LINK_FAILURE','policyVersion','A11_LINK_REPORT_V1'),now_at);
  END IF;
 END IF;
 -- Persist only the centrally resolved AffiliateLink identity. Never persist the member bookmark id,
 -- Original URL, member title, vehicle association, purchase history or reporter identity in the owner queue.
 r:=scc.a11_saved_products(p_subject,p_session,'{"action":"list"}'::jsonb);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_typeof(r->'items') IS DISTINCT FROM 'array' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('affiliateAvailable',scc.a11_effective_saved((x.item->>'id')::uuid) IS NOT NULL) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord);
 r:=jsonb_set(r,'{items}',enriched);
 RETURN r||jsonb_build_object('reportRecorded',true,'reportAlreadyOpen',already_open);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $;

-- Preserve M34 session/Owner checks, audited writes, and report stewardship.
CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 category_id uuid; parent_id uuid; category_name text;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; public_tasks jsonb; public_missing bigint; submitted_tasks jsonb; submitted_missing bigint;
 aid uuid; market_id uuid; seller_id uuid; product_id uuid; offer_id uuid; se_id uuid; oe_id uuid; link_id uuid;
 seller_key text; item_key text; variant_key text; public_title text; seller_name text; listing_url text; short_url text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
 report_target uuid;
 report_decision text;
 expected_reported_at timestamptz;
 latest_reported_at timestamptz;
 latest_action text;
 review_at timestamptz;
 link_status text;
 link_reports jsonb;
BEGIN
 -- Route the owner device operations before acquiring the legacy shared account lock.
 IF p_payload->>'action' IN ('pushStatus','pushRegister','pushRevoke','pushRetry','pushOwnerFinish') THEN
  r:=scc.a11_pa02_owner_push(p_subject,p_session,p_payload);
  RETURN r||jsonb_build_object('accounts','[]'::jsonb,'offers','[]'::jsonb,'links','[]'::jsonb,'observations','[]'::jsonb,'activationEnabled',false,'payoutEnabled',false);
 END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='retireLink' AND p_payload?'expectedReportedAt' THEN
  -- Owner-only, audited disposition. A report is a signal, not proof of link health.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId','expectedReportedAt','decision','confirmed'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string'
   OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedReportedAt') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_payload->'decision') IS DISTINCT FROM 'string'
   OR p_payload->>'decision' NOT IN ('ACKNOWLEDGE','RETIRE')
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  report_target:=(p_payload->>'linkId')::uuid;
  report_decision:=p_payload->>'decision';
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  BEGIN
   expected_reported_at:=(p_payload->>'expectedReportedAt')::timestamptz;
  EXCEPTION WHEN OTHERS THEN
   RETURN jsonb_build_object('status','invalid');
  END;
  PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-review-request:'||rid::text,0));
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u
    OR prior."platformOperatorId" IS DISTINCT FROM op
    OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT_REVIEWED'
    OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
    OR prior."entityRef" IS DISTINCT FROM report_target::text
    OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
    OR prior."safeMetadata"->>'decision' IS DISTINCT FROM report_decision
   THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||report_target::text,0));
   SELECT e.action,e."occurredAt" INTO latest_action,latest_reported_at
   FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
   ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1;
   IF latest_action IS DISTINCT FROM 'A11_LINK_REPORT'
    OR latest_reported_at IS DISTINCT FROM expected_reported_at
   THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT l.status INTO link_status FROM scc."AffiliateLink" l WHERE l.id=report_target FOR UPDATE;
   IF link_status IS DISTINCT FROM 'ACTIVE' THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF report_decision='RETIRE' THEN
    UPDATE scc."AffiliateLink" SET status='RETIRED',"updatedAt"=now_at WHERE id=report_target AND status='ACTIVE';
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
    INTO review_at FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_LINK_REPORT_REVIEWED','AffiliateLink',report_target::text,review_at,rid::text,
    jsonb_build_object('digest',dig,'decision',report_decision,'policyVersion','A11_LINK_REPORT_REVIEW_V1'),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='publicListing' THEN
  -- Independent OWNER public-source intake, never a SavedProduct lookup or provider qualification.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl','confirmed'))
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload->>'accountId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;aid:=(p_payload->>'accountId')::uuid;
  seller_key:=p_payload->>'sellerId';item_key:=p_payload->>'itemId';variant_key:=p_payload->>'variantId';
  public_title:=btrim(p_payload->>'publicTitle');seller_name:=btrim(p_payload->>'sellerName');short_url:=btrim(p_payload->>'providerUrl');
  IF seller_key !~ '^[1-9][0-9]{0,29}$' OR item_key !~ '^[1-9][0-9]{0,29}$' OR NOT (variant_key='SINGLE_VERIFIED' OR variant_key~'^[1-9][0-9]{0,29}$')
   OR length(public_title) NOT BETWEEN 1 AND 160 OR length(seller_name) NOT BETWEEN 1 AND 160
   OR (short_url<>'' AND short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  listing_url:='https://shopee.co.th/product/'||seller_key||'/'||item_key;
  SELECT a."marketplaceId" INTO market_id FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.id=aid AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE' FOR UPDATE OF a;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'PA02_publicListing' OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   SELECT id INTO seller_id FROM scc."Seller" WHERE "marketplaceId"=market_id AND "externalSellerId"=seller_key FOR UPDATE;
   IF seller_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."Seller" WHERE id=seller_id AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF seller_id IS NULL THEN
    INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),market_id,seller_key,seller_name,'ACTIVE',now_at) RETURNING id INTO seller_id;
   END IF;
   SELECT o.id,o."productId" INTO offer_id,product_id FROM scc."Offer" o WHERE o."marketplaceId"=market_id AND o."sellerId"=seller_id AND o."externalItemId"=item_key AND o."externalVariantKey"=variant_key FOR UPDATE;
   IF offer_id IS NULL THEN
    -- Neutral product, no false automotive fitment or merchant price.
    INSERT INTO scc."Product"(id,title,"updatedAt") VALUES(gen_random_uuid(),public_title,now_at) RETURNING id INTO product_id;
    INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
    VALUES(gen_random_uuid(),market_id,seller_id,product_id,item_key,variant_key,'THB',listing_url,'AVAILABLE',now_at,now_at) RETURNING id INTO offer_id;
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public seller review','Shopee Thailand','https://shopee.co.th/shop/'||seller_key,now_at,'Owner reviewed public seller; no private source','VERIFIED',now_at) RETURNING id INTO se_id;
    INSERT INTO scc."SellerEvidence"(id,"sellerId","evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),seller_id,se_id,'VERIFIED',now_at);
    INSERT INTO scc."CatalogReview"(id,"sellerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),seller_id,se_id,op,'APPROVED',dig,'Owner reviewed public seller',now_at,now_at);
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'PA02 manual public offer review','Shopee Thailand',listing_url,now_at,'Owner reviewed exact listing and variant; no fitment','VERIFIED',now_at) RETURNING id INTO oe_id;
    INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),offer_id,oe_id,op,'APPROVED',scc.a10_offer_digest(product_id,0,seller_id,item_key,variant_key,listing_url,now_at),'Owner reviewed exact public offer',now_at,now_at);
   ELSIF NOT scc.a11_offer_reviewed(offer_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF short_url<>'' THEN
    SELECT l.id INTO link_id FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l."offerId"=offer_id AND l.status='DRAFT' AND l."shortUrl"=short_url;
    IF link_id IS NULL THEN
     IF EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=aid AND l.status<>'RETIRED' AND (l."offerId"=offer_id OR l."shortUrl"=short_url)) THEN RAISE EXCEPTION 'PA02 conflicting link' USING ERRCODE='23505';END IF;
     INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"updatedAt")
     VALUES(gen_random_uuid(),aid,market_id,offer_id,short_url,gen_random_uuid()::text,'DRAFT',now_at) RETURNING id INTO link_id;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'PA02_publicListing','Offer',offer_id::text,now_at,rid::text,jsonb_build_object('digest',dig,'accountId',aid),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('centralCategoryCreate','centralGroupCategory') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='centralCategoryCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','name','parentId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR NOT (p_payload?'parentId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    category_name:=btrim(p_payload->>'name');
    IF length(category_name) NOT BETWEEN 1 AND 80 OR category_name~'[[:cntrl:]]' THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->'parentId'<>'null'::jsonb THEN
     IF jsonb_typeof(p_payload->'parentId') IS DISTINCT FROM 'string' OR (p_payload->>'parentId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     parent_id:=(p_payload->>'parentId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" c WHERE c.id=parent_id AND c."parentId" IS NULL) THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    IF (SELECT count(*) FROM scc."CommerceCentralCategory")>=200 THEN RETURN jsonb_build_object('status','conflict');END IF;
    INSERT INTO scc."CommerceCentralCategory"(id,name,"normalizedName","parentId") VALUES(rid,category_name,lower(normalize(category_name,NFC)),parent_id);
    category_id:=rid;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','requestId','groupId','categoryId','expectedCategoryId'))
     OR jsonb_typeof(p_payload->'groupId') IS DISTINCT FROM 'string' OR (p_payload->>'groupId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR NOT (p_payload?'categoryId') OR NOT (p_payload?'expectedCategoryId') THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF EXISTS(SELECT 1 FROM unnest(ARRAY['categoryId','expectedCategoryId']) AS fields(k) WHERE p_payload->fields.k<>'null'::jsonb AND (jsonb_typeof(p_payload->fields.k) IS DISTINCT FROM 'string' OR (p_payload->>fields.k)!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;category_id:=(p_payload->>'categoryId')::uuid;
    IF category_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM scc."CommerceCentralCategory" WHERE id=category_id) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."CommerceComparisonGroup" SET "centralCategoryId"=category_id,"updatedAt"=now_at WHERE id=gid AND active AND "centralCategoryId" IS NOT DISTINCT FROM (p_payload->>'expectedCategoryId')::uuid;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceCentralCategory',coalesce(gid,category_id)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active,'centralCategoryId',"centralCategoryId") ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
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
 -- Only explicitly owner-submitted public offers, independent from private demand.
 WITH intake AS (
 SELECT a.id account_id,o.id offer_id,min(ev."occurredAt") queued_at
 FROM scc."AuditEvent" ev JOIN scc."Offer" o ON ev."entityRef"=o.id::text
 JOIN scc."AffiliateAccount" a ON ev."safeMetadata"->>'accountId'=a.id::text AND a."marketplaceId"=o."marketplaceId"
 JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 WHERE ev.action='PA02_publicListing' AND ev."entityType"='Offer' AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
 GROUP BY a.id,o.id
 ), classified AS (
 SELECT i.*,p.title,s."displayName" seller_name,s."externalSellerId" seller_key,o."externalItemId" item_key,o."externalVariantKey" variant_key,'https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId" url,
 CASE WHEN NOT scc.a11_offer_reviewed(o.id) THEN 'BLOCKED'
 WHEN NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=i.account_id AND l."offerId"=o.id AND l.status<>'RETIRED') THEN 'MISSING'
 ELSE 'UNDER_REVIEW' END task_state
 FROM intake i JOIN scc."Offer" o ON o.id=i.offer_id JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Product" p ON p.id=o."productId"
 WHERE s."externalSellerId"~'^[1-9][0-9]{0,29}$' AND o."externalItemId"~'^[1-9][0-9]{0,29}$' AND (o."externalVariantKey"='SINGLE_VERIFIED' OR o."externalVariantKey"~'^[1-9][0-9]{0,29}$')
 )
 SELECT (SELECT count(*) FROM classified WHERE task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('accountId',page.account_id,'offerId',page.offer_id,'title',page.title,'sellerName',page.seller_name,'sellerId',page.seller_key,'itemId',page.item_key,'variantId',page.variant_key,'listingUrl',page.url,'status',page.task_state,'queuedAt',page.queued_at) ORDER BY page.queued_at DESC,page.offer_id,page.account_id)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.offer_id,c.account_id LIMIT 200) page),'[]'::jsonb)
 INTO public_missing,public_tasks;
 -- Explicit public submissions are not private demand and never expose the submitter, saved URL or variant.
 -- Expired identifiers are removed on authenticated Owner queue reads as well as the member's own reads.
 DELETE FROM scc."CommerceListingSubmission" WHERE "expiresAt"<=now_at;
 WITH submitted AS (
  SELECT x."sellerId" seller_key,x."itemId" item_key,min(x."createdAt") queued_at
  FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id JOIN scc."AppUser" au ON au.id=c."userId" AND au.status='ACTIVE'
  WHERE c.purpose='COMMERCE_PUBLIC_LISTING' AND scc.pa02_listing_permission(c."userId",c."policyVersion",c."grantedAt",now_at) AND c."revokedAt" IS NULL AND c."grantedAt"<=now_at AND x."expiresAt">now_at
  GROUP BY x."sellerId",x."itemId"
 ), saved_listings AS (
  SELECT m.parts[1] AS seller_key, m.parts[2] AS item_key
  FROM scc."SavedProduct" p
  JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
  CROSS JOIN LATERAL regexp_match(p."originalUrl",
    '^https://(?:www\.)?shopee\.co\.th/product/([1-9][0-9]{0,29})/([1-9][0-9]{0,29})/?
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
) AS m(parts)
 ), public_identities AS (
  SELECT seller_key,item_key FROM submitted
  UNION
  SELECT seller_key,item_key FROM saved_listings
 ), classified AS (
  SELECT s.*,NULL::timestamptz AS queued_at,'MISSING'::text AS task_state
  FROM public_identities s
  WHERE scc.a11_pa02_public_missing(s.seller_key,s.item_key)
    AND NOT EXISTS (
      SELECT 1 FROM scc.a11_eligible_links() l
      WHERE (l.seller,l.item,l.variant)=(s.seller_key,s.item_key,'SINGLE_VERIFIED')
    )
 )
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb), 'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

COMMIT;
