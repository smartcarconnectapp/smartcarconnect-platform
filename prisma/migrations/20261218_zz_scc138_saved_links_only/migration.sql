-- SCC #138: retire standalone public intake; retain bookmarks, consent history,
-- original reorder and centrally managed drafts for an actual saved listing.
-- No table, data rewrite, provider call, or affiliate release.
BEGIN;
SET LOCAL search_path=pg_catalog;

-- Retain prior grants as records, but stop auto intake already authorized in the past.
CREATE OR REPLACE FUNCTION scc.pa02_auto_intake_active(p_user uuid,p_at timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$ SELECT false $$;

ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) RENAME TO scc138_saved_products_legacy;
ALTER FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) RENAME TO scc138_central_admin_legacy;
ALTER FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb) RENAME TO scc138_catalog_offers_legacy;

CREATE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb;
BEGIN
 IF p_payload->>'action' IN ('submitPublicListing','autoIntakeGrant','pushClaim','pushFinish') THEN
  RETURN jsonb_build_object('status','invalid');
 END IF;
 result:=scc.scc138_saved_products_legacy(p_subject,p_session,p_payload);
 -- Do not label the stored grants as active intake. This metadata permits legacy revocation only.
 IF result->>'status'='ready' AND p_payload->>'action'<>'export' THEN
  result:=result||jsonb_build_object('legacyAutoIntakeConsent',
   CASE WHEN jsonb_typeof(result->'autoIntakeGrantIds')='array'
        THEN jsonb_array_length(result->'autoIntakeGrantIds')>0 ELSE false END);
 END IF;
 RETURN result;
END $$;

