BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL search_path=pg_catalog;

CREATE FUNCTION scc.a11_link_reports()
RETURNS TABLE(link_id uuid,title text,seller_name text,seller_id text,item_id text,variant_id text,listing_url text,affiliate_url text,reported_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
 WITH latest AS (
  SELECT DISTINCT ON (e."entityRef") e."entityRef",e.action,e."occurredAt"
  FROM scc."AuditEvent" e
  WHERE e."entityType"='AffiliateLink' AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
  ORDER BY e."entityRef",e."occurredAt" DESC,e.id DESC
 )
 SELECT l.id,p.title,s."displayName",s."externalSellerId",o."externalItemId",o."externalVariantKey",o.url,l."shortUrl",latest."occurredAt"
 FROM latest
 JOIN scc."AffiliateLink" l ON l.id=latest."entityRef"::uuid
 JOIN scc."Offer" o ON o.id=l."offerId" AND o."marketplaceId"=l."marketplaceId"
 JOIN scc."Product" p ON p.id=o."productId"
 JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId"
 WHERE latest.action='A11_LINK_REPORT'
 ORDER BY latest."occurredAt" DESC,l.id
$$;

CREATE FUNCTION scc.a11_report_saved_link(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; pid uuid; rid uuid; saved scc."SavedProduct"%ROWTYPE; prior scc."AuditEvent"%ROWTYPE;
 link_count bigint; lid uuid; latest_action text; dig text; already_open boolean:=false;
 r jsonb; enriched jsonb; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object'
 OR p_payload->>'action' IS DISTINCT FROM 'reportLink'
 OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','requestId','consent'))
 OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
 OR p_payload->'consent' IS DISTINCT FROM 'true'::jsonb
 OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 pid:=(p_payload->>'id')::uuid;rid:=(p_payload->>'requestId')::uuid;
 dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
 -- Serialize retries sharing the same idempotency key before checking the audit ledger.
 PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-request:'||rid::text,0));
 SELECT * INTO saved FROM scc."SavedProduct" WHERE id=pid AND "userId"=u FOR SHARE;
 IF NOT FOUND OR saved."matchMarketplace"<>'SHOPEE_TH' OR scc.a11_effective_saved(pid) IS NULL THEN
  RETURN jsonb_build_object('status','conflict');
 END IF;
 SELECT count(*),(array_agg(l.id))[1] INTO link_count,lid
 FROM scc.a11_eligible_links() e
 JOIN scc."AffiliateLink" l ON l."offerId"=e.offer_id AND l."shortUrl"=e.link_url
 WHERE (e.seller,e.item,e.variant)=(saved."matchSellerId",saved."matchItemId",saved."matchVariantId");
 IF link_count<>1 OR lid IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
 PERFORM 1 FROM scc."AffiliateLink" WHERE id=lid AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND OR scc.a11_effective_saved(pid) IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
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
 r:=scc.personal_saved_products(p_subject,p_session,'{"action":"list"}'::jsonb);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_typeof(r->'items') IS DISTINCT FROM 'array' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('affiliateAvailable',scc.a11_effective_saved((x.item->>'id')::uuid) IS NOT NULL) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord);
 r:=jsonb_set(r,'{items}',enriched);
 RETURN r||jsonb_build_object('reportRecorded',true,'reportAlreadyOpen',already_open);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

CREATE OR REPLACE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r jsonb; act text:=p_payload->>'action'; original_url text; effective_url text; prefer_original boolean:=false; pid uuid; enriched jsonb;
BEGIN
 IF act='reportLink' THEN RETURN scc.a11_report_saved_link(p_subject,p_session,p_payload);END IF;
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

CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE r jsonb; act text:=p_payload->>'action'; u uuid; op uuid; rid uuid; dig text; prior scc."AuditEvent"%ROWTYPE;
 a scc."AffiliateAccount"%ROWTYPE; task record; sid uuid; pid uuid; oid uuid; es uuid; eo uuid; el uuid; lid uuid;
 short_url text; title_value text; seller_name text; reason_value text; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp()); count_missing bigint; tasks jsonb; link_reports jsonb; link_id_to_resolve uuid;
BEGIN
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF act NOT IN ('list','draftAccount','draftLink','retireLink','taskDraft','linkReportResolve') THEN RETURN jsonb_build_object('status','invalid');END IF;
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF act='linkReportResolve' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId','confirmed'))
  OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
  OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string'
  OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,
  'sellerId',x.seller_id,'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at) ORDER BY x.reported_at DESC,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('queueEnabled',EXISTS(SELECT 1 FROM scc.a11_policy_account()),'missingCount',count_missing,'tasks',tasks,'linkReports',link_reports);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;
  OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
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
  THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;link_id_to_resolve:=(p_payload->>'linkId')::uuid;
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  -- Serialize report resolution with new member reports for the same central link.
  PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||link_id_to_resolve::text,0));
  SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
  INTO now_at FROM scc."AuditEvent" e
  WHERE e."entityType"='AffiliateLink' AND e."entityRef"=link_id_to_resolve::text
  AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op
   OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT_REVIEWED' OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
   OR prior."entityRef" IS DISTINCT FROM link_id_to_resolve::text OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
   THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM scc.a11_link_reports() x WHERE x.link_id=link_id_to_resolve)
   THEN RETURN jsonb_build_object('status','conflict');END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_LINK_REPORT_REVIEWED','AffiliateLink',link_id_to_resolve::text,now_at,rid::text,
    jsonb_build_object('digest',dig,'confirmed',true,'policyVersion','A11_LINK_REPORT_V1'),now_at);
  END IF;
  r:=scc.a11_affiliate_admin(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='taskDraft' THEN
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

-- Private report helpers are called only by the existing session-checked SECURITY DEFINER wrappers.
DO $acl$ DECLARE r text; f text; funcs text[]:=ARRAY[
 'scc.a11_report_saved_link(uuid,uuid,jsonb)','scc.a11_link_reports()',
 'scc.a11_saved_products(uuid,uuid,jsonb)','scc.a11_central_admin(uuid,uuid,jsonb)'];
BEGIN
 FOREACH f IN ARRAY funcs LOOP
  EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM PUBLIC';
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM '||quote_ident(r);END IF;
  END LOOP;
 END LOOP;
END $acl$;
ALTER FUNCTION scc.a11_report_saved_link(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a11_link_reports() OWNER TO scc_migration_login;
ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) OWNER TO scc_migration_login;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb),scc.a11_central_admin(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
