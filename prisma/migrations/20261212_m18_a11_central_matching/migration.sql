BEGIN;
-- A11 M18 additive central identity binding; no release or live data seeded.
ALTER TABLE scc."SavedProduct"
 ADD COLUMN "matchMarketplace" text, ADD COLUMN "matchSellerId" text, ADD COLUMN "matchItemId" text,
 ADD COLUMN "matchVariantId" text, ADD COLUMN "matchPolicyVersion" text, ADD COLUMN "matchProofDigest" text,
 ADD COLUMN "matchExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_saved_identity" CHECK (
 num_nonnulls("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchPolicyVersion","matchProofDigest","matchExpiresAt")=0
 OR (num_nonnulls("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchPolicyVersion","matchProofDigest","matchExpiresAt")=7
 AND "matchMarketplace"='SHOPEE_TH' AND "matchSellerId"~'^[1-9][0-9]{0,29}$' AND "matchItemId"~'^[1-9][0-9]{0,29}$'
 AND ("matchVariantId"='SINGLE_VERIFIED' OR "matchVariantId"~'^[1-9][0-9]{0,29}$')
 AND length("matchPolicyVersion") BETWEEN 1 AND 100 AND "matchProofDigest"~'^[a-f0-9]{64}$'));
CREATE INDEX "a11_saved_match_idx" ON scc."SavedProduct"("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchExpiresAt") WHERE "matchMarketplace" IS NOT NULL;
ALTER TABLE scc."AffiliateAccount"
 ADD COLUMN "channelRef" text, ADD COLUMN "authorizationPolicyVersion" text,
 ADD COLUMN "authorizationEvidenceId" uuid REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 ADD COLUMN "authorizationExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_account_proof" CHECK(num_nonnulls("channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt")=0 OR
 (num_nonnulls("channelRef","authorizationPolicyVersion","authorizationEvidenceId","authorizationExpiresAt")=4 AND length("channelRef") BETWEEN 1 AND 100 AND length("authorizationPolicyVersion") BETWEEN 1 AND 100));
ALTER TABLE scc."AffiliateLink"
 ADD COLUMN "channelRef" text, ADD COLUMN "linkPolicyVersion" text,
 ADD COLUMN "linkEvidenceId" uuid REFERENCES scc."EvidenceSource"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 ADD COLUMN "linkExpiresAt" timestamptz(3),
 ADD CONSTRAINT "a11_link_proof" CHECK(num_nonnulls("channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt")=0 OR
 (num_nonnulls("channelRef","linkPolicyVersion","linkEvidenceId","linkExpiresAt")=4 AND length("channelRef") BETWEEN 1 AND 100 AND length("linkPolicyVersion") BETWEEN 1 AND 100));
CREATE UNIQUE INDEX "a11_current_link" ON scc."AffiliateLink"("accountId","offerId","channelRef") WHERE status<>'RETIRED' AND "channelRef" IS NOT NULL;
CREATE UNIQUE INDEX "a11_current_url" ON scc."AffiliateLink"("accountId","channelRef","shortUrl") WHERE status<>'RETIRED' AND "channelRef" IS NOT NULL;

-- No provider entitlement or release is seeded. All evidence intake is closed to the application.
CREATE FUNCTION scc.a11_release_current(p_key text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT f.state='ACTIVE' AND f."rolloutPercent"=100 AND f."startsAt"<=statement_timestamp()
 AND f."endsAt">statement_timestamp() AND op.status='ACTIVE' AND op."authorityKind"='OWNER' AND op."revokedAt" IS NULL
 FROM scc."FeatureRelease" f JOIN scc."PlatformOperator" op ON op.id=f."changedById"
 WHERE f."featureKey"=p_key AND f.environment='DEV' ORDER BY f.version DESC LIMIT 1),false)
$$;

-- Requires a single unambiguous, independently qualified account. Both privacy and provider/use
-- gates must be active. Commercial handoff has a separate release, not granted by this migration.
CREATE FUNCTION scc.a11_policy_account() RETURNS SETOF scc."AffiliateAccount"
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH eligible AS (
 SELECT a.* FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 JOIN scc."EvidenceSource" e ON e.id=a."authorizationEvidenceId"
 WHERE scc.a11_release_current('A11_PRIVATE_MATCHING') AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
 AND a.status='ACTIVE' AND a."channelAuthorizationStatus"='VERIFIED' AND a."channelRef" IS NOT NULL
 AND a."authorizationPolicyVersion" IS NOT NULL AND a."authorizationExpiresAt">statement_timestamp()
 AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp()
 ) SELECT * FROM eligible WHERE (SELECT count(*) FROM eligible)=1