CREATE FUNCTION scc.a10_catalog_offers(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF p_payload->>'action'='review' THEN RETURN jsonb_build_object('status','invalid');END IF;
 RETURN scc.scc138_catalog_offers_legacy(p_subject,p_session,p_payload);
END $$;

CREATE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb; parts text[]; source_url text; affiliate_url text; bindings jsonb;
BEGIN
 IF p_payload->>'action' IN ('publicListing','taskDraft') THEN
  RETURN jsonb_build_object('status','invalid');
 END IF;
 IF p_payload->>'action'='c01SavedListingDraft' THEN
  -- Repeat the Owner/session gate before checking whether a bookmark exists.
  IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
   OR NOT EXISTS(SELECT 1 FROM scc."AppUser" u JOIN scc."PlatformOperator" o ON o."userId"=u.id
    WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND o."authorityKind"='OWNER'
     AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=statement_timestamp())
  THEN RETURN jsonb_build_object('status','denied'); END IF;
  IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) AS keys(k)
             WHERE k NOT IN ('action','requestId','accountId','sourceUrl','affiliateUrl','confirmed'))
   OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','accountId','sourceUrl','affiliateUrl']) AS attrs(k)
             WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  THEN RETURN jsonb_build_object('status','invalid'); END IF;
  source_url:=p_payload->>'sourceUrl';
  affiliate_url:=btrim(p_payload->>'affiliateUrl');
  parts:=regexp_match(source_url,'^https://(www[.])?shopee[.]co[.]th/product/([1-9][0-9]{0,29})/([1-9][0-9]{0,29})/?$');
  IF parts IS NULL OR affiliate_url !~ '^https://(s[.]shopee[.]co[.]th|th[.]shp[.]ee)/[A-Za-z0-9_-]{1,200}$'
  THEN RETURN jsonb_build_object('status','invalid'); END IF;
  IF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" p WHERE p."originalUrl"=source_url)
  THEN RETURN jsonb_build_object('status','conflict'); END IF;

  -- Reuse the audited same-product draft writer, with source-derived identity only.
  -- Seller/Offer rows are internal marketplace identities, not SCC stores/listings.
  -- The existing writer rechecks Owner/session and the account and does not activate a link.
  BEGIN
   result:=scc.scc138_central_admin_legacy(p_subject,p_session,jsonb_build_object(
    'action','publicListing','requestId',p_payload->'requestId','accountId',p_payload->'accountId',
    'sellerId',parts[2],'itemId',parts[3],'variantId','SINGLE_VERIFIED',
    'publicTitle','สินค้า Shopee #'||parts[3]||' (ยังไม่ระบุชื่อ)',
    'sellerName','ร้าน Shopee #'||parts[2]||' (ยังไม่ระบุชื่อ)',
    'providerUrl',affiliate_url,'confirmed',true));
   -- A central draft can exist without a unique persisted association. Do not
   -- report success (or leave a new draft behind) unless it actually bound.
   IF result->>'status'='ready' AND NOT EXISTS(
    SELECT 1 FROM scc."SavedProduct" p JOIN scc."AffiliateLink" l ON l.id=p."affiliateLinkId"
    WHERE p."originalUrl"=source_url AND l."shortUrl"=affiliate_url
      AND l.id=scc.c01_public_listing_link(source_url)
   ) THEN RAISE EXCEPTION 'saved affiliate binding did not become unique' USING ERRCODE='P0138'; END IF;
  EXCEPTION WHEN SQLSTATE 'P0138' THEN
   RETURN jsonb_build_object('status','conflict');
  END;
 ELSE
  result:=scc.scc138_central_admin_legacy(p_subject,p_session,p_payload);
 END IF;
 -- Owner-only response: a per-link state, never bookmark/member IDs or counts.
 -- Use the indexed stored binding and the same eligibility check as Buy Again.
 IF result->>'status'='ready' AND jsonb_typeof(result->'links')='array'
  AND p_payload->>'action' NOT IN ('pushStatus','pushRegister','pushRevoke','pushRetry','pushOwnerFinish')
 THEN
  SELECT coalesce(jsonb_agg(j.link||jsonb_build_object('savedBindingState',
   CASE WHEN EXISTS(
    SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    WHERE p."affiliateLinkId"=(j.link->>'id')::uuid
      AND scc.a11_effective_saved(p.id)=j.link->>'shortUrl'
   ) THEN 'LINKED_READY' WHEN EXISTS(
    SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    WHERE p."affiliateLinkId"=(j.link->>'id')::uuid
   ) THEN 'LINKED_PENDING' ELSE 'UNLINKED' END) ORDER BY j.ord),'[]'::jsonb)
   INTO bindings FROM jsonb_array_elements(result->'links') WITH ORDINALITY j(link,ord);
  result:=jsonb_set(result,'{links}',bindings);
 END IF;
 -- Keep the account eligibility and bookmark-based queue used by the Affiliate workbench.
 RETURN result-'publicTasks'-'publicMissingCount'-'tasks'-'missingCount';
END $$;

ALTER FUNCTION scc.a11_saved_products(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a11_central_admin(uuid,uuid,jsonb) OWNER TO scc_migration_login;
ALTER FUNCTION scc.a10_catalog_offers(uuid,uuid,jsonb) OWNER TO scc_migration_login;

DO $acl$
DECLARE f text; r text;
BEGIN
 FOREACH f IN ARRAY ARRAY[
 'scc.scc138_saved_products_legacy(uuid,uuid,jsonb)','scc.scc138_central_admin_legacy(uuid,uuid,jsonb)',
 'scc.scc138_catalog_offers_legacy(uuid,uuid,jsonb)','scc.a11_saved_products(uuid,uuid,jsonb)',
 'scc.a11_central_admin(uuid,uuid,jsonb)','scc.a10_catalog_offers(uuid,uuid,jsonb)'] LOOP
  EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM PUBLIC';
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime','scc_app_login'] LOOP
   IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r)
   THEN EXECUTE 'REVOKE ALL ON FUNCTION '||f||' FROM '||quote_ident(r); END IF;
  END LOOP;
 END LOOP;
END $acl$;
GRANT EXECUTE ON FUNCTION scc.a11_saved_products(uuid,uuid,jsonb),scc.a11_central_admin(uuid,uuid,jsonb),
 scc.a10_catalog_offers(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
