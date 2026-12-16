BEGIN;

CREATE TABLE scc."C01SavedAffiliateLinkDraft" (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  "savedProductId" uuid NOT NULL UNIQUE REFERENCES scc."SavedProduct"(id) ON DELETE CASCADE,
  "affiliateUrl" text NOT NULL CHECK (
    length("affiliateUrl") <= 1024
    AND "affiliateUrl" ~ '^https://(s[.]shopee[.]co[.]th|th[.]shp[.]ee)/[A-Za-z0-9_-]{1,200}([?][A-Za-z0-9%=&._~-]{1,700})?$'
  ),
  "requestId" uuid NOT NULL,
  "createdAt" timestamptz(3) NOT NULL DEFAULT date_trunc('milliseconds',statement_timestamp()),
  "updatedAt" timestamptz(3) NOT NULL DEFAULT date_trunc('milliseconds',statement_timestamp())
);
CREATE INDEX "C01SavedAffiliateLinkDraft_requestId_idx" ON scc."C01SavedAffiliateLinkDraft"("requestId");
ALTER TABLE scc."C01SavedAffiliateLinkDraft" ENABLE ROW LEVEL SECURITY;
ALTER TABLE scc."C01SavedAffiliateLinkDraft" FORCE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION scc.c01_saved_url_affiliate_drafts(p_subject uuid,p_session uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; rows jsonb; now_at timestamptz:=statement_timestamp();
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR SHARE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('sourceUrl',p."originalUrl",'affiliateUrl',d."affiliateUrl") ORDER BY p."originalUrl"),'[]'::jsonb)
 INTO rows
 FROM scc."SavedProduct" p
 JOIN scc."C01SavedAffiliateLinkDraft" d ON d."savedProductId"=p.id
 WHERE p."affiliateLinkId" IS NULL;
 RETURN jsonb_build_object('status','ready','drafts',rows);
END $$;

CREATE OR REPLACE FUNCTION scc.c01_save_saved_url_affiliate_draft(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; rid uuid; source_url text; affiliate_url text; dig text; prior scc."AuditEvent"%ROWTYPE; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp()); affected integer; entity_key text;
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
  OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','sourceUrl','affiliateUrl'))
  OR p_payload->>'action' IS DISTINCT FROM 'c01SavedUrlDraft'
  OR EXISTS(SELECT 1 FROM unnest(ARRAY['requestId','sourceUrl','affiliateUrl']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string')
  OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 THEN RETURN jsonb_build_object('status','invalid'); END IF;
 rid:=(p_payload->>'requestId')::uuid; source_url:=p_payload->>'sourceUrl'; affiliate_url:=btrim(p_payload->>'affiliateUrl');
 IF length(source_url) NOT BETWEEN 1 AND 4096
  OR length(affiliate_url) NOT BETWEEN 1 AND 1024
  OR affiliate_url !~ '^https://(s[.]shopee[.]co[.]th|th[.]shp[.]ee)/[A-Za-z0-9_-]{1,200}([?][A-Za-z0-9%=&._~-]{1,700})?$'
  OR NOT EXISTS(SELECT 1 FROM scc."SavedProduct" p WHERE p."originalUrl"=source_url AND p."affiliateLinkId" IS NULL)
 THEN RETURN jsonb_build_object('status','invalid'); END IF;
 entity_key:=encode(sha256(convert_to(source_url,'UTF8')),'hex');
 dig:=encode(sha256(convert_to(jsonb_build_object('sourceUrl',source_url,'affiliateUrl',affiliate_url)::text,'UTF8')),'hex');
 SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
 IF FOUND THEN
  IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op
    OR prior.action IS DISTINCT FROM 'C01_SAVED_URL_AFFILIATE_DRAFT'
    OR prior."entityType" IS DISTINCT FROM 'C01SavedAffiliateLinkDraft'
    OR prior."entityRef" IS DISTINCT FROM entity_key
    OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
  THEN RETURN jsonb_build_object('status','conflict'); END IF;
  RETURN jsonb_build_object('status','ready','saved',true);
 END IF;
 INSERT INTO scc."C01SavedAffiliateLinkDraft"(id,"savedProductId","affiliateUrl","requestId","createdAt","updatedAt")
 SELECT gen_random_uuid(),p.id,affiliate_url,rid,now_at,now_at
 FROM scc."SavedProduct" p
 WHERE p."originalUrl"=source_url AND p."affiliateLinkId" IS NULL
 ON CONFLICT("savedProductId") DO UPDATE SET "affiliateUrl"=EXCLUDED."affiliateUrl","requestId"=EXCLUDED."requestId","updatedAt"=EXCLUDED."updatedAt";
 GET DIAGNOSTICS affected = ROW_COUNT;
 IF affected=0 THEN RETURN jsonb_build_object('status','conflict'); END IF;
 INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
 VALUES(rid,u,op,'C01_SAVED_URL_AFFILIATE_DRAFT','C01SavedAffiliateLinkDraft',entity_key,now_at,rid::text,
  jsonb_build_object('digest',dig,'draftOnly',true,'activationEnabled',false),now_at);
 RETURN jsonb_build_object('status','ready','saved',true);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

REVOKE ALL ON TABLE scc."C01SavedAffiliateLinkDraft" FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION scc.c01_saved_url_affiliate_drafts(uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION scc.c01_save_saved_url_affiliate_draft(uuid,uuid,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION scc.c01_saved_url_affiliate_drafts(uuid,uuid) TO scc_app_login;
GRANT EXECUTE ON FUNCTION scc.c01_save_saved_url_affiliate_draft(uuid,uuid,jsonb) TO scc_app_login;

COMMIT;