$$;

-- Trusted resolver boundary: only DB owner/trusted future adapter can call. No app grant,
-- no browser proof, no raw URL passed to Admin. Resolution contract is not yet provider-qualified.
CREATE FUNCTION scc.a11_bind_saved_identity(p_subject uuid,p_session uuid,p_id uuid,p_revision integer,p_url_digest text,
 p_seller text,p_item text,p_variant text,p_policy text,p_proof text,p_expires timestamptz)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE a scc."AffiliateAccount"%ROWTYPE; u uuid; row_data scc."SavedProduct"%ROWTYPE;
BEGIN
 SELECT * INTO a FROM scc.a11_policy_account();
 IF NOT FOUND OR p_policy IS DISTINCT FROM a."authorizationPolicyVersion" OR p_expires IS NULL
 OR p_expires<=statement_timestamp() OR p_expires>a."authorizationExpiresAt"
 OR p_proof IS NULL OR p_proof !~ '^[a-f0-9]{64}$' OR p_seller IS NULL OR p_seller !~ '^[1-9][0-9]{0,29}$'
 OR p_item IS NULL OR p_item !~ '^[1-9][0-9]{0,29}$' OR p_variant IS NULL
 OR NOT (p_variant='SINGLE_VERIFIED' OR p_variant~'^[1-9][0-9]{0,29}$') THEN RETURN false;END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN false;END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN false;END IF;
 SELECT * INTO row_data FROM scc."SavedProduct" WHERE id=p_id AND "userId"=u FOR UPDATE;
 IF NOT FOUND OR row_data.revision IS DISTINCT FROM p_revision
 OR encode(sha256(convert_to(row_data."originalUrl",'UTF8')),'hex') IS DISTINCT FROM p_url_digest
 OR row_data."originalUrl" !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee)/' THEN RETURN false;END IF;
 -- A still-current conflicting proof is never overwritten silently.
 IF row_data."matchExpiresAt">statement_timestamp() AND row_data."matchPolicyVersion"=p_policy
 AND (row_data."matchSellerId",row_data."matchItemId",row_data."matchVariantId") IS DISTINCT FROM (p_seller,p_item,p_variant) THEN RETURN false;END IF;
 UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH',"matchSellerId"=p_seller,"matchItemId"=p_item,
 "matchVariantId"=p_variant,"matchPolicyVersion"=p_policy,"matchProofDigest"=p_proof,"matchExpiresAt"=p_expires WHERE id=p_id;
 RETURN true;
END $$;

CREATE FUNCTION scc.a11_offer_reviewed(p_offer uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM scc."Offer" o JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId"
 JOIN scc."Product" p ON p.id=o."productId"
 WHERE o.id=p_offer AND o.availability='AVAILABLE' AND s.status='ACTIVE' AND p.status IN ('DRAFT','ACTIVE')
 AND o.url='https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId"
 AND o."observedAt" BETWEEN statement_timestamp()-interval '7 days' AND statement_timestamp()
 AND EXISTS(SELECT 1 FROM scc."CatalogReview" r JOIN scc."EvidenceSource" e ON e.id=r."evidenceId"
 WHERE r."offerId"=o.id AND r.state='APPROVED' AND e."reviewStatus"='VERIFIED'
 AND e."observedAt" BETWEEN statement_timestamp()-interval '7 days' AND statement_timestamp()
 AND r."targetDigest"=scc.a10_offer_digest(p.id,p."curationRevision",s.id,o."externalItemId",o."externalVariantKey",o.url,o."observedAt"))
 AND EXISTS(SELECT 1 FROM scc."SellerEvidence" se JOIN scc."EvidenceSource" e ON e.id=se."evidenceId"
 JOIN scc."CatalogReview" r ON r."sellerId"=s.id AND r."evidenceId"=e.id
 WHERE se."sellerId"=s.id AND se.status='VERIFIED' AND r.state='APPROVED' AND e."reviewStatus"='VERIFIED'
 AND e."observedAt" BETWEEN statement_timestamp()-interval '7 days' AND statement_timestamp()))
$$;

