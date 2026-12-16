BEGIN;
-- Explicit member opt-in is distinct from a private SavedProduct and cannot resolve an exact variant.
CREATE TABLE scc."CommerceListingSubmission" (
 id uuid PRIMARY KEY REFERENCES scc."Consent"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 "sellerId" text NOT NULL, "itemId" text NOT NULL,
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "expiresAt" timestamptz(3) NOT NULL,
 CONSTRAINT pa02_public_identity CHECK ("sellerId"~'^[1-9][0-9]{0,29}$' AND "itemId"~'^[1-9][0-9]{0,29}$'),
 CONSTRAINT pa02_public_dates CHECK ("expiresAt">"createdAt" AND "expiresAt"<="createdAt"+interval '30 days')
);
CREATE INDEX "CommerceListingSubmission_sellerId_itemId_expiresAt_idx" ON scc."CommerceListingSubmission"("sellerId","itemId","expiresAt");
CREATE INDEX "CommerceListingSubmission_expiresAt_idx" ON scc."CommerceListingSubmission"("expiresAt");
ALTER TABLE scc."CommerceListingSubmission" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."CommerceListingSubmission" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

-- Private member-entered purchase confirmation amount, not shared price or expense.
ALTER TABLE scc."SavedProductEvent" ADD COLUMN "privatePurchasePriceThb" decimal(12,2);
ALTER TABLE scc."SavedProductEvent" ADD CONSTRAINT pa02_private_purchase_price CHECK ("privatePurchasePriceThb" IS NULL OR (kind='PURCHASE_CONFIRMED' AND "privatePurchasePriceThb">=0));
-- Central taxonomy does not read or modify personal categories.
CREATE TABLE scc."CommerceCentralCategory" (
 id uuid PRIMARY KEY, name text NOT NULL, "normalizedName" text NOT NULL, "parentId" uuid REFERENCES scc."CommerceCentralCategory"(id) ON DELETE RESTRICT ON UPDATE CASCADE,
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CHECK(length(name) BETWEEN 1 AND 80 AND name!~'[[:cntrl:]]' AND "normalizedName"=lower(normalize(name,NFC))), CHECK(id IS DISTINCT FROM "parentId")
);
CREATE INDEX "CommerceCentralCategory_parentId_idx" ON scc."CommerceCentralCategory"("parentId");
CREATE UNIQUE INDEX pa02_central_category_sibling_key ON scc."CommerceCentralCategory"("parentId","normalizedName") NULLS NOT DISTINCT;
ALTER TABLE scc."CommerceCentralCategory" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."CommerceCentralCategory" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
ALTER TABLE scc."CommerceComparisonGroup" ADD COLUMN "centralCategoryId" uuid REFERENCES scc."CommerceCentralCategory"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
CREATE INDEX "CommerceComparisonGroup_centralCategoryId_idx" ON scc."CommerceComparisonGroup"("centralCategoryId");
-- PA02 additive native writer and privacy prerequisite.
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


