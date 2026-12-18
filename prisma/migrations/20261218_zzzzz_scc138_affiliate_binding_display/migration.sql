-- #138: display tested-and-saved binding separately from purchase routing.
BEGIN;
ALTER TABLE scc."C01SavedAffiliateLinkDraft" ADD COLUMN "testedSourceDigest" text;

-- Historical rows can be carried forward only if the bookmark has not changed since the saved proof.
UPDATE scc."C01SavedAffiliateLinkDraft" d
SET "testedSourceDigest"=encode(sha256(convert_to(p."originalUrl",'UTF8')),'hex')
FROM scc."SavedProduct" p
JOIN scc."AuditEvent" e ON e.action='C01_SAVED_LINK_TEST'
WHERE d."savedProductId"=p.id AND e.id=d."requestId"
 AND e."occurredAt"=d."testedAt" AND p."updatedAt"<=d."updatedAt" AND p."linkIncompleteAt" IS NULL;

CREATE OR REPLACE FUNCTION scc.c01_reset_saved_link_test() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF OLD."affiliateUrl" IS DISTINCT FROM NEW."affiliateUrl" THEN NEW."testedAt":=NULL; END IF;
 IF NEW."testedAt" IS NULL THEN NEW."testedSourceDigest":=NULL;
 ELSIF NEW."testedAt" IS DISTINCT FROM OLD."testedAt" THEN
   SELECT encode(sha256(convert_to(p."originalUrl",'UTF8')),'hex') INTO NEW."testedSourceDigest"
     FROM scc."SavedProduct" p WHERE p.id=NEW."savedProductId";
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER c01_reset_saved_link_test ON scc."C01SavedAffiliateLinkDraft";
CREATE TRIGGER c01_reset_saved_link_test BEFORE UPDATE OF "affiliateUrl","testedAt" ON scc."C01SavedAffiliateLinkDraft"
FOR EACH ROW EXECUTE FUNCTION scc.c01_reset_saved_link_test();

CREATE OR REPLACE FUNCTION scc.c01_clear_saved_link_notice() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD."originalUrl" IS DISTINCT FROM NEW."originalUrl" THEN
   NEW."linkIncompleteAt":=NULL;
   IF OLD."linkIncompleteAt" IS NOT NULL THEN
     DELETE FROM scc."C01SavedAffiliateLinkDraft" WHERE "savedProductId"=OLD.id;
   ELSE
     UPDATE scc."C01SavedAffiliateLinkDraft" SET "testedAt"=NULL
       WHERE "savedProductId"=OLD.id AND "testedAt" IS NOT NULL;
   END IF;
 END IF;
 RETURN NEW;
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
       THEN item||'{"linkIncomplete":true,"affiliateAvailable":false,"compareAvailable":false}'::jsonb
       WHEN p_payload->>'action'<>'export' AND EXISTS(
         SELECT 1 FROM scc."SavedProduct" p
         JOIN scc."AppUser" u ON u.id=p."userId"
         JOIN scc."C01SavedAffiliateLinkDraft" d ON d."savedProductId"=p.id
         WHERE u."authSubject"=p_subject AND u.status='ACTIVE' AND p.id::text=item->>'id'
           AND p."linkIncompleteAt" IS NULL AND d."testedAt" IS NOT NULL
           AND d."testedSourceDigest"=encode(sha256(convert_to(p."originalUrl",'UTF8')),'hex'))
       THEN item||'{"affiliateBound":true}'::jsonb ELSE item END ORDER BY ord),'[]'::jsonb)
     FROM jsonb_array_elements(result->'items') WITH ORDINALITY AS rows(item,ord)));
 END IF;
 RETURN result;
END $$;

COMMIT;