CREATE FUNCTION scc.a11_eligible_links() RETURNS TABLE(seller text,item text,variant text,link_url text,offer_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT s."externalSellerId",o."externalItemId",o."externalVariantKey",l."shortUrl",o.id
 FROM scc.a11_policy_account() a JOIN scc."AffiliateLink" l ON l."accountId"=a.id AND l."marketplaceId"=a."marketplaceId"
 JOIN scc."Offer" o ON o.id=l."offerId" AND o."marketplaceId"=a."marketplaceId"
 JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId"
 JOIN scc."EvidenceSource" e ON e.id=l."linkEvidenceId"
 WHERE scc.a11_release_current('A11_AFFILIATE_HANDOFF') AND l.status='ACTIVE' AND l."channelRef"=a."channelRef"
 AND l."linkPolicyVersion"=a."authorizationPolicyVersion" AND l."linkExpiresAt">statement_timestamp()
 AND e."reviewStatus"='VERIFIED' AND e.reference=l."shortUrl" AND e."observedAt"<=statement_timestamp()
 AND l."shortUrl"~'^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$'
 AND scc.a11_offer_reviewed(o.id)
 AND NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" x WHERE x."accountId"=a.id AND x."offerId"=o.id AND x.status<>'RETIRED' AND x.id<>l.id AND (x."channelRef" IS NULL OR x."channelRef"=a."channelRef"))
$$;

CREATE FUNCTION scc.a11_effective_saved(p_id uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN count(*)=1 THEN min(l.link_url) END
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p.id=p_id
 JOIN scc.a11_eligible_links() l ON (l.seller,l.item,l.variant)=(p."matchSellerId",p."matchItemId",p."matchVariantId")
 WHERE p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">statement_timestamp()
$$;

-- M16 retains single canonical save/click/export writer. Wrapper only enriches its own user result.
CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r jsonb; act text:=p_payload->>'action'; original_url text; effective_url text; prefer_original boolean:=false; pid uuid; enriched jsonb;
BEGIN
 IF p_payload?'preferOriginal' THEN
  IF act IS DISTINCT FROM 'click' OR jsonb_typeof(p_payload->'preferOriginal') IS DISTINCT FROM 'boolean' THEN RETURN jsonb_build_object('status','invalid');END IF;
  prefer_original:=(p_payload->>'preferOriginal')::boolean;
 END IF;
 r:=scc.personal_saved_products(p_subject,p_session,p_payload-'preferOriginal');
 IF r->>'status' IS DISTINCT FROM 'ready' OR act='export' THEN RETURN r;END IF;
 -- No private matching projection is read unless current trusted policy is enabled.
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('affiliateAvailable',scc.a11_effective_saved((x.item->>'id')::uuid) IS NOT NULL) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord);
 r:=jsonb_set(r,'{items}',enriched);
 IF act='click' THEN
  pid:=(p_payload->>'id')::uuid;
  SELECT x->>'url' INTO original_url FROM jsonb_array_elements(r->'items') x WHERE x->>'id'=pid::text;
  IF original_url IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
  IF NOT prefer_original THEN effective_url:=scc.a11_effective_saved(pid);END IF;
  RETURN r||jsonb_build_object('reorder',jsonb_build_object('originalUrl',original_url,'effectiveUrl',coalesce(effective_url,original_url),
   'source',CASE WHEN effective_url IS NULL THEN 'ORIGINAL' ELSE 'AFFILIATE' END,
   'disclosure',CASE WHEN effective_url IS NOT NULL THEN 'แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์นี้' END));
 END IF;
 RETURN r;
END $$;

CREATE FUNCTION scc.a11_tasks()
RETURNS TABLE(task_key text,account_id uuid,channel_ref text,seller text,item text,variant text,listing text,task_status text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH demand AS (
 SELECT DISTINCT a.id aid,a."marketplaceId" mid,a."channelRef" channel,a."authorizationPolicyVersion" policy,a."authorizationEvidenceId" evidence,
 p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH'
 AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">statement_timestamp()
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

-- Keep old owner-only draft/account path. New task writer cannot activate a link, and no financial intake.
CREATE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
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

-- Explicitly close all private helpers and expose only session-checked wrapper functions.
DO $acl$ DECLARE r text; f text; funcs text[]:=ARRAY[
 'scc.a11_release_current(text)','scc.a11_policy_account()','scc.a11_bind_saved_identity(uuid,uuid,uuid,integer,text,text,text,text,text,text,timestamptz)',
 'scc.a11_offer_reviewed(uuid)','scc.a11_eligible_links()','scc.a11_effective_saved(uuid)','scc.a11_tasks()',
 'scc.a11_saved_products(uuid,uuid,jsonb)','scc.a11_central_admin(uuid,uuid,jsonb)'];
BEGIN
 FOREACH f IN ARRAY funcs LOOP
 EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM PUBLIC';
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM '||quote_ident(r);END IF;
 END LOOP;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb),scc.a11_central_admin(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
