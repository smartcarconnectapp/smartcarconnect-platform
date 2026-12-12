BEGIN;
-- A11: isolated candidate. No activation, release, private bookmark reads or payout writes.
CREATE FUNCTION scc.a11_affiliate_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; op uuid; act text; rid uuid; mid uuid; aid uuid; oid uuid; lid uuid; order_id uuid; line_id uuid;
 at_now timestamptz:=date_trunc('milliseconds',statement_timestamp()); obs timestamptz; d text; src text; ref text; short_url text;
 ord_key text; line_key text; event_key text; order_state text; event_state text; amt numeric(18,2); prior scc."AuditEvent"%ROWTYPE;
 acct scc."AffiliateAccount"%ROWTYPE; off scc."Offer"%ROWTYPE; ev scc."CommissionEvent"%ROWTYPE; ord scc."AffiliateOrder"%ROWTYPE;
 ln scc."AffiliateOrderLine"%ROWTYPE; target text; accounts jsonb; offers jsonb; links jsonb; observations jsonb;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=at_now FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF act IN ('draftAccount','draftLink','retireLink','recordObservation') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid; d:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM 'A11_'||act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM d THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='draftAccount' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','externalAccountRef')) OR jsonb_typeof(p_payload->'externalAccountRef') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    ref:=p_payload->>'externalAccountRef';
    IF ref !~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    INSERT INTO scc."Marketplace"(id,code,name,status,"updatedAt") VALUES(gen_random_uuid(),'SHOPEE_TH','Shopee Thailand','ACTIVE',at_now) ON CONFLICT(code) DO NOTHING;
    SELECT id INTO mid FROM scc."Marketplace" WHERE code='SHOPEE_TH' AND status='ACTIVE' FOR UPDATE;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    INSERT INTO scc."AffiliateAccount"(id,"marketplaceId","externalAccountRef",status,"channelAuthorizationStatus","updatedAt") VALUES(gen_random_uuid(),mid,ref,'DRAFT','UNVERIFIED',at_now) ON CONFLICT("marketplaceId","externalAccountRef") DO NOTHING;
    SELECT id INTO aid FROM scc."AffiliateAccount" WHERE "marketplaceId"=mid AND "externalAccountRef"=ref AND status='DRAFT' AND "channelAuthorizationStatus"='UNVERIFIED';
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    target:=aid::text;
   ELSIF act='retireLink' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId')) OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string' OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    lid:=(p_payload->>'linkId')::uuid;
    UPDATE scc."AffiliateLink" SET status='RETIRED',"updatedAt"=at_now WHERE id=lid AND status IN ('DRAFT','RETIRED');
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    target:=lid::text;
   ELSE
    IF jsonb_typeof(p_payload->'accountId') IS DISTINCT FROM 'string' OR (p_payload->>'accountId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    aid:=(p_payload->>'accountId')::uuid;
    SELECT a.* INTO acct FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE a.id=aid AND a.status='DRAFT' AND m.code='SHOPEE_TH' AND m.status='ACTIVE' FOR UPDATE OF a;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    mid:=acct."marketplaceId";
    IF act='draftLink' THEN
     IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','offerId','providerUrl','confirmed')) OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
      OR jsonb_typeof(p_payload->'offerId') IS DISTINCT FROM 'string' OR (p_payload->>'offerId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR jsonb_typeof(p_payload->'providerUrl') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
     oid:=(p_payload->>'offerId')::uuid;short_url:=p_payload->>'providerUrl';
     IF short_url !~ '^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     SELECT o.* INTO off FROM scc."Offer" o JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId" JOIN scc."Product" p ON p.id=o."productId"
      WHERE o.id=oid AND o."marketplaceId"=mid AND o.availability='AVAILABLE' AND s.status='ACTIVE' AND p.status IN ('DRAFT','ACTIVE')
      AND o.url=p."curationListingUrl" AND o.url=('https://shopee.co.th/product/'||s."externalSellerId"||'/'||o."externalItemId")
      AND o."observedAt" BETWEEN at_now-interval '7 days' AND at_now AND nullif(btrim(o."externalVariantKey"),'') IS NOT NULL
      AND EXISTS(SELECT 1 FROM scc."CatalogReview" r JOIN scc."EvidenceSource" e ON e.id=r."evidenceId" WHERE r."offerId"=o.id AND r.state='APPROVED' AND e."reviewStatus"='VERIFIED' AND e."observedAt" BETWEEN at_now-interval '7 days' AND at_now AND r."targetDigest"=scc.a10_offer_digest(p.id,p."curationRevision",s.id,o."externalItemId",o."externalVariantKey",o.url,o."observedAt"))
      AND EXISTS(SELECT 1 FROM scc."SellerEvidence" se JOIN scc."EvidenceSource" e ON e.id=se."evidenceId" JOIN scc."CatalogReview" r ON r."sellerId"=s.id AND r."evidenceId"=e.id WHERE se."sellerId"=s.id AND se.status='VERIFIED' AND e."reviewStatus"='VERIFIED' AND r.state='APPROVED' AND e."observedAt" BETWEEN at_now-interval '7 days' AND at_now) FOR UPDATE OF o;
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
     SELECT id INTO lid FROM scc."AffiliateLink" WHERE "accountId"=aid AND "offerId"=oid AND status='DRAFT' AND "shortUrl"=short_url;
     IF NOT FOUND THEN
      IF EXISTS(SELECT 1 FROM scc."AffiliateLink" WHERE "accountId"=aid AND status<>'RETIRED' AND ("offerId"=oid OR "shortUrl"=short_url)) THEN RETURN jsonb_build_object('status','conflict');END IF;
      INSERT INTO scc."AffiliateLink"(id,"accountId","marketplaceId","offerId","shortUrl","opaqueTrackingCode",status,"updatedAt") VALUES(gen_random_uuid(),aid,mid,oid,short_url,gen_random_uuid()::text,'DRAFT',at_now) RETURNING id INTO lid;
     END IF;
     target:=lid::text;
    ELSE
     -- Normalized evidence intake only, not a Shopee CSV mapping. Never infer revenue from clicks.
     IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','accountId','reportRef','orderKey','lineKey','eventKey','orderStatus','commissionStatus','amount','occurredAt','confirmed'))
      OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
      OR EXISTS(SELECT 1 FROM unnest(ARRAY['reportRef','orderKey','lineKey','eventKey','orderStatus','commissionStatus','amount','occurredAt']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
     src:=p_payload->>'reportRef';ord_key:=p_payload->>'orderKey';line_key:=p_payload->>'lineKey';event_key:=p_payload->>'eventKey';order_state:=p_payload->>'orderStatus';event_state:=p_payload->>'commissionStatus';
     IF EXISTS(SELECT 1 FROM unnest(ARRAY[src,ord_key,line_key,event_key,order_state]) x WHERE x !~ '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,119}$')
      OR event_state NOT IN ('ESTIMATED','PENDING','APPROVED','REVERSED') OR (p_payload->>'amount') !~ '^(0|[1-9][0-9]{0,15})\.[0-9]{2}$'
      OR (p_payload->>'occurredAt') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,3})?(Z|[+-][0-9]{2}:[0-9]{2})$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     amt:=(p_payload->>'amount')::numeric;obs:=(p_payload->>'occurredAt')::timestamptz;
     IF obs>at_now THEN RETURN jsonb_build_object('status','invalid');END IF;
     SELECT * INTO ev FROM scc."CommissionEvent" WHERE "accountId"=aid AND "providerEventKey"=event_key;
     IF FOUND THEN
      IF ev.status::text<>event_state OR ev.amount<>amt OR ev.currency<>'THB' OR ev."occurredAt"<>obs OR NOT EXISTS(SELECT 1 FROM scc."AffiliateOrderLine" l JOIN scc."AffiliateOrder" o ON o.id=l."orderId" WHERE l.id=ev."orderLineId" AND l."accountId"=aid AND l."externalLineId"=line_key AND o."accountId"=aid AND o."externalOrderId"=ord_key)
       OR NOT EXISTS(SELECT 1 FROM scc."AuditEvent" a WHERE a.action='A11_recordObservation' AND a."entityRef"=ev.id::text AND a."safeMetadata"->>'reportRef'=src AND a."safeMetadata"->>'orderStatus'=order_state) THEN RETURN jsonb_build_object('status','conflict');END IF;
      target:=ev.id::text;
     ELSE
      SELECT * INTO ord FROM scc."AffiliateOrder" WHERE "accountId"=aid AND "externalOrderId"=ord_key FOR UPDATE;
      IF NOT FOUND THEN
       INSERT INTO scc."AffiliateOrder"(id,"accountId","marketplaceId","externalOrderId",status,"observedAt","updatedAt") VALUES(gen_random_uuid(),aid,mid,ord_key,order_state,obs,at_now) RETURNING id INTO order_id;
      ELSE
       order_id:=ord.id;
       IF ord."marketplaceId"<>mid OR (ord."observedAt"=obs AND ord.status<>order_state) THEN RETURN jsonb_build_object('status','conflict');END IF;
       IF obs>ord."observedAt" THEN UPDATE scc."AffiliateOrder" SET status=order_state,"observedAt"=obs,"updatedAt"=at_now WHERE id=order_id;END IF;
      END IF;
      SELECT * INTO ln FROM scc."AffiliateOrderLine" WHERE "orderId"=order_id AND "externalLineId"=line_key FOR UPDATE;
      IF NOT FOUND THEN
       INSERT INTO scc."AffiliateOrderLine"(id,"orderId","accountId","marketplaceId","externalLineId",currency,"updatedAt") VALUES(gen_random_uuid(),order_id,aid,mid,line_key,'THB',at_now) RETURNING id INTO line_id;
      ELSE
       IF ln."accountId"<>aid OR ln."marketplaceId"<>mid OR ln.currency<>'THB' THEN RAISE EXCEPTION 'line boundary' USING ERRCODE='23505';END IF;
       line_id:=ln.id;
      END IF;
      INSERT INTO scc."CommissionEvent"(id,"orderLineId","accountId","providerEventKey",status,amount,currency,"occurredAt","updatedAt") VALUES(gen_random_uuid(),line_id,aid,event_key,event_state::scc."CommissionStatus",amt,'THB',obs,at_now) RETURNING id INTO lid;
      target:=lid::text;
     END IF;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
    VALUES(rid,u,op,'A11_'||act,'Affiliate',target,at_now,rid::text,jsonb_strip_nulls(jsonb_build_object('digest',d,'reportRef',src,'orderStatus',order_state)),at_now);
  END IF;
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO accounts FROM (SELECT a.id,a."externalAccountRef",a.status,a."channelAuthorizationStatus" FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId" WHERE m.code='SHOPEE_TH' ORDER BY a."createdAt" DESC LIMIT 200) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO offers FROM (SELECT o.id,p.title,s."displayName" seller,o."externalVariantKey" variant,o.url,o.availability FROM scc."Offer" o JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Product" p ON p.id=o."productId" JOIN scc."Marketplace" m ON m.id=o."marketplaceId" WHERE m.code='SHOPEE_TH' AND o.availability='AVAILABLE' AND s.status='ACTIVE' ORDER BY o."observedAt" DESC LIMIT 200) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO links FROM (SELECT l.id,l."accountId",l."offerId",l."shortUrl",l.status,p.title,s."displayName" seller,o."externalVariantKey" variant,o.url "originalUrl" FROM scc."AffiliateLink" l JOIN scc."Offer" o ON o.id=l."offerId" JOIN scc."Product" p ON p.id=o."productId" JOIN scc."Seller" s ON s.id=o."sellerId" JOIN scc."Marketplace" m ON m.id=l."marketplaceId" WHERE m.code='SHOPEE_TH' ORDER BY l."createdAt" DESC LIMIT 200) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) INTO observations FROM (SELECT e.id,e."accountId",o."externalOrderId" "orderKey",l."externalLineId" "lineKey",e."providerEventKey" "eventKey",e.status,e.amount::text amount,e.currency,e."occurredAt" FROM scc."CommissionEvent" e JOIN scc."AffiliateOrderLine" l ON l.id=e."orderLineId" JOIN scc."AffiliateOrder" o ON o.id=l."orderId" JOIN scc."Marketplace" m ON m.id=o."marketplaceId" WHERE m.code='SHOPEE_TH' ORDER BY e."occurredAt" DESC,e.id LIMIT 200) x;
 RETURN jsonb_build_object('status','ready','accounts',accounts,'offers',offers,'links',links,'observations',observations,'activationEnabled',false,'payoutEnabled',false);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
 WHEN invalid_datetime_format OR datetime_field_overflow OR invalid_text_representation OR numeric_value_out_of_range THEN RETURN jsonb_build_object('status','invalid');
END $fn$;
REVOKE ALL ON FUNCTION scc.a11_affiliate_admin(uuid,uuid,jsonb) FROM PUBLIC;
DO $acl$ DECLARE r text;BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON FUNCTION scc.a11_affiliate_admin(uuid,uuid,jsonb) FROM %I',r);END IF;
END LOOP;END $acl$;
GRANT EXECUTE ON FUNCTION scc.a11_affiliate_admin(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
