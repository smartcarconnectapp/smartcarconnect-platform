BEGIN;
-- PA02 additive native writer and privacy prerequisite. No data seed, release or model changes.
CREATE OR REPLACE FUNCTION scc.a11_tasks()
RETURNS TABLE(task_key text,account_id uuid,channel_ref text,seller text,item text,variant text,listing text,task_status text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH demand AS (
 SELECT a.id aid,a."marketplaceId" mid,a."channelRef" channel,a."authorizationPolicyVersion" policy,a."authorizationEvidenceId" evidence,
 p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH'
 AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">statement_timestamp()
 JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
 GROUP BY 1,2,3,4,5,6,7,8 HAVING count(DISTINCT p."userId")>=5
 ), matched AS (
 SELECT d.*,o.id oid,CASE WHEN o.id IS NULL THEN 0 ELSE (SELECT count(*) FROM scc."AffiliateLink" l WHERE l."accountId"=d.aid AND l."offerId"=o.id AND l.status<>'RETIRED' AND (l."channelRef" IS NULL OR l."channelRef"=d.channel)) END n,
 (SELECT count(*) FROM scc.a11_eligible_links() e WHERE (e.seller,e.item,e.variant)=(d.seller,d.item,d.variant)) eligible
 FROM demand d LEFT JOIN scc."Seller" s ON s."marketplaceId"=d.mid AND s."externalSellerId"=d.seller
 LEFT JOIN scc."Offer" o ON o."marketplaceId"=d.mid AND o."sellerId"=s.id AND o."externalItemId"=d.item AND o."externalVariantKey"=d.variant
 )
 SELECT encode(sha256(convert_to(jsonb_build_array(d.aid,d.channel,d.policy,d.evidence,d.seller,d.item,d.variant)::text,'UTF8')),'hex'),
 d.aid,d.channel,d.seller,d.item,d.variant,'https://shopee.co.th/product/'||d.seller||'/'||d.item,
 CASE WHEN d.eligible=1 AND d.n=1 THEN 'READY' WHEN d.n=0 THEN 'MISSING'
 WHEN d.n=1 AND EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=d.aid AND l."offerId"=d.oid AND l.status='DRAFT' AND l."channelRef"=d.channel) THEN 'UNDER_REVIEW' ELSE 'BLOCKED' END
 FROM matched d
$$;

CREATE OR REPLACE FUNCTION scc.commerce_central_admin_m18(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r jsonb; act text:=p_payload->>'action'; u uuid; op uuid; rid uuid; dig text; prior scc."AuditEvent"%ROWTYPE;
 a scc."AffiliateAccount"%ROWTYPE; task record; sid uuid; pid uuid; oid uuid; es uuid; eo uuid; el uuid; lid uuid;
 short_url text; title_value text; seller_name text; reason_value text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp()); count_missing bigint; tasks jsonb;
