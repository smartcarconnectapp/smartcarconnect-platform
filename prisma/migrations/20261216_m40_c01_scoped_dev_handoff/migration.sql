BEGIN;

-- Extract the existing evidence qualification from service-wide release selection.
CREATE FUNCTION scc.a11_qualified_accounts() RETURNS SETOF scc."AffiliateAccount"
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH eligible AS (
 SELECT a.* FROM scc."AffiliateAccount" a JOIN scc."Marketplace" m ON m.id=a."marketplaceId"
 JOIN scc."EvidenceSource" e ON e.id=a."authorizationEvidenceId"
 WHERE m.code='SHOPEE_TH' AND m.status='ACTIVE'
 AND a.status='ACTIVE' AND a."channelAuthorizationStatus"='VERIFIED' AND a."channelRef" IS NOT NULL
 AND a."authorizationPolicyVersion" IS NOT NULL AND a."authorizationExpiresAt">statement_timestamp()
 AND e."reviewStatus"='VERIFIED' AND e."observedAt"<=statement_timestamp()
 ) SELECT * FROM eligible WHERE (SELECT count(*) FROM eligible)=1
$$;

CREATE FUNCTION scc.a11_qualified_links(p_account uuid) RETURNS TABLE(seller text,item text,variant text,link_url text,offer_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT s."externalSellerId",o."externalItemId",o."externalVariantKey",l."shortUrl",o.id
 FROM scc.a11_qualified_accounts() a JOIN scc."AffiliateLink" l ON l."accountId"=a.id AND l."marketplaceId"=a."marketplaceId"
 JOIN scc."Offer" o ON o.id=l."offerId" AND o."marketplaceId"=a."marketplaceId"
 JOIN scc."Seller" s ON s.id=o."sellerId" AND s."marketplaceId"=o."marketplaceId"
 JOIN scc."EvidenceSource" e ON e.id=l."linkEvidenceId"
 WHERE a.id=p_account AND l.status='ACTIVE' AND l."channelRef"=a."channelRef"
 AND l."linkPolicyVersion"=a."authorizationPolicyVersion" AND l."linkExpiresAt">statement_timestamp()
 AND e."reviewStatus"='VERIFIED' AND e.reference=l."shortUrl" AND e."observedAt"<=statement_timestamp()
 AND l."shortUrl"~'^https://(s\.shopee\.co\.th|th\.shp\.ee)/[A-Za-z0-9_-]{1,200}$'
 AND scc.a11_offer_reviewed(o.id)
 AND NOT EXISTS(SELECT 1 FROM scc."AffiliateLink" x WHERE x."accountId"=a.id AND x."offerId"=o.id AND x.status<>'RETIRED' AND x.id<>l.id AND (x."channelRef" IS NULL OR x."channelRef"=a."channelRef"))
$$;

CREATE OR REPLACE FUNCTION scc.a11_policy_account() RETURNS SETOF scc."AffiliateAccount"
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT * FROM scc.a11_qualified_accounts() WHERE scc.a11_release_current('A11_PRIVATE_MATCHING')
$$;

CREATE OR REPLACE FUNCTION scc.a11_eligible_links() RETURNS TABLE(seller text,item text,variant text,link_url text,offer_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT e.* FROM scc.a11_policy_account() a CROSS JOIN LATERAL scc.a11_qualified_links(a.id) e
 WHERE scc.a11_release_current('A11_AFFILIATE_HANDOFF')
$$;

-- A scoped DEV handoff is a short-lived release for one Owner's exact bookmark and link.
-- No records are seeded; provider/account/link evidence remains mandatory.
CREATE FUNCTION scc.c01_scoped_dev_link(p_id uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN count(*)=1 THEN min(e.link_url) END
 FROM scc."SavedProduct" p
 JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
 JOIN scc."PlatformOperator" op ON op."userId"=u.id AND op.status='ACTIVE'
   AND op."authorityKind"='OWNER' AND op."revokedAt" IS NULL
 JOIN scc."AffiliateLink" l ON l.id=p."affiliateLinkId" AND l.status='ACTIVE'
 JOIN scc.a11_qualified_accounts() a ON a.id=l."accountId"
 JOIN LATERAL scc.a11_qualified_links(a.id) e ON e.offer_id=l."offerId" AND e.link_url=l."shortUrl" AND e.variant='SINGLE_VERIFIED'
 JOIN LATERAL (
   SELECT f.* FROM scc."FeatureRelease" f
   WHERE f.environment='DEV' AND f."featureKey"='C01_DEV_OWNER_HANDOFF:'||p.id::text||':'||l.id::text
   ORDER BY f.version DESC LIMIT 1
 ) f ON f."changedById"=op.id AND f.state='ACTIVE' AND f."rolloutPercent"=100
   AND f."startsAt"<=statement_timestamp() AND f."endsAt">statement_timestamp()
   AND f."endsAt"<=f."startsAt"+interval '24 hours'
 WHERE p.id=p_id AND p."matchMarketplace" IS NULL
   AND scc.c01_public_listing_link(p."originalUrl")=l.id
   AND NOT scc.a11_release_current('A11_PRIVATE_MATCHING')
   AND NOT scc.a11_release_current('A11_AFFILIATE_HANDOFF')
$$;

CREATE OR REPLACE FUNCTION scc.a11_effective_saved(p_id uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(CASE WHEN count(*)=1 THEN min(e.link_url) END,scc.c01_scoped_dev_link(p_id))
 FROM scc.a11_policy_account() a
 JOIN scc."SavedProduct" p ON p.id=p_id
 JOIN scc.a11_eligible_links() e ON (
   (p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion"
     AND p."matchExpiresAt">statement_timestamp()
     AND (e.seller,e.item,e.variant)=(p."matchSellerId",p."matchItemId",p."matchVariantId"))
   OR
   (p."matchMarketplace" IS NULL AND e.variant='SINGLE_VERIFIED'
     AND EXISTS (
       SELECT 1 FROM scc."AffiliateLink" l
       WHERE l.id=p."affiliateLinkId" AND l."accountId"=a.id AND l.status='ACTIVE'
         AND l."offerId"=e.offer_id AND l."shortUrl"=e.link_url
     )
     AND NOT EXISTS (
       SELECT 1 FROM scc."Offer" candidate
       JOIN scc."Offer" mapped ON mapped.id=e.offer_id
       WHERE candidate."marketplaceId"=mapped."marketplaceId" AND candidate."sellerId"=mapped."sellerId"
         AND candidate."externalItemId"=mapped."externalItemId" AND candidate."externalVariantKey"<>'SINGLE_VERIFIED'
     ))
 )
$$;

CREATE OR REPLACE FUNCTION scc.a11_report_saved_link(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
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
 IF link_count=0 AND scc.c01_scoped_dev_link(pid)=effective_url THEN
  lid:=saved."affiliateLinkId";link_count:=1;
 END IF;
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
END $$;

DO $acl$ DECLARE r text; f text; BEGIN
 FOREACH f IN ARRAY ARRAY['scc.a11_qualified_accounts()','scc.a11_qualified_links(uuid)','scc.c01_scoped_dev_link(uuid)'] LOOP
  EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM PUBLIC';
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM '||quote_ident(r);END IF;
  END LOOP;
  EXECUTE 'ALTER FUNCTION '||f||' OWNER TO scc_migration_login';
 END LOOP;
END $acl$;
COMMIT;
