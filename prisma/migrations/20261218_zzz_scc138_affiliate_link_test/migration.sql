-- #138 follow-up: verified bookmark URL association, separate from Affiliate routing eligibility.
BEGIN;
ALTER TABLE scc."C01SavedAffiliateLinkDraft" ADD COLUMN "testedAt" timestamptz(3);

CREATE FUNCTION scc.c01_reset_saved_link_test() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  IF OLD."affiliateUrl" IS DISTINCT FROM NEW."affiliateUrl" THEN NEW."testedAt":=NULL; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER c01_reset_saved_link_test BEFORE UPDATE OF "affiliateUrl" ON scc."C01SavedAffiliateLinkDraft"
FOR EACH ROW EXECUTE FUNCTION scc.c01_reset_saved_link_test();

CREATE FUNCTION scc.c01_saved_link_binding(p_subject uuid,p_session uuid,p_payload jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE op text:=p_payload->>'action'; source_url text:=p_payload->>'sourceUrl'; dest text:=p_payload->>'affiliateUrl'; page_offset integer;
 actor uuid; operator_id uuid; token uuid; proof text; passed_at timestamptz;
BEGIN
  IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
     OR NOT EXISTS (SELECT 1 FROM scc."AppUser" u JOIN scc."PlatformOperator" o ON o."userId"=u.id
       WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND o."authorityKind"='OWNER'
         AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=statement_timestamp())
  THEN RETURN jsonb_build_object('status','denied'); END IF;

  IF op IN ('c01BindingAccess','c01RecordSavedLinkTest','c01BindTestPassed') THEN
    IF source_url IS NULL OR length(source_url)>2048 OR NOT EXISTS(
       SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
       WHERE p."originalUrl"=source_url)
    THEN RETURN jsonb_build_object('status','invalid'); END IF;
    IF op='c01BindingAccess' THEN RETURN jsonb_build_object('status','ready'); END IF;
    IF dest IS NULL OR length(dest)>930 OR dest !~ '^https://(s[.]shopee[.]co[.]th|th[.]shp[.]ee)/[A-Za-z0-9_-]{1,200}([?][A-Za-z0-9%=&._~-]+)?$'
       OR coalesce(p_payload->>'requestId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    THEN RETURN jsonb_build_object('status','invalid'); END IF;
    token:=(p_payload->>'requestId')::uuid;
    SELECT u.id,o.id INTO actor,operator_id FROM scc."AppUser" u JOIN scc."PlatformOperator" o ON o."userId"=u.id
      WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND o."authorityKind"='OWNER'
       AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=statement_timestamp()
      ORDER BY o.id LIMIT 1;
    IF actor IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
    proof:=encode(sha256(convert_to(jsonb_build_array(p_session,source_url,dest)::text,'UTF8')),'hex');
    IF op='c01RecordSavedLinkTest' THEN
      INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
      VALUES(token,actor,operator_id,'C01_SAVED_LINK_TEST','SavedProduct',proof,date_trunc('milliseconds',statement_timestamp()),token::text,'{}',statement_timestamp())
      ON CONFLICT(id) DO NOTHING;
    END IF;
    SELECT "occurredAt" INTO passed_at FROM scc."AuditEvent"
      WHERE id=token AND "actorId"=actor AND "platformOperatorId"=operator_id AND action='C01_SAVED_LINK_TEST'
        AND "entityRef"=proof AND "occurredAt">statement_timestamp()-interval '10 minutes'
        AND "occurredAt"<=statement_timestamp();
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    IF op='c01RecordSavedLinkTest' THEN RETURN jsonb_build_object('status','ready'); END IF;
    -- Save is a second operation. The exact session, source and URL must match the successful test.
    -- The test itself does not save a URL or change affiliate routing.
    PERFORM pg_advisory_xact_lock(hashtextextended(source_url,138));
    INSERT INTO scc."C01SavedAffiliateLinkDraft"("savedProductId","affiliateUrl","requestId","updatedAt")
    SELECT p.id,dest,(p_payload->>'requestId')::uuid,statement_timestamp()
    FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    WHERE p."originalUrl"=source_url
    ON CONFLICT("savedProductId") DO UPDATE SET "affiliateUrl"=EXCLUDED."affiliateUrl",
        "requestId"=EXCLUDED."requestId","updatedAt"=EXCLUDED."updatedAt";
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."C01SavedAffiliateLinkDraft" d SET "testedAt"=passed_at
    FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    WHERE p.id=d."savedProductId" AND p."originalUrl"=source_url AND d."affiliateUrl"=dest;
    RETURN jsonb_build_object('status','ready');
  END IF;
  IF op IS DISTINCT FROM 'c01BindingList' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  page_offset:=CASE WHEN coalesce(p_payload->>'offset','') ~ '^[0-9]{1,5}$' THEN (p_payload->>'offset')::integer ELSE 0 END;
  RETURN (WITH policy AS MATERIALIZED (
    SELECT p."originalUrl" AS url,d."affiliateUrl" AS affiliate_url,d."testedAt" AS tested_at
    FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    LEFT JOIN scc."C01SavedAffiliateLinkDraft" d ON d."savedProductId"=p.id
  ), entries AS MATERIALIZED (
    SELECT DISTINCT ON (url) url,affiliate_url,tested_at
    FROM policy ORDER BY url,tested_at DESC NULLS LAST,affiliate_url NULLS LAST
  )
  SELECT jsonb_build_object('status','ready','offset',page_offset,
    'waiting',(SELECT count(*) FROM entries WHERE tested_at IS NULL),
    'passed',(SELECT count(*) FROM entries WHERE tested_at IS NOT NULL),
    'rows',coalesce((SELECT jsonb_agg(jsonb_build_object('sourceUrl',x.url,'affiliateUrl',x.affiliate_url,'testedAt',x.tested_at)
      ORDER BY (x.tested_at IS NOT NULL),x.url) FROM
      (SELECT * FROM entries ORDER BY (tested_at IS NOT NULL),url OFFSET page_offset LIMIT 50) x),'[]'::jsonb)));
END $$;

ALTER FUNCTION scc.c01_reset_saved_link_test() OWNER TO scc_migration_login;
ALTER FUNCTION scc.c01_saved_link_binding(uuid,uuid,jsonb) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.c01_reset_saved_link_test() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION scc.c01_saved_link_binding(uuid,uuid,jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION scc.c01_saved_link_binding(uuid,uuid,jsonb) TO scc_app_login;
COMMIT;