BEGIN
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF act NOT IN ('list','draftAccount','draftLink','retireLink','taskDraft') THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act='taskDraft' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','taskKey','providerUrl','publicTitle','sellerName','reason','confirmed'))
  OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','taskKey','providerUrl','publicTitle','sellerName','reason']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
  OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  OR (p_payload->>'taskKey') !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  short_url:=p_payload->>'providerUrl';title_value:=btrim(p_payload->>'publicTitle');seller_name:=btrim(p_payload->>'sellerName');reason_value:=btrim(p_payload->>'reason');
  IF short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$' OR length(title_value) NOT BETWEEN 1 AND 160
  OR length(seller_name) NOT BETWEEN 1 AND 160 OR length(reason_value) NOT BETWEEN 10 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF NOT EXISTS(SELECT 1 FROM scc.a11_tasks() WHERE task_key=p_payload->>'taskKey') THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'A11_taskDraft'
   OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   SELECT * INTO a FROM scc.a11_policy_account();
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
   PERFORM 1 FROM scc."AffiliateAccount" WHERE id=a.id FOR UPDATE;
   -- Re-evaluate after locking; never use stale task selection or a customer URL.
   SELECT * INTO task FROM scc.a11_tasks() WHERE task_key=p_payload->>'taskKey' AND account_id=a.id AND task_status='MISSING';
   IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT id INTO sid FROM scc."Seller" WHERE "marketplaceId"=a."marketplaceId" AND "externalSellerId"=task.seller FOR UPDATE;
   IF FOUND AND NOT EXISTS(SELECT 1 FROM scc."Seller" WHERE id=sid AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF sid IS NULL THEN
    INSERT INTO scc."Seller"(id,"marketplaceId","externalSellerId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),a."marketplaceId",task.seller,seller_name,'ACTIVE',now_at) RETURNING id INTO sid;
   END IF;
   SELECT id INTO oid FROM scc."Offer" WHERE "marketplaceId"=a."marketplaceId" AND "sellerId"=sid AND "externalItemId"=task.item AND "externalVariantKey"=task.variant FOR UPDATE;
   IF oid IS NULL THEN
    -- Neutral product, not curated fitment. The only source is owner-attested public listing review.
    INSERT INTO scc."Product"(id,title,"updatedAt") VALUES(gen_random_uuid(),title_value,now_at) RETURNING id INTO pid;
    INSERT INTO scc."Offer"(id,"marketplaceId","sellerId","productId","externalItemId","externalVariantKey",currency,url,availability,"observedAt","updatedAt")
    VALUES(gen_random_uuid(),a."marketplaceId",sid,pid,task.item,task.variant,'THB',task.listing,'AVAILABLE',now_at,now_at) RETURNING id INTO oid;
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'A11 owner-reviewed public seller','Shopee Thailand','https://shopee.co.th/shop/'||task.seller,now_at,'Manual public listing observation only','VERIFIED',now_at) RETURNING id INTO es;
    INSERT INTO scc."SellerEvidence"(id,"sellerId","evidenceId",status,"updatedAt") VALUES(gen_random_uuid(),sid,es,'VERIFIED',now_at);
    INSERT INTO scc."CatalogReview"(id,"sellerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),sid,es,op,'APPROVED',dig,reason_value,now_at,now_at);
    INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
    VALUES(gen_random_uuid(),'A11 owner-reviewed public offer','Shopee Thailand',task.listing,now_at,'Manual exact listing/variant observation, no fitment','VERIFIED',now_at) RETURNING id INTO eo;
    INSERT INTO scc."CatalogReview"(id,"offerId","evidenceId","reviewerId",state,"targetDigest",reason,"decidedAt","updatedAt")
    VALUES(gen_random_uuid(),oid,eo,op,'APPROVED',scc.a10_offer_digest(pid,0,sid,task.item,task.variant,task.listing,now_at),reason_value,now_at,now_at);
   ELSIF NOT scc.a11_offer_reviewed(oid) THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=a.id AND l.status<>'RETIRED' AND (l."channelRef" IS NULL OR l."channelRef"=a."channelRef") AND (l."offerId"=oid OR l."shortUrl"=short_url)) THEN
    RAISE EXCEPTION 'A11 conflicting link' USING ERRCODE='23505';
   END IF;
   -- Owner attestation is NOT provider verification: always save DRAFT with UNVERIFIED evidence.
   INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt","rightsNote","reviewStatus","updatedAt")
   VALUES(gen_random_uuid(),'A11 manual affiliate link awaiting qualification','Shopee Thailand',short_url,now_at,'Owner pasted provider link; no activation or entitlement inferred','UNVERIFIED',now_at) RETURNING id INTO el;
   INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt","updatedAt")
   VALUES(gen_random_uuid(),a.id,a."marketplaceId",oid,short_url,gen_random_uuid()::text,'DRAFT',a."channelRef",a."authorizationPolicyVersion",el,least(a."authorizationExpiresAt",now_at+interval '7 days'),now_at) RETURNING id INTO lid;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_taskDraft','Affiliate',lid::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.a11_affiliate_admin(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  r:=scc.a11_affiliate_admin(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT count(*) FILTER(WHERE task_status='MISSING') INTO count_missing FROM scc.a11_tasks();
 SELECT coalesce(jsonb_agg(jsonb_build_object('taskKey',t.task_key,'accountId',t.account_id,'channelRef',t.channel_ref,'sellerId',t.seller,'itemId',t.item,'variantId',t.variant,'listingUrl',t.listing,'status',t.task_status) ORDER BY t.task_status,t.task_key),'[]'::jsonb)
 INTO tasks FROM (SELECT * FROM scc.a11_tasks() WHERE task_status<>'READY' ORDER BY CASE WHEN task_status='MISSING' THEN 0 ELSE 1 END,task_key LIMIT 200) t;
 RETURN r||jsonb_build_object('queueEnabled',EXISTS(SELECT 1 FROM scc.a11_policy_account()),'missingCount',count_missing,'tasks',tasks);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; public_tasks jsonb; public_missing bigint;
 aid uuid; market_id uuid; seller_id uuid; product_id uuid; offer_id uuid; se_id uuid; oe_id uuid; link_id uuid;
 seller_key text; item_key text; variant_key text; public_title text; seller_name text; listing_url text; short_url text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='publicListing' THEN
  -- Independent OWNER public-source intake, never a SavedProduct lookup or provider qualification.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl','confirmed'))
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId','sellerId','itemId','variantId','publicTitle','sellerName','providerUrl']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 -- Only explicitly owner-submitted public offers, independent from private demand.
 WITH intake AS (
 SELECT a.id account_id,o.id offer_id,min(ev."occurredAt") queued_at
 FROM scc."AuditEvent" ev JOIN scc."Offer" o ON ev."entityRef"=o.id::text
 JOIN scc."AffiliateAccount" a ON ev."safeMetadata"->>'accountId'=a.id::text AND a."marketplaceId"=o."marketplaceId"
 JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 WHERE ev.action='PA02_publicListing' AND ev."entityType"='Offer' AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
 GROUP BY a.id,o.id
 ), classified AS (
 SELECT i.*,p.title,s."displayName" seller_name,s."externalSellerId" seller_key,o."externalItemId" item_key,o."externalVariantKey" variant_key,o.url,
 CASE WHEN NOT scc.a11_offer_reviewed(o.id) THEN 'BLOCKED'
 WHEN NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" l WHERE l."accountId"=i.account_id AND l."offerId"=o.id AND l.status<>'RETIRED') THEN 'MISSING'
 ELSE 'UNDER_REVIEW' END task_state
 FROM intake i JOIN scc."Offer" o ON o.id=i.offer_id JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Product" p ON p.id=o."productId"
 )
 SELECT (SELECT count(*) FROM classified WHERE task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('accountId',account_id,'offerId',offer_id,'title',title,'sellerName',seller_name,'sellerId',seller_key,'itemId',item_key,'variantId',variant_key,'listingUrl',url,'status',task_state,'queuedAt',queued_at) ORDER BY queued_at DESC,offer_id,account_id)
 FROM (SELECT * FROM classified ORDER BY CASE WHEN task_state='MISSING' THEN 0 ELSE 1 END,queued_at DESC,offer_id,account_id LIMIT 200) page),'[]'::jsonb)
 INTO public_missing,public_tasks;
 RETURN r||jsonb_build_object('publicTasks',public_tasks,'publicMissingCount',public_missing,'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

   OR (p_payload->>'accountId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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

   THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;aid:=(p_payload->>'accountId')::uuid;
  seller_key:=p_payload->>'sellerId';item_key:=p_payload->>'itemId';variant_key:=p_payload->>'variantId';
  public_title:=btrim(p_payload->>'publicTitle');seller_name:=btrim(p_payload->>'sellerName');short_url:=btrim(p_payload->>'providerUrl');
  IF seller_key !~ '^[1-9][0-9]{0,29},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 OR item_key !~ '^[1-9][0-9]{0,29},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
 OR NOT (variant_key='SINGLE_VERIFIED' OR variant_key~'^[1-9][0-9]{0,29},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
)
   OR length(public_title) NOT BETWEEN 1 AND 160 OR length(seller_name) NOT BETWEEN 1 AND 160
   OR (short_url<>'' AND short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200},'comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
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
) THEN RETURN jsonb_build_object('status','invalid');END IF;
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

COMMIT;