-- Device endpoint is a capability. No direct table grants; no member projection.
CREATE TABLE scc."CommerceOwnerPushSubscription" (
 id uuid PRIMARY KEY, "ownerId" uuid NOT NULL REFERENCES scc."AppUser"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 "sessionId" uuid NOT NULL, endpoint text NOT NULL UNIQUE, "vapidKey" text NOT NULL,
 "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "updatedAt" timestamptz(3) NOT NULL, "expiresAt" timestamptz(3) NOT NULL,
 CHECK(length(endpoint)<=2048 AND endpoint~'^https://(fcm\.googleapis\.com/fcm/send/|updates\.push\.services\.mozilla\.com/wpush/v2/|web\.push\.apple\.com/)[A-Za-z0-9_:/.-]+$'),
 CHECK("vapidKey"~'^[A-Za-z0-9_-]{87}$'), CHECK("expiresAt">"updatedAt" AND "expiresAt"<="updatedAt"+interval '90 days')
);
CREATE INDEX "CommerceOwnerPushSubscription_ownerId_expiresAt_idx" ON scc."CommerceOwnerPushSubscription"("ownerId","expiresAt");
CREATE TABLE scc."CommerceOwnerPushNotice" (
 id uuid PRIMARY KEY, "subscriptionId" uuid NOT NULL REFERENCES scc."CommerceOwnerPushSubscription"(id) ON DELETE CASCADE ON UPDATE CASCADE,
 "sellerId" text NOT NULL, "itemId" text NOT NULL, status text NOT NULL DEFAULT 'PENDING', attempts integer NOT NULL DEFAULT 0,
 "claimId" uuid UNIQUE, "nextAttemptAt" timestamptz(3) NOT NULL, "createdAt" timestamptz(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "expiresAt" timestamptz(3) NOT NULL, "acceptedAt" timestamptz(3),
 UNIQUE("subscriptionId","sellerId","itemId"), CHECK("sellerId"~'^[1-9][0-9]{0,29}$' AND "itemId"~'^[1-9][0-9]{0,29}$'),
 CHECK(status IN ('PENDING','ACCEPTED','STOPPED') AND attempts BETWEEN 0 AND 3),
 CHECK("expiresAt">"createdAt" AND "expiresAt"<="createdAt"+interval '30 days'),
 CHECK((status='ACCEPTED')=("acceptedAt" IS NOT NULL)), CHECK(status='PENDING' OR "claimId" IS NULL)
);
CREATE INDEX "CommerceOwnerPushNotice_status_nextAttemptAt_idx" ON scc."CommerceOwnerPushNotice"(status,"nextAttemptAt");
CREATE INDEX "CommerceOwnerPushNotice_expiresAt_idx" ON scc."CommerceOwnerPushNotice"("expiresAt");
ALTER TABLE scc."CommerceOwnerPushSubscription" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."CommerceOwnerPushNotice" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scc."CommerceOwnerPushSubscription",scc."CommerceOwnerPushNotice" FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE FUNCTION scc.a11_pa02_public_missing(p_seller text,p_item text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT NOT EXISTS(
   SELECT 1 FROM scc."Offer" o JOIN scc."Seller" se ON se.id=o."sellerId" AND se."marketplaceId"=o."marketplaceId"
   JOIN scc."Marketplace" m ON m.id=o."marketplaceId" AND m.code='SHOPEE_TH' AND m.status='ACTIVE'
   JOIN scc."AffiliateLink" l ON l."offerId"=o.id AND l."marketplaceId"=m.id AND l.status='DRAFT'
   JOIN scc."AffiliateAccount" a ON a.id=l."accountId" AND a."marketplaceId"=m.id AND a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED'
   WHERE se."externalSellerId"=p_seller AND o."externalItemId"=p_item AND scc.a11_offer_reviewed(o.id)
   AND EXISTS(SELECT 1 FROM scc."AuditEvent" ev WHERE ev.action='PA02_publicListing' AND ev."entityType"='Offer' AND ev."entityRef"=o.id::text AND ev."safeMetadata"->>'accountId'=a.id::text)
  )
$$;
REVOKE ALL ON FUNCTION scc.a11_pa02_public_missing(text,text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;

CREATE FUNCTION scc.a11_pa02_owner_push(p_subject uuid,p_session uuid,p_payload jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; operator_id uuid; act text:=p_payload->>'action'; ep text:=p_payload->>'endpoint'; vk text:=p_payload->>'vapidKey';
 submit_id uuid; token_id uuid; sk text; ik text; expiry timestamptz; outcome text;
 stamp timestamptz:=date_trunc('milliseconds',statement_timestamp()); tasks jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act IN ('pushStatus','pushRegister','pushRevoke','pushRetry','pushOwnerFinish') THEN
  SELECT id INTO operator_id FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=stamp FOR SHARE;
  IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 END IF;
 IF act IN ('pushStatus','pushRegister','pushRevoke') THEN
  IF act<>'pushStatus' AND (ep IS NULL OR length(ep)>2048 OR ep!~'^https://(fcm\.googleapis\.com/fcm/send/|updates\.push\.services\.mozilla\.com/wpush/v2/|web\.push\.apple\.com/)[A-Za-z0-9_:/.-]+$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF act='pushRegister' THEN
   IF vk IS NULL OR vk!~'^[A-Za-z0-9_-]{87}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   DELETE FROM scc."CommerceOwnerPushSubscription" WHERE "ownerId"=u AND "expiresAt"<=stamp;
   IF EXISTS(SELECT 1 FROM scc."CommerceOwnerPushSubscription" s WHERE s.endpoint=ep AND s."ownerId"<>u) THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF NOT EXISTS(SELECT 1 FROM scc."CommerceOwnerPushSubscription" s WHERE s.endpoint=ep AND s."ownerId"=u)
    AND (SELECT count(*) FROM scc."CommerceOwnerPushSubscription" WHERE "ownerId"=u)>=3 THEN RETURN jsonb_build_object('status','conflict');END IF;
   INSERT INTO scc."CommerceOwnerPushSubscription"(id,"ownerId","sessionId",endpoint,"vapidKey","updatedAt","expiresAt")
   VALUES(gen_random_uuid(),u,p_session,ep,vk,stamp,stamp+interval '90 days')
   ON CONFLICT(endpoint) DO UPDATE SET "sessionId"=p_session,"vapidKey"=vk,"updatedAt"=stamp,"expiresAt"=stamp+interval '90 days'
   WHERE "CommerceOwnerPushSubscription"."ownerId"=u;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSIF act='pushRevoke' THEN DELETE FROM scc."CommerceOwnerPushSubscription" s WHERE s.endpoint=ep AND s."ownerId"=u;END IF;
  RETURN jsonb_build_object('status','ready','registered',EXISTS(SELECT 1 FROM scc."CommerceOwnerPushSubscription" s WHERE s."ownerId"=u AND s."sessionId"=p_session AND s.endpoint=ep AND s."vapidKey"=vk AND s."expiresAt">stamp));
 END IF;
 IF act IN ('pushClaim','pushFinish') THEN
  IF p_payload->>'submissionId' IS NULL OR (p_payload->>'submissionId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  submit_id:=(p_payload->>'submissionId')::uuid;
  SELECT x."sellerId",x."itemId",x."expiresAt" INTO sk,ik,expiry FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id
  WHERE x.id=submit_id AND c."userId"=u AND c.purpose='COMMERCE_PUBLIC_LISTING' AND c."policyVersion"='PA02_PUBLIC_LISTING_V1' AND c."revokedAt" IS NULL AND c."grantedAt"<=stamp AND x."expiresAt">stamp;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 END IF;
 IF act IN ('pushFinish','pushOwnerFinish') THEN
  IF p_payload->>'claimId' IS NULL OR (p_payload->>'claimId')!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  token_id:=(p_payload->>'claimId')::uuid;outcome:=p_payload->>'result';
  IF outcome IS NULL OR outcome NOT IN ('accepted','retry','expired','rejected') THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF outcome='expired' THEN
   DELETE FROM scc."CommerceOwnerPushSubscription" s USING scc."CommerceOwnerPushNotice" n WHERE n."subscriptionId"=s.id AND n."claimId"=token_id
    AND (CASE WHEN act='pushOwnerFinish' THEN s."ownerId"=u ELSE n."sellerId"=sk AND n."itemId"=ik END);
  ELSE
   UPDATE scc."CommerceOwnerPushNotice" n SET "claimId"=NULL,status=CASE WHEN outcome='accepted' THEN 'ACCEPTED' WHEN outcome='retry' AND n.attempts<3 THEN 'PENDING' ELSE 'STOPPED' END,
    "acceptedAt"=CASE WHEN outcome='accepted' THEN stamp ELSE NULL END,"nextAttemptAt"=stamp+interval '5 minutes'
   FROM scc."CommerceOwnerPushSubscription" s WHERE s.id=n."subscriptionId" AND n."claimId"=token_id AND n.status='PENDING'
    AND (CASE WHEN act='pushOwnerFinish' THEN s."ownerId"=u ELSE n."sellerId"=sk AND n."itemId"=ik END);
  END IF;
  RETURN jsonb_build_object('status','ready');
 END IF;
 IF act NOT IN ('pushClaim','pushRetry') OR vk IS NULL OR vk!~'^[A-Za-z0-9_-]{87}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
 DELETE FROM scc."CommerceOwnerPushNotice" WHERE "expiresAt"<=stamp;
 IF act='pushClaim' AND scc.a11_pa02_public_missing(sk,ik) THEN
  INSERT INTO scc."CommerceOwnerPushNotice"(id,"subscriptionId","sellerId","itemId","nextAttemptAt","createdAt","expiresAt")
  SELECT gen_random_uuid(),s.id,sk,ik,stamp,stamp,expiry
  FROM scc."CommerceOwnerPushSubscription" s JOIN scc."AppUser" a ON a.id=s."ownerId" AND a.status='ACTIVE'
  JOIN scc."PlatformOperator" o ON o."userId"=a.id AND o."authorityKind"='OWNER' AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=stamp
  WHERE s."expiresAt">stamp AND s."vapidKey"=vk AND coalesce(scc_auth_private.is_live_session(a."authSubject",s."sessionId"),false)
  ON CONFLICT("subscriptionId","sellerId","itemId") DO NOTHING;
 ELSIF act='pushRetry' THEN
  -- Explicit owner retry also reconciles a committed submission whose post-commit claim was interrupted.
  INSERT INTO scc."CommerceOwnerPushNotice"(id,"subscriptionId","sellerId","itemId","nextAttemptAt","createdAt","expiresAt")
  SELECT gen_random_uuid(),s.id,q.seller_key,q.item_key,stamp,stamp,q.expiry
  FROM scc."CommerceOwnerPushSubscription" s JOIN scc."AppUser" a ON a.id=s."ownerId" AND a.status='ACTIVE'
  CROSS JOIN LATERAL (
   SELECT x."sellerId" seller_key,x."itemId" item_key,max(x."expiresAt") expiry
   FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id JOIN scc."AppUser" member ON member.id=c."userId" AND member.status='ACTIVE'
   WHERE x."expiresAt">stamp AND c.purpose='COMMERCE_PUBLIC_LISTING' AND c."policyVersion"='PA02_PUBLIC_LISTING_V1' AND c."revokedAt" IS NULL AND c."grantedAt"<=stamp
    AND scc.a11_pa02_public_missing(x."sellerId",x."itemId")
    AND NOT EXISTS(SELECT 1 FROM scc."CommerceOwnerPushNotice" n WHERE n."subscriptionId"=s.id AND n."sellerId"=x."sellerId" AND n."itemId"=x."itemId")
   GROUP BY x."sellerId",x."itemId" ORDER BY min(x."createdAt") DESC,x."sellerId",x."itemId" LIMIT 200
  ) q
  WHERE s."ownerId"=u AND s."expiresAt">stamp AND s."vapidKey"=vk AND coalesce(scc_auth_private.is_live_session(a."authSubject",s."sessionId"),false)
  ON CONFLICT("subscriptionId","sellerId","itemId") DO NOTHING;
 END IF;
 WITH due AS (
  SELECT n.id,s.endpoint FROM scc."CommerceOwnerPushNotice" n JOIN scc."CommerceOwnerPushSubscription" s ON s.id=n."subscriptionId"
  JOIN scc."AppUser" a ON a.id=s."ownerId" AND a.status='ACTIVE'
  JOIN scc."PlatformOperator" o ON o."userId"=a.id AND o."authorityKind"='OWNER' AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=stamp
  WHERE n.status='PENDING' AND n.attempts<3 AND n."nextAttemptAt"<=stamp AND n."expiresAt">stamp AND s."expiresAt">stamp AND s."vapidKey"=vk
   AND coalesce(scc_auth_private.is_live_session(a."authSubject",s."sessionId"),false)
   AND (CASE WHEN act='pushRetry' THEN s."ownerId"=u ELSE n."sellerId"=sk AND n."itemId"=ik END)
   AND scc.a11_pa02_public_missing(n."sellerId",n."itemId")
   AND EXISTS(SELECT 1 FROM scc."CommerceListingSubmission" x JOIN scc."Consent" c ON c.id=x.id JOIN scc."AppUser" member ON member.id=c."userId" AND member.status='ACTIVE'
    WHERE x."sellerId"=n."sellerId" AND x."itemId"=n."itemId" AND x."expiresAt">stamp AND c.purpose='COMMERCE_PUBLIC_LISTING' AND c."policyVersion"='PA02_PUBLIC_LISTING_V1' AND c."revokedAt" IS NULL AND c."grantedAt"<=stamp)
  ORDER BY n."nextAttemptAt",n.id LIMIT 3 FOR UPDATE OF n SKIP LOCKED
 ), claimed AS (
  UPDATE scc."CommerceOwnerPushNotice" n SET "claimId"=gen_random_uuid(),attempts=n.attempts+1,"nextAttemptAt"=stamp+interval '1 minute'
  FROM due d WHERE n.id=d.id RETURNING n."claimId",d.endpoint
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('claimId',"claimId",'endpoint',endpoint)),'[]'::jsonb) INTO tasks FROM claimed;
 RETURN jsonb_build_object('status','ready','pushTasks',tasks);
END $$;
REVOKE ALL ON FUNCTION scc.a11_pa02_owner_push(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 category_id uuid; parent_id uuid; category_name text;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 groups jsonb; members jsonb; demand jsonb; public_tasks jsonb; public_missing bigint; submitted_tasks jsonb; submitted_missing bigint;
 aid uuid; market_id uuid; seller_id uuid; product_id uuid; offer_id uuid; se_id uuid; oe_id uuid; link_id uuid;
 seller_key text; item_key text; variant_key text; public_title text; seller_name text; listing_url text; short_url text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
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
 IF act='publicListing' THEN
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
  WHERE c.purpose='COMMERCE_PUBLIC_LISTING' AND c."policyVersion"='PA02_PUBLIC_LISTING_V1' AND c."revokedAt" IS NULL AND c."grantedAt"<=now_at AND x."expiresAt">now_at
  GROUP BY x."sellerId",x."itemId"
 ), classified AS (
  SELECT s.*, CASE WHEN scc.a11_pa02_public_missing(s.seller_key,s.item_key) THEN 'MISSING' ELSE 'UNDER_REVIEW' END task_state
  FROM submitted s
 )
 SELECT (SELECT count(*) FROM classified c WHERE c.task_state='MISSING'),
 coalesce((SELECT jsonb_agg(jsonb_build_object('sellerId',p.seller_key,'itemId',p.item_key,'listingUrl','https://shopee.co.th/product/'||p.seller_key||'/'||p.item_key,'status',p.task_state) ORDER BY p.queued_at DESC,p.seller_key,p.item_key)
 FROM (SELECT c.* FROM classified c ORDER BY CASE WHEN c.task_state='MISSING' THEN 0 ELSE 1 END,c.queued_at DESC,c.seller_key,c.item_key LIMIT 200) p),'[]'::jsonb)
 INTO submitted_missing,submitted_tasks;
 RETURN r||jsonb_build_object('submittedTasks',submitted_tasks,'submittedMissingCount',submitted_missing,'publicTasks',public_tasks,'publicMissingCount',public_missing,'publicQueueAvailable',EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.status='DRAFT' AND a."channelAuthorizationStatus"='UNVERIFIED' AND m.code='SHOPEE_TH' AND m.status='ACTIVE'),'centralCategories',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'parentId',c."parentId") ORDER BY c."parentId" NULLS FIRST,c.name,c.id) FROM scc."CommerceCentralCategory" c),'[]'::jsonb),'comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

CREATE OR REPLACE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb; vehicles jsonb; chosen_period uuid; bookmark scc."SavedProduct"%ROWTYPE; comparison jsonb; selected_offer uuid; destination text;
 purchase_amount numeric(12,2); purchase_event scc."SavedProductEvent"%ROWTYPE;
 submission_id uuid; submitted_seller text; submitted_item text; submissions jsonb; prior_consent scc."Consent"%ROWTYPE;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';

 IF act IN ('pushClaim','pushFinish') THEN
  RETURN scc.a11_pa02_owner_push(p_subject,p_session,p_payload)||jsonb_build_object('items','[]'::jsonb);
 END IF;
 -- A voluntary public listing suggestion is not a bookmark transfer. No private bookmark is read for this action.
 IF act='submitPublicListing' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS payload_key(key_name) WHERE payload_key.key_name NOT IN ('action','requestId','sellerId','itemId','consentVersion','confirmed'))
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR p_payload->>'consentVersion' IS DISTINCT FROM 'PA02_PUBLIC_LISTING_V1'
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','sellerId','itemId']) AS required_key(key_name) WHERE jsonb_typeof(p_payload->required_key.key_name) IS DISTINCT FROM 'string')
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload->>'sellerId') !~ '^[1-9][0-9]{0,29}$' OR (p_payload->>'itemId') !~ '^[1-9][0-9]{0,29}$'
   THEN RETURN jsonb_build_object('status','invalid');END IF;
  submission_id:=(p_payload->>'requestId')::uuid;submitted_seller:=p_payload->>'sellerId';submitted_item:=p_payload->>'itemId';
  SELECT * INTO prior_consent FROM scc."Consent" WHERE id=submission_id;
  IF FOUND THEN
   IF prior_consent."userId"<>u OR prior_consent.purpose<>'COMMERCE_PUBLIC_LISTING' OR prior_consent."policyVersion"<>'PA02_PUBLIC_LISTING_V1' OR prior_consent."revokedAt" IS NOT NULL
    OR NOT EXISTS(SELECT 1 FROM scc."CommerceListingSubmission" x WHERE x.id=submission_id AND x."sellerId"=submitted_seller AND x."itemId"=submitted_item AND x."expiresAt">now_at)
    THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   -- Serialize submissions under the existing member lock; exact duplicate is a conflict, not another request.
   IF EXISTS(SELECT 1 FROM scc."CommerceListingSubmission" x JOIN scc."Consent" consent_row ON consent_row.id=x.id WHERE consent_row."userId"=u AND consent_row.purpose='COMMERCE_PUBLIC_LISTING' AND consent_row."revokedAt" IS NULL AND x."expiresAt">now_at AND x."sellerId"=submitted_seller AND x."itemId"=submitted_item)
    THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF (SELECT count(*) FROM scc."CommerceListingSubmission" x JOIN scc."Consent" consent_row ON consent_row.id=x.id WHERE consent_row."userId"=u AND consent_row.purpose='COMMERCE_PUBLIC_LISTING' AND consent_row."revokedAt" IS NULL AND x."expiresAt">now_at)>=200
    THEN RETURN jsonb_build_object('status','limit');END IF;
   INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES(submission_id,u,'COMMERCE_PUBLIC_LISTING','PA02_PUBLIC_LISTING_V1',now_at,now_at);
   INSERT INTO scc."CommerceListingSubmission"(id,"sellerId","itemId","createdAt","expiresAt") VALUES(submission_id,submitted_seller,submitted_item,now_at,now_at+interval '30 days');
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='withdrawPublicListing' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS payload_key(key_name) WHERE payload_key.key_name NOT IN ('action','id')) OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  submission_id:=(p_payload->>'id')::uuid;
  SELECT * INTO prior_consent FROM scc."Consent" WHERE id=submission_id AND "userId"=u AND purpose='COMMERCE_PUBLIC_LISTING' AND "policyVersion"='PA02_PUBLIC_LISTING_V1' FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  UPDATE scc."Consent" SET "revokedAt"=now_at,"updatedAt"=now_at WHERE id=submission_id AND "revokedAt" IS NULL;
  DELETE FROM scc."CommerceListingSubmission" WHERE id=submission_id;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('compare','compareOpen') THEN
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
 ELSIF act='confirmPurchase' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS fields(k) WHERE fields.k NOT IN ('action','id','requestId','privatePurchasePriceThb'))
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['id','requestId']) AS fields(k) WHERE jsonb_typeof(p_payload->fields.k) IS DISTINCT FROM 'string' OR (p_payload->>fields.k)!~*'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;rid:=(p_payload->>'requestId')::uuid;
  IF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE id=target AND "userId"=u) THEN RETURN jsonb_build_object('status','denied');END IF;
  IF p_payload?'privatePurchasePriceThb' AND p_payload->'privatePurchasePriceThb'<>'null'::jsonb THEN
   IF jsonb_typeof(p_payload->'privatePurchasePriceThb') IS DISTINCT FROM 'string' OR (p_payload->>'privatePurchasePriceThb')!~'^(0|[1-9][0-9]{0,9})([.][0-9]{1,2})?$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   purchase_amount:=(p_payload->>'privatePurchasePriceThb')::numeric(12,2);
  END IF;
  SELECT * INTO purchase_event FROM scc."SavedProductEvent" WHERE id=rid;
  IF FOUND AND (purchase_event."savedProductId"<>target OR purchase_event.kind<>'PURCHASE_CONFIRMED' OR purchase_event."privatePurchasePriceThb" IS DISTINCT FROM purchase_amount) THEN RETURN jsonb_build_object('status','conflict');END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload-'privatePurchasePriceThb');
  IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
  UPDATE scc."SavedProductEvent" SET "privatePurchasePriceThb"=purchase_amount WHERE id=rid AND "savedProductId"=target AND kind='PURCHASE_CONFIRMED';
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
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor','bike','smartphone','headphones','plug','sprout','heart','dumbbell','notebook','baby','generic') THEN RETURN jsonb_build_object('status','invalid');END IF;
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
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId",'privatePurchaseHistory',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'amountThb',h."privatePurchasePriceThb"::text,'occurredAt',h."occurredAt") ORDER BY h."occurredAt" DESC,h.id) FROM (SELECT e.id,e."privatePurchasePriceThb",e."occurredAt" FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id AND e.kind='PURCHASE_CONFIRMED' AND e."privatePurchasePriceThb" IS NOT NULL ORDER BY e."occurredAt" DESC,e.id LIMIT CASE WHEN act='export' THEN NULL ELSE 20 END) h),'[]'::jsonb),'compareAvailable',CASE WHEN act='export' THEN false ELSE scc.commerce_compare_options(p.id,u,p_subject,p_session) IS NOT NULL END,'vehiclePeriodId',CASE WHEN act='export' OR EXISTS(SELECT 1 FROM jsonb_array_elements(vehicles) a WHERE a->>'periodId'=p."vehiclePeriodId"::text) THEN p."vehiclePeriodId" ELSE NULL END) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 -- Remove expired identifiers when the member returns; expired requests never appear in any queue.
 DELETE FROM scc."CommerceListingSubmission" x USING scc."Consent" consent_row WHERE consent_row.id=x.id AND consent_row."userId"=u AND x."expiresAt"<=now_at;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'listingUrl','https://shopee.co.th/product/'||x."sellerId"||'/'||x."itemId",'expiresAt',x."expiresAt") ORDER BY x."createdAt" DESC,x.id),'[]'::jsonb)
 INTO submissions FROM scc."CommerceListingSubmission" x JOIN scc."Consent" consent_row ON consent_row.id=x.id WHERE consent_row."userId"=u AND consent_row.purpose='COMMERCE_PUBLIC_LISTING' AND consent_row."policyVersion"='PA02_PUBLIC_LISTING_V1' AND consent_row."revokedAt" IS NULL AND x."expiresAt">now_at;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('publicSubmissions',submissions,'categories',categories,'ownedVehicles',vehicles)||CASE WHEN act IN ('compare','compareOpen') THEN jsonb_build_object('comparison',comparison) ELSE '{}'::jsonb END;
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

-- Legacy scc_runtime exists in disposable/older installations but is absent in current DEV.
-- Deny it when present; never create the obsolete role or expand the active ACL.
DO $pa02_legacy_acl$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN
  EXECUTE 'REVOKE ALL ON scc."CommerceListingSubmission",scc."CommerceCentralCategory",scc."CommerceOwnerPushSubscription",scc."CommerceOwnerPushNotice" FROM scc_runtime';
  EXECUTE 'REVOKE ALL ON FUNCTION scc.a11_pa02_public_missing(text,text),scc.a11_pa02_owner_push(uuid,uuid,jsonb) FROM scc_runtime';
 END IF;
END $pa02_legacy_acl$;

COMMIT;
