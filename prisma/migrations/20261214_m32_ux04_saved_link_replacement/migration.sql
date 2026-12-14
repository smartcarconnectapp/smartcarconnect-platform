-- M32 UX04: explicit private bookmark link correction; preserve canonical row and history.
-- M30/M31 precede live publication; no change to outer affiliate/consent writer or grants.
BEGIN;
CREATE OR REPLACE FUNCTION scc.personal_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE u uuid; act text; rid uuid; target uuid; item scc."SavedProduct"%ROWTYPE; ev scc."SavedProductEvent"%ROWTYPE;
 url_value text; title_value text; category_value text; scope_value text; replace_url boolean; expected integer; event_kind text; items jsonb;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 -- Serialize writes per actual account, not caller-selected user/garage.
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='export' THEN
  IF p_payload<>'{"action":"export"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'originalUrl',p."originalUrl",'title',p.title,'category',p.category,'scope',p.scope,'createdAt',p."createdAt",'updatedAt',p."updatedAt",'events',
    (SELECT coalesce(jsonb_agg(jsonb_build_object('kind',e.kind,'occurredAt',e."occurredAt") ORDER BY e."occurredAt",e.id),'[]'::jsonb) FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id)) ORDER BY p."createdAt",p.id),'[]'::jsonb) INTO items FROM scc."SavedProduct" p WHERE p."userId"=u;
  RETURN jsonb_build_object('status','ready','items',items,'exportedAt',now_at);
 ELSIF act='list' THEN
  IF p_payload<>'{"action":"list"}'::jsonb THEN RETURN jsonb_build_object('status','invalid');END IF;
 ELSIF act='save' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','url','scope'))
   OR jsonb_typeof(p_payload->'url') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR (p_payload?'scope' AND jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string') THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;url_value:=btrim(p_payload->>'url');scope_value:=coalesce(p_payload->>'scope','VEHICLE');
  IF scope_value NOT IN ('VEHICLE','PERSONAL','UNCLASSIFIED') OR length(url_value) NOT BETWEEN 12 AND 2000
   OR url_value !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+$'
   OR url_value ~ '[[:space:][:cntrl:]]' OR position(chr(92) in url_value)>0 THEN RETURN jsonb_build_object('status','invalid');END IF;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=rid;
  IF FOUND THEN
   IF item."userId"<>u OR item."originalUrl"<>url_value THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSIF scope_value<>'UNCLASSIFIED' AND EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value AND scope<>scope_value) THEN
   RETURN jsonb_build_object('status','conflict');
  ELSIF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value) THEN
   IF (SELECT count(*) FROM scc."SavedProduct" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   INSERT INTO scc."SavedProduct"(id,"userId","originalUrl",scope,"updatedAt") VALUES(rid,u,url_value,scope_value,now_at);
  END IF;
 ELSIF act IN ('edit','remove','click','confirmPurchase') THEN
  IF jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;
  SELECT * INTO item FROM scc."SavedProduct" WHERE id=target AND "userId"=u;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  IF act IN ('edit','remove') THEN
   IF jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   expected:=(p_payload->>'expectedRevision')::int;
   IF act='edit' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','expectedRevision','title','category','scope','url'))
     OR jsonb_typeof(p_payload->'title') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'category') IS DISTINCT FROM 'string'
     OR jsonb_typeof(p_payload->'scope') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    title_value:=nullif(btrim(p_payload->>'title'),'');category_value:=nullif(btrim(p_payload->>'category'),'');scope_value:=p_payload->>'scope';
    IF length(title_value)>160 OR length(category_value)>60 OR scope_value NOT IN ('VEHICLE','PERSONAL','UNCLASSIFIED') THEN RETURN jsonb_build_object('status','invalid');END IF;
    -- Only an explicit owner edit can change the private original. Same allowlist as save.
    IF p_payload?'url' AND jsonb_typeof(p_payload->'url') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    url_value:=CASE WHEN p_payload?'url' THEN btrim(p_payload->>'url') ELSE item."originalUrl" END;
    replace_url:=url_value IS DISTINCT FROM item."originalUrl";
    IF p_payload?'url' THEN
     IF length(url_value) NOT BETWEEN 12 AND 2000
   OR url_value !~ '^https://(shopee\.co\.th|www\.shopee\.co\.th|s\.shopee\.co\.th|th\.shp\.ee|lazada\.co\.th|www\.lazada\.co\.th|s\.lazada\.co\.th)/.+$'
      OR url_value ~ '[[:space:][:cntrl:]]' OR position(chr(92) in url_value)>0 THEN RETURN jsonb_build_object('status','invalid');END IF;
    END IF;
    IF EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE "userId"=u AND "originalUrl"=url_value AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF item.revision=expected THEN
     UPDATE scc."SavedProduct" SET title=title_value,category=category_value,scope=scope_value,"originalUrl"=url_value,
      "matchMarketplace"=CASE WHEN replace_url THEN NULL ELSE "matchMarketplace" END,
      "matchSellerId"=CASE WHEN replace_url THEN NULL ELSE "matchSellerId" END,
      "matchItemId"=CASE WHEN replace_url THEN NULL ELSE "matchItemId" END,
      "matchVariantId"=CASE WHEN replace_url THEN NULL ELSE "matchVariantId" END,
      "matchPolicyVersion"=CASE WHEN replace_url THEN NULL ELSE "matchPolicyVersion" END,
      "matchProofDigest"=CASE WHEN replace_url THEN NULL ELSE "matchProofDigest" END,
      "matchExpiresAt"=CASE WHEN replace_url THEN NULL ELSE "matchExpiresAt" END,
      revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    ELSIF NOT (item.revision=expected+1 AND item.title IS NOT DISTINCT FROM title_value AND item.category IS NOT DISTINCT FROM category_value AND item.scope=scope_value AND item."originalUrl"=url_value) THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','expectedRevision')) THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF item.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
    DELETE FROM scc."SavedProduct" WHERE id=target AND "userId"=u;
   END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','id','requestId'))
    OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;event_kind:=CASE act WHEN 'click' THEN 'REORDER_CLICK' ELSE 'PURCHASE_CONFIRMED' END;
   SELECT * INTO ev FROM scc."SavedProductEvent" WHERE id=rid;
   IF FOUND THEN
    IF ev."savedProductId"<>target OR ev.kind<>event_kind THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE INSERT INTO scc."SavedProductEvent"(id,"savedProductId",kind,"occurredAt") VALUES(rid,target,event_kind,now_at);END IF;
  END IF;
 ELSE RETURN jsonb_build_object('status','invalid');END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'url',p."originalUrl",'title',p.title,'category',p.category,'scope',p.scope,'revision',p.revision,'createdAt',p."createdAt",'clickCount',stats.clicks,'purchaseCount',stats.purchases,'lastPurchase',stats.last_purchase) ORDER BY p."createdAt" DESC,p.id),'[]'::jsonb) INTO items
 FROM scc."SavedProduct" p CROSS JOIN LATERAL (
 SELECT count(*) FILTER (WHERE e.kind='REORDER_CLICK') clicks,count(*) FILTER (WHERE e.kind='PURCHASE_CONFIRMED') purchases,
 max(e."occurredAt") FILTER (WHERE e.kind='PURCHASE_CONFIRMED') last_purchase FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id
 ) stats WHERE p."userId"=u;
 RETURN jsonb_build_object('status','ready','items',items);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $fn$;
COMMIT;
