-- Buyer-reported history, scoped to a live session. No matching or payouts.
BEGIN;
CREATE OR REPLACE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb; member_id uuid; cursor_id uuid; cursor_time timestamptz;
BEGIN
 IF p_payload->>'action'='purchaseHistory' THEN
   IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN
     RETURN '{"status":"denied"}'::jsonb;
   END IF;
   SELECT id INTO member_id FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE';
   IF NOT FOUND THEN RETURN '{"status":"denied"}'::jsonb; END IF;
   IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
      OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','before'))
      OR (p_payload?'before' AND (jsonb_typeof(p_payload->'before') IS DISTINCT FROM 'string'
         OR (p_payload->>'before') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
   THEN RETURN '{"status":"invalid"}'::jsonb; END IF;
   IF p_payload?'before' THEN
     cursor_id:=(p_payload->>'before')::uuid;
     SELECT e."occurredAt" INTO cursor_time FROM scc."SavedProductEvent" e
     JOIN scc."SavedProduct" p ON p.id=e."savedProductId"
     WHERE p."userId"=member_id AND e.kind='PURCHASE_CONFIRMED' AND e.id=cursor_id;
     IF NOT FOUND THEN RETURN '{"status":"conflict"}'::jsonb; END IF;
   END IF;
   -- A purchase reported by the member is not a verified order or eligible balance.
   WITH reports AS NOT MATERIALIZED (
     SELECT e.id,e."occurredAt" AS reported_at,p.title
     FROM scc."SavedProduct" p JOIN scc."SavedProductEvent" e ON e."savedProductId"=p.id
     WHERE p."userId"=member_id AND e.kind='PURCHASE_CONFIRMED'
   ), batch AS (
     SELECT * FROM reports WHERE cursor_id IS NULL OR (reported_at,id)<(cursor_time,cursor_id)
     ORDER BY reported_at DESC,id DESC LIMIT 26
   ), page AS (
     SELECT * FROM batch ORDER BY reported_at DESC,id DESC LIMIT 25
   )
   SELECT jsonb_build_object('status','ready','items','[]'::jsonb,'purchaseReports',jsonb_build_object(
     'total',(SELECT count(*) FROM reports),
     'rows',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'reportedAt',reported_at)
              ORDER BY reported_at DESC,id DESC),'[]'::jsonb) FROM page),
     'nextCursor',CASE WHEN (SELECT count(*) FROM batch)>25
                       THEN (SELECT id FROM page ORDER BY reported_at,id LIMIT 1) ELSE NULL END))
   INTO result;
   RETURN result;
 END IF;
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
