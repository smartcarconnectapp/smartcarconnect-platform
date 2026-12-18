-- #138: notify the owner of one saved item without classifying or opening its URL.
BEGIN;
ALTER TABLE scc."SavedProduct" ADD COLUMN "linkIncompleteAt" timestamptz(3);

CREATE FUNCTION scc.c01_clear_saved_link_notice() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD."linkIncompleteAt" IS NOT NULL AND OLD."originalUrl" IS DISTINCT FROM NEW."originalUrl" THEN
   NEW."linkIncompleteAt":=NULL;
   DELETE FROM scc."C01SavedAffiliateLinkDraft" WHERE "savedProductId"=OLD.id;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION scc.c01_clear_saved_link_notice() OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.c01_clear_saved_link_notice() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER c01_clear_saved_link_notice BEFORE UPDATE OF "originalUrl" ON scc."SavedProduct"
FOR EACH ROW EXECUTE FUNCTION scc.c01_clear_saved_link_notice();

CREATE OR REPLACE FUNCTION scc.c01_saved_link_binding(p_subject uuid,p_session uuid,p_payload jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE op text:=p_payload->>'action'; source_url text:=p_payload->>'sourceUrl'; dest text:=p_payload->>'affiliateUrl'; page_offset integer;
 actor uuid; operator_id uuid; token uuid; proof text; passed_at timestamptz;
BEGIN
  IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
     OR NOT EXISTS (SELECT 1 FROM scc."AppUser" u JOIN scc."PlatformOperator" o ON o."userId"=u.id
       WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND o."authorityKind"='OWNER'
         AND o.status='ACTIVE' AND o."revokedAt" IS NULL AND o."activatedAt"<=statement_timestamp())
  THEN RETURN jsonb_build_object('status','denied'); END IF;

  IF op='c01ReportIncomplete' THEN
    IF source_url IS NULL OR coalesce(p_payload->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    THEN RETURN jsonb_build_object('status','invalid'); END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(source_url,138));
    UPDATE scc."SavedProduct" p SET "linkIncompleteAt"=coalesce(p."linkIncompleteAt",statement_timestamp())
    WHERE p.id=(p_payload->>'id')::uuid AND p."originalUrl"=source_url
      AND EXISTS(SELECT 1 FROM scc."AppUser" u WHERE u.id=p."userId" AND u.status='ACTIVE')
      AND NOT EXISTS(SELECT 1 FROM scc."C01SavedAffiliateLinkDraft" d WHERE d."savedProductId"=p.id AND d."testedAt" IS NOT NULL);
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    RETURN jsonb_build_object('status','ready');
  END IF;
  IF op IN ('c01BindingAccess','c01RecordSavedLinkTest','c01BindTestPassed') THEN
    IF source_url IS NULL OR length(source_url)>2048 OR NOT EXISTS(
       SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
       WHERE p."originalUrl"=source_url AND p."linkIncompleteAt" IS NULL)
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
    WHERE p."originalUrl"=source_url AND p."linkIncompleteAt" IS NULL
    ON CONFLICT("savedProductId") DO UPDATE SET "affiliateUrl"=EXCLUDED."affiliateUrl",
        "requestId"=EXCLUDED."requestId","updatedAt"=EXCLUDED."updatedAt";
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict'); END IF;
    UPDATE scc."C01SavedAffiliateLinkDraft" d SET "testedAt"=passed_at
    FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    WHERE p.id=d."savedProductId" AND p."originalUrl"=source_url AND p."linkIncompleteAt" IS NULL AND d."affiliateUrl"=dest;
    RETURN jsonb_build_object('status','ready');
  END IF;
  IF op IS DISTINCT FROM 'c01BindingList' THEN RETURN jsonb_build_object('status','invalid'); END IF;
  page_offset:=CASE WHEN coalesce(p_payload->>'offset','') ~ '^[0-9]{1,5}$' THEN (p_payload->>'offset')::integer ELSE 0 END;
  RETURN (WITH policy AS MATERIALIZED (
    SELECT p.id,p."originalUrl" AS url,d."affiliateUrl" AS affiliate_url,d."testedAt" AS tested_at,p."linkIncompleteAt" IS NOT NULL AS incomplete
    FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId" AND u.status='ACTIVE'
    LEFT JOIN scc."C01SavedAffiliateLinkDraft" d ON d."savedProductId"=p.id
  )
  SELECT jsonb_build_object('status','ready','offset',page_offset,
    'waiting',(SELECT count(*) FROM policy WHERE tested_at IS NULL AND NOT incomplete),
    'reported',(SELECT count(*) FROM policy WHERE incomplete),
    'passed',(SELECT count(*) FROM policy WHERE tested_at IS NOT NULL AND NOT incomplete),
    'rows',coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'sourceUrl',x.url,'affiliateUrl',x.affiliate_url,'testedAt',x.tested_at,'linkIncomplete',x.incomplete)
      ORDER BY (x.tested_at IS NOT NULL),x.incomplete,x.url,x.id) FROM
      (SELECT * FROM policy ORDER BY (tested_at IS NOT NULL),incomplete,url,id OFFSET page_offset LIMIT 50) x),'[]'::jsonb)));
END $$;

CREATE OR REPLACE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb;
BEGIN
 IF p_payload->>'action' IN ('submitPublicListing','autoIntakeGrant','pushClaim','pushFinish') THEN
  RETURN jsonb_build_object('status','invalid');
 END IF;
 IF p_payload->>'action' IN ('click','compareOpen') AND coalesce(scc_auth_private.is_live_session(p_subject,p_session),false)
    AND EXISTS(SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId"
     WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND p."linkIncompleteAt" IS NOT NULL AND p.id::text=lower(p_payload->>'id'))
 THEN RETURN jsonb_build_object('status','conflict'); END IF;
 result:=scc.scc138_saved_products_legacy(p_subject,p_session,p_payload);
 -- Do not label the stored grants as active intake. This metadata permits legacy revocation only.
 IF result->>'status'='ready' AND p_payload->>'action'<>'export' THEN
  result:=result||jsonb_build_object('legacyAutoIntakeConsent',
   CASE WHEN jsonb_typeof(result->'autoIntakeGrantIds')='array'
        THEN jsonb_array_length(result->'autoIntakeGrantIds')>0 ELSE false END);
 END IF;
 IF result->>'status'='ready' AND jsonb_typeof(result->'items')='array' THEN
   result:=jsonb_set(result,'{items}',(SELECT coalesce(jsonb_agg(
     CASE WHEN EXISTS(SELECT 1 FROM scc."SavedProduct" p JOIN scc."AppUser" u ON u.id=p."userId"
     WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND p."linkIncompleteAt" IS NOT NULL AND p.id::text=item->>'id')
       THEN item||'{"linkIncomplete":true,"affiliateAvailable":false,"compareAvailable":false}'::jsonb ELSE item END ORDER BY ord),'[]'::jsonb)
     FROM jsonb_array_elements(result->'items') WITH ORDINALITY AS rows(item,ord)));
 END IF;
 RETURN result;
END $$;

COMMIT;
