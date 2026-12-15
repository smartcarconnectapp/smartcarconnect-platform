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
 WHERE latest.action='A11_LINK_REPORT' AND l.status='ACTIVE'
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
 r:=scc.a11_saved_products(p_subject,p_session,'{"action":"list"}'::jsonb);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_typeof(r->'items') IS DISTINCT FROM 'array' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('affiliateAvailable',scc.a11_effective_saved((x.item->>'id')::uuid) IS NOT NULL) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord);
 r:=jsonb_set(r,'{items}',enriched);
 RETURN r||jsonb_build_object('reportRecorded',true,'reportAlreadyOpen',already_open);
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

CREATE OR REPLACE FUNCTION scc.a11_saved_products(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; act text; target uuid; rid uuid; expected int; label text; icon text; k text;
 c scc."SavedProductCategory"%ROWTYPE; r jsonb; categories jsonb; enriched jsonb; vehicles jsonb; chosen_period uuid; bookmark scc."SavedProduct"%ROWTYPE; comparison jsonb; selected_offer uuid; destination text;
 now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF p_payload IS NULL OR jsonb_typeof(p_payload)<>'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='reportLink' THEN RETURN scc.a11_report_saved_link(p_subject,p_session,p_payload);END IF;
 IF act IN ('compare','compareOpen') THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','offerId'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  target:=(p_payload->>'id')::uuid;
  IF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE id=target AND "userId"=u) THEN RETURN jsonb_build_object('status','denied');END IF;
  comparison:=scc.commerce_compare_options(target,u,p_subject,p_session);
  IF act='compareOpen' THEN
   IF jsonb_typeof(p_payload->'offerId') IS DISTINCT FROM 'string' OR (p_payload->>'offerId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   selected_offer:=(p_payload->>'offerId')::uuid;
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(comparison->'alternatives') x WHERE x->>'offerId'=selected_offer::text) THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT CASE WHEN count(*)=1 THEN min(link_url) END INTO destination FROM scc.a11_eligible_links() WHERE offer_id=selected_offer;
   IF destination IS NULL THEN RETURN jsonb_build_object('status','conflict');END IF;
   comparison:=jsonb_build_object('destination',destination,'disclosure','แพลตฟอร์มอาจได้รับค่าคอมมิชชันจากลิงก์นี้');
  ELSIF p_payload?'offerId' THEN RETURN jsonb_build_object('status','invalid');END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act='vehicleAssociation' THEN
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','periodId'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$'
   OR NOT (p_payload?'periodId') THEN RETURN jsonb_build_object('status','invalid');END IF;
  IF p_payload->'periodId'<>'null'::jsonb THEN
   IF jsonb_typeof(p_payload->'periodId') IS DISTINCT FROM 'string' OR (p_payload->>'periodId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   chosen_period:=(p_payload->>'periodId')::uuid;
  END IF;
  target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
  SELECT * INTO bookmark FROM scc."SavedProduct" WHERE id=target AND "userId"=u FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  IF chosen_period IS NOT NULL THEN
   PERFORM 1 FROM scc."VehicleOwnershipPeriod" op JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
   JOIN scc."Garage" g ON g.id=op."garageId" AND g.kind='PERSONAL' AND g."createdById"=u
   JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL
   WHERE op.id=chosen_period AND op."endedAt" IS NULL FOR SHARE OF op,v,g,gm;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF bookmark.revision=expected THEN
   UPDATE scc."SavedProduct" SET "vehiclePeriodId"=chosen_period,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
  ELSIF NOT (bookmark.revision=expected+1 AND bookmark."vehiclePeriodId" IS NOT DISTINCT FROM chosen_period) THEN RETURN jsonb_build_object('status','conflict');END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('categoryCreate','categoryEdit','categoryRemove') THEN
  IF act='categoryCreate' THEN
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','requestId','name','iconKey'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   rid:=(p_payload->>'requestId')::uuid;
  ELSE
   IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) key WHERE key NOT IN ('action','id','expectedRevision','name','iconKey'))
   OR jsonb_typeof(p_payload->'id') IS DISTINCT FROM 'string' OR (p_payload->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   OR jsonb_typeof(p_payload->'expectedRevision') IS DISTINCT FROM 'number' OR (p_payload->>'expectedRevision') !~ '^[1-9][0-9]{0,8}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
   target:=(p_payload->>'id')::uuid;expected:=(p_payload->>'expectedRevision')::int;
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u FOR UPDATE;
   IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
  END IF;
  IF act<>'categoryRemove' THEN
   IF jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'iconKey') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
   label:=btrim(p_payload->>'name');icon:=p_payload->>'iconKey';k:=lower(normalize(label,NFC));
   IF length(label) NOT BETWEEN 1 AND 60 OR label~'[[:cntrl:]]' OR icon NOT IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor','bike','smartphone','headphones','plug','sprout','heart','dumbbell','notebook','baby','generic') THEN RETURN jsonb_build_object('status','invalid');END IF;
  END IF;
  IF act='categoryCreate' THEN
   SELECT * INTO c FROM scc."SavedProductCategory" WHERE id=rid;
   IF FOUND THEN
    IF c."userId"<>u OR c.name<>label OR c."iconKey"<>icon THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
    INSERT INTO scc."SavedProductCategory"(id,"userId",name,"normalizedName","iconKey","updatedAt") VALUES(rid,u,label,k,icon,now_at);
   END IF;
  ELSIF act='categoryEdit' THEN
   IF c.revision=expected THEN
    IF EXISTS(SELECT 1 FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=k AND id<>target) THEN RETURN jsonb_build_object('status','conflict');END IF;
    UPDATE scc."SavedProductCategory" SET name=label,"normalizedName"=k,"iconKey"=icon,revision=revision+1,"updatedAt"=now_at WHERE id=target AND "userId"=u;
    IF c.name IS DISTINCT FROM label THEN
     UPDATE scc."SavedProduct" SET category=label,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
    END IF;
   ELSIF NOT (c.revision=expected+1 AND c.name=label AND c."iconKey"=icon) THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF p_payload?'name' OR p_payload?'iconKey' THEN RETURN jsonb_build_object('status','invalid');END IF;
   IF c.revision<>expected THEN RETURN jsonb_build_object('status','conflict');END IF;
   UPDATE scc."SavedProduct" SET category=NULL,"categoryId"=NULL,revision=revision+1,"updatedAt"=now_at WHERE "userId"=u AND "categoryId"=target;
   DELETE FROM scc."SavedProductCategory" WHERE id=target AND "userId"=u;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  -- Canonical spelling makes case/Unicode-equivalent edit retries agree with M16's exact replay test.
  IF act='edit' AND jsonb_typeof(p_payload->'category')='string' THEN
   label:=nullif(btrim(p_payload->>'category'),'');
   IF label IS NOT NULL AND length(label)<=60 THEN
    SELECT * INTO c FROM scc."SavedProductCategory" WHERE "userId"=u AND "normalizedName"=lower(normalize(label,NFC));
    IF FOUND THEN p_payload:=jsonb_set(p_payload,'{category}',to_jsonb(c.name));
    ELSIF (SELECT count(*) FROM scc."SavedProductCategory" WHERE "userId"=u)>=200 THEN RETURN jsonb_build_object('status','limit');END IF;
   END IF;
  END IF;
  r:=scc.commerce_saved_products_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'iconKey',"iconKey",'revision',revision) ORDER BY name,id),'[]'::jsonb)
 INTO categories FROM scc."SavedProductCategory" WHERE "userId"=u;
 SELECT coalesce(jsonb_agg(jsonb_build_object('periodId',op.id,'title',coalesce(nullif(btrim(concat_ws(' ',v."enteredMake",v."enteredModel")),''),nullif(btrim(v.nickname),''),'รถของฉัน')) ORDER BY v."createdAt",v.id),'[]'::jsonb) INTO vehicles
 FROM scc."VehicleOwnershipPeriod" op JOIN scc."Vehicle" v ON v.id=op."vehicleId" AND v."garageId"=op."garageId" AND v.status='ACTIVE'
 JOIN scc."Garage" g ON g.id=op."garageId" AND g.kind='PERSONAL' AND g."createdById"=u
 JOIN scc."GarageMembership" gm ON gm."garageId"=g.id AND gm."userId"=u AND gm.role='OWNER' AND gm.status='ACTIVE' AND gm."revokedAt" IS NULL WHERE op."endedAt" IS NULL;
 SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('categoryId',p."categoryId",'compareAvailable',CASE WHEN act='export' THEN false ELSE scc.commerce_compare_options(p.id,u,p_subject,p_session) IS NOT NULL END,'vehiclePeriodId',CASE WHEN act='export' OR EXISTS(SELECT 1 FROM jsonb_array_elements(vehicles) a WHERE a->>'periodId'=p."vehiclePeriodId"::text) THEN p."vehiclePeriodId" ELSE NULL END) ORDER BY x.ord),'[]'::jsonb)
 INTO enriched FROM jsonb_array_elements(r->'items') WITH ORDINALITY x(item,ord)
 JOIN scc."SavedProduct" p ON p.id=(x.item->>'id')::uuid AND p."userId"=u;
 RETURN jsonb_set(r,'{items}',enriched)||jsonb_build_object('categories',categories,'ownedVehicles',vehicles)||CASE WHEN act IN ('compare','compareOpen') THEN jsonb_build_object('comparison',comparison) ELSE '{}'::jsonb END;
EXCEPTION WHEN unique_violation THEN RETURN jsonb_build_object('status','conflict');
END $$;

CREATE OR REPLACE FUNCTION scc.a11_central_admin(p_subject uuid,p_session uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE u uuid; op uuid; act text; r jsonb; rid uuid; gid uuid; oid uuid; mid uuid; evidence uuid; chosen_variant uuid;
 label text; basis text; brand_value text; spec text; dig text; prior scc."AuditEvent"%ROWTYPE;
 report_target uuid; report_decision text; expected_reported_at timestamptz; latest_reported_at timestamptz;
 latest_action text; review_at timestamptz; link_status text;
 groups jsonb; members jsonb; demand jsonb; link_reports jsonb; now_at timestamptz:=date_trunc('milliseconds',statement_timestamp());
BEGIN
 IF NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO u FROM scc."AppUser" WHERE "authSubject"=p_subject AND status='ACTIVE' FOR SHARE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied');END IF;
 SELECT id INTO op FROM scc."PlatformOperator" WHERE "userId"=u AND "authorityKind"='OWNER' AND status='ACTIVE' AND "revokedAt" IS NULL AND "activatedAt"<=now_at FOR UPDATE;
 IF NOT FOUND OR NOT coalesce(scc_auth_private.is_live_session(p_subject,p_session),false) THEN RETURN jsonb_build_object('status','denied');END IF;
 IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload->'action') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
 act:=p_payload->>'action';
 IF act='linkReportReview' THEN
  -- The platform Owner explicitly acknowledges a report or retires only this app-side link.
  -- A member report is a signal, never proof of broken/healthy destination or provider status.
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','linkId','expectedReportedAt','decision','confirmed'))
   OR jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string'
   OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='comparisonGroupCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','name','basis','variantId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'basis') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    label:=btrim(p_payload->>'name');basis:=btrim(p_payload->>'basis');
    IF length(label) NOT BETWEEN 1 AND 120 OR length(basis) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->>'variantId' IS NOT NULL THEN
     IF (p_payload->>'variantId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     chosen_variant:=(p_payload->>'variantId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" WHERE id=chosen_variant AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    gid:=rid;
    INSERT INTO scc."CommerceComparisonGroup"(id,name,"comparisonBasis","vehicleVariantId",active,"updatedAt") VALUES(gid,label,basis,chosen_variant,true,now_at);
   ELSIF act IN ('comparisonMemberDraft','comparisonMemberEdit') THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId','offerId','evidenceId','brand','specification','memberId','expectedDigest')) OR EXISTS(SELECT 1 FROM unnest(ARRAY['groupId','offerId','evidenceId']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR (p_payload->>k) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') OR jsonb_typeof(p_payload->'brand') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'specification') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;oid:=(p_payload->>'offerId')::uuid;evidence:=(p_payload->>'evidenceId')::uuid;
    brand_value:=btrim(p_payload->>'brand');spec:=btrim(p_payload->>'specification');
    IF length(brand_value) NOT BETWEEN 1 AND 120 OR length(spec) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF NOT EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" WHERE id=gid AND active) OR NOT scc.a11_offer_reviewed(oid)
      OR NOT scc.commerce_offer_evidence(oid,evidence) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF act='comparisonMemberEdit' THEN
     IF coalesce(p_payload->>'memberId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p_payload->>'expectedDigest','') !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=(p_payload->>'memberId')::uuid;
     UPDATE scc."CommerceComparableOffer" SET "groupId"=gid,"evidenceId"=evidence,"reviewerId"=op,brand=brand_value,specification=spec,active=false,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE id=mid AND "offerId"=oid AND "targetDigest"=p_payload->>'expectedDigest';
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload?'memberId' OR p_payload?'expectedDigest' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=rid;
     INSERT INTO scc."CommerceComparableOffer"(id,"groupId","offerId","evidenceId","reviewerId",brand,specification,"targetDigest","reviewedAt","expiresAt",active,"updatedAt")
    VALUES(mid,gid,oid,evidence,op,brand_value,spec,repeat('0',64),now_at,now_at+interval '7 days',false,now_at);
    END IF;
    UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
   ELSIF act='comparisonGroupDisable' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId')) OR (p_payload->>'groupId') IS NULL OR (p_payload->>'groupId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;
    UPDATE scc."CommerceComparisonGroup" SET active=false,"updatedAt"=now_at WHERE id=gid AND active;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','memberId','expectedDigest','confirmed')) OR (p_payload->>'memberId') IS NULL OR (p_payload->>'memberId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    mid:=(p_payload->>'memberId')::uuid;
    IF act='comparisonMemberDisable' THEN
     UPDATE scc."CommerceComparableOffer" SET active=false,"updatedAt"=now_at WHERE id=mid AND active;
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR coalesce(p_payload->>'expectedDigest','') !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     UPDATE scc."CommerceComparableOffer" m SET active=true,"reviewerId"=op,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE m.id=mid AND (NOT m.active OR m."expiresAt"<=now_at) AND m."targetDigest"=p_payload->>'expectedDigest' AND m."targetDigest"=scc.commerce_comparison_digest(mid)
     AND scc.commerce_offer_evidence(m."offerId",m."evidenceId")
     AND EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" g WHERE g.id=m."groupId" AND g.active);
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
     UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceComparison',coalesce(mid,gid)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  r:=scc.commerce_central_admin_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active) ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'groupId',m."groupId",'offerId',m."offerId",'evidenceId',m."evidenceId",'brand',m.brand,'specification',m.specification,'active',m.active,'digest',m."targetDigest",'expiresAt',m."expiresAt") ORDER BY m.id),'[]'::jsonb) INTO members FROM (SELECT * FROM scc."CommerceComparableOffer" ORDER BY id LIMIT 400) m;
 -- Only verified, currently authorized exact identities; fixed threshold, no member filters.
 WITH cohort AS (
 SELECT p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant,
 count(DISTINCT p."userId") savers,
 count(DISTINCT p."userId") FILTER(WHERE EXISTS(SELECT 1 FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id AND e.kind='REORDER_CLICK')) reorderers
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">now_at
 JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
 GROUP BY 1,2,3 HAVING count(DISTINCT p."userId")>=5
 ), ranked AS (
 SELECT c.*,t.task_key,t.task_status,
 CASE WHEN EXISTS(
 SELECT 1 FROM scc.a11_policy_account() a JOIN scc."Seller" seller_row ON seller_row."marketplaceId"=a."marketplaceId" AND seller_row."externalSellerId"=c.seller
 JOIN scc."Offer" o ON o."marketplaceId"=a."marketplaceId" AND o."sellerId"=seller_row.id AND o."externalItemId"=c.item AND o."externalVariantKey"=c.variant
 JOIN scc."CommerceComparableOffer" m ON m."offerId"=o.id JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") original ON original.offer_id=o.id
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") alt ON alt.product_id<>original.product_id AND lower(btrim(alt.brand))<>lower(btrim(original.brand))
 WHERE (SELECT count(*) FROM scc.a11_eligible_links() l WHERE l.offer_id=alt.offer_id)=1
 ) THEN 'CENTRAL_AVAILABLE' ELSE 'MISSING' END comparison_status,
 CASE WHEN c.savers>=50 THEN 4 WHEN c.savers>=20 THEN 3 WHEN c.savers>=10 THEN 2 ELSE 1 END band_rank
 FROM cohort c JOIN scc.a11_tasks() t ON (t.seller,t.item,t.variant)=(c.seller,c.item,c.variant)
 ORDER BY band_rank DESC,c.seller,c.item,c.variant LIMIT 200
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('taskKey',task_key,'sellerId',seller,'itemId',item,'variantId',variant,'savedBand',CASE WHEN savers>=50 THEN '50+' WHEN savers>=20 THEN '20–49' WHEN savers>=10 THEN '10–19' ELSE '5–9' END,'reorderBand',CASE WHEN reorderers>=50 AND savers-reorderers>=5 THEN '50+' WHEN reorderers>=20 AND savers-reorderers>=5 THEN '20–49' WHEN reorderers>=10 AND savers-reorderers>=5 THEN '10–19' WHEN reorderers>=5 AND savers-reorderers>=5 THEN '5–9' ELSE NULL END,'linkStatus',task_status,'comparisonStatus',comparison_status) ORDER BY band_rank DESC,seller,item,variant),'[]'::jsonb) INTO demand FROM ranked;
 r:=r||jsonb_build_object('comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at DESC,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('linkReports',link_reports);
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

DO $proof$
DECLARE
 f text; fn_oid regprocedure; owner_name text; owner_role oid;
 secdef boolean; cfg text[]; role_name text;
 funcs text[]:=ARRAY[
  'scc.a11_report_saved_link(uuid,uuid,jsonb)',
  'scc.a11_link_reports()',
  'scc.a11_saved_products(uuid,uuid,jsonb)',
  'scc.a11_central_admin(uuid,uuid,jsonb)'
 ];
BEGIN
 SELECT oid INTO owner_role FROM pg_roles WHERE rolname='scc_migration_login';
 IF owner_role IS NULL THEN RAISE EXCEPTION 'M34 requires restricted migration owner'; END IF;
 FOREACH f IN ARRAY funcs LOOP
  fn_oid:=to_regprocedure(f);
  IF fn_oid IS NULL THEN RAISE EXCEPTION 'M34 function missing: %',f; END IF;
  SELECT pg_get_userbyid(p.proowner),p.prosecdef,p.proconfig
   INTO owner_name,secdef,cfg FROM pg_proc p WHERE p.oid=fn_oid;
  IF owner_name IS DISTINCT FROM 'scc_migration_login'
   OR secdef IS DISTINCT FROM true
   OR NOT coalesce(cfg @> ARRAY['search_path=pg_catalog'],false)
  THEN RAISE EXCEPTION 'M34 function owner/security/search_path mismatch: %',f; END IF;
  IF EXISTS(
   SELECT 1 FROM aclexplode(coalesce((SELECT p.proacl FROM pg_proc p WHERE p.oid=fn_oid),acldefault('f',owner_role))) a
   WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
  ) THEN RAISE EXCEPTION 'M34 PUBLIC execute remains: %',f; END IF;
 END LOOP;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
  OR NOT has_function_privilege('scc_app_login','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_report_saved_link(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_link_reports()','EXECUTE')
 THEN RAISE EXCEPTION 'M34 runtime grants are not wrapper-only'; END IF;
 FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
  FOREACH f IN ARRAY funcs LOOP
   IF has_function_privilege(role_name,to_regprocedure(f),'EXECUTE') THEN
    RAISE EXCEPTION 'M34 unexpected % execute on %',role_name,f;
   END IF;
  END LOOP;
 END LOOP;
END $proof$;

COMMIT;

   OR jsonb_typeof(p_payload->'linkId') IS DISTINCT FROM 'string'
   OR (p_payload->>'linkId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='comparisonGroupCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','name','basis','variantId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'basis') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    label:=btrim(p_payload->>'name');basis:=btrim(p_payload->>'basis');
    IF length(label) NOT BETWEEN 1 AND 120 OR length(basis) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->>'variantId' IS NOT NULL THEN
     IF (p_payload->>'variantId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     chosen_variant:=(p_payload->>'variantId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" WHERE id=chosen_variant AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    gid:=rid;
    INSERT INTO scc."CommerceComparisonGroup"(id,name,"comparisonBasis","vehicleVariantId",active,"updatedAt") VALUES(gid,label,basis,chosen_variant,true,now_at);
   ELSIF act IN ('comparisonMemberDraft','comparisonMemberEdit') THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId','offerId','evidenceId','brand','specification','memberId','expectedDigest')) OR EXISTS(SELECT 1 FROM unnest(ARRAY['groupId','offerId','evidenceId']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR (p_payload->>k) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') OR jsonb_typeof(p_payload->'brand') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'specification') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;oid:=(p_payload->>'offerId')::uuid;evidence:=(p_payload->>'evidenceId')::uuid;
    brand_value:=btrim(p_payload->>'brand');spec:=btrim(p_payload->>'specification');
    IF length(brand_value) NOT BETWEEN 1 AND 120 OR length(spec) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF NOT EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" WHERE id=gid AND active) OR NOT scc.a11_offer_reviewed(oid)
      OR NOT scc.commerce_offer_evidence(oid,evidence) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF act='comparisonMemberEdit' THEN
     IF coalesce(p_payload->>'memberId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p_payload->>'expectedDigest','') !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=(p_payload->>'memberId')::uuid;
     UPDATE scc."CommerceComparableOffer" SET "groupId"=gid,"evidenceId"=evidence,"reviewerId"=op,brand=brand_value,specification=spec,active=false,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE id=mid AND "offerId"=oid AND "targetDigest"=p_payload->>'expectedDigest';
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload?'memberId' OR p_payload?'expectedDigest' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=rid;
     INSERT INTO scc."CommerceComparableOffer"(id,"groupId","offerId","evidenceId","reviewerId",brand,specification,"targetDigest","reviewedAt","expiresAt",active,"updatedAt")
    VALUES(mid,gid,oid,evidence,op,brand_value,spec,repeat('0',64),now_at,now_at+interval '7 days',false,now_at);
    END IF;
    UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
   ELSIF act='comparisonGroupDisable' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId')) OR (p_payload->>'groupId') IS NULL OR (p_payload->>'groupId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;
    UPDATE scc."CommerceComparisonGroup" SET active=false,"updatedAt"=now_at WHERE id=gid AND active;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','memberId','expectedDigest','confirmed')) OR (p_payload->>'memberId') IS NULL OR (p_payload->>'memberId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    mid:=(p_payload->>'memberId')::uuid;
    IF act='comparisonMemberDisable' THEN
     UPDATE scc."CommerceComparableOffer" SET active=false,"updatedAt"=now_at WHERE id=mid AND active;
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR coalesce(p_payload->>'expectedDigest','') !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     UPDATE scc."CommerceComparableOffer" m SET active=true,"reviewerId"=op,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE m.id=mid AND (NOT m.active OR m."expiresAt"<=now_at) AND m."targetDigest"=p_payload->>'expectedDigest' AND m."targetDigest"=scc.commerce_comparison_digest(mid)
     AND scc.commerce_offer_evidence(m."offerId",m."evidenceId")
     AND EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" g WHERE g.id=m."groupId" AND g.active);
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
     UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceComparison',coalesce(mid,gid)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  r:=scc.commerce_central_admin_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active) ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'groupId',m."groupId",'offerId',m."offerId",'evidenceId',m."evidenceId",'brand',m.brand,'specification',m.specification,'active',m.active,'digest',m."targetDigest",'expiresAt',m."expiresAt") ORDER BY m.id),'[]'::jsonb) INTO members FROM (SELECT * FROM scc."CommerceComparableOffer" ORDER BY id LIMIT 400) m;
 -- Only verified, currently authorized exact identities; fixed threshold, no member filters.
 WITH cohort AS (
 SELECT p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant,
 count(DISTINCT p."userId") savers,
 count(DISTINCT p."userId") FILTER(WHERE EXISTS(SELECT 1 FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id AND e.kind='REORDER_CLICK')) reorderers
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">now_at
 JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
 GROUP BY 1,2,3 HAVING count(DISTINCT p."userId")>=5
 ), ranked AS (
 SELECT c.*,t.task_key,t.task_status,
 CASE WHEN EXISTS(
 SELECT 1 FROM scc.a11_policy_account() a JOIN scc."Seller" seller_row ON seller_row."marketplaceId"=a."marketplaceId" AND seller_row."externalSellerId"=c.seller
 JOIN scc."Offer" o ON o."marketplaceId"=a."marketplaceId" AND o."sellerId"=seller_row.id AND o."externalItemId"=c.item AND o."externalVariantKey"=c.variant
 JOIN scc."CommerceComparableOffer" m ON m."offerId"=o.id JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") original ON original.offer_id=o.id
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") alt ON alt.product_id<>original.product_id AND lower(btrim(alt.brand))<>lower(btrim(original.brand))
 WHERE (SELECT count(*) FROM scc.a11_eligible_links() l WHERE l.offer_id=alt.offer_id)=1
 ) THEN 'CENTRAL_AVAILABLE' ELSE 'MISSING' END comparison_status,
 CASE WHEN c.savers>=50 THEN 4 WHEN c.savers>=20 THEN 3 WHEN c.savers>=10 THEN 2 ELSE 1 END band_rank
 FROM cohort c JOIN scc.a11_tasks() t ON (t.seller,t.item,t.variant)=(c.seller,c.item,c.variant)
 ORDER BY band_rank DESC,c.seller,c.item,c.variant LIMIT 200
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('taskKey',task_key,'sellerId',seller,'itemId',item,'variantId',variant,'savedBand',CASE WHEN savers>=50 THEN '50+' WHEN savers>=20 THEN '20–49' WHEN savers>=10 THEN '10–19' ELSE '5–9' END,'reorderBand',CASE WHEN reorderers>=50 AND savers-reorderers>=5 THEN '50+' WHEN reorderers>=20 AND savers-reorderers>=5 THEN '20–49' WHEN reorderers>=10 AND savers-reorderers>=5 THEN '10–19' WHEN reorderers>=5 AND savers-reorderers>=5 THEN '5–9' ELSE NULL END,'linkStatus',task_status,'comparisonStatus',comparison_status) ORDER BY band_rank DESC,seller,item,variant),'[]'::jsonb) INTO demand FROM ranked;
 r:=r||jsonb_build_object('comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at DESC,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('linkReports',link_reports);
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

DO $proof$
DECLARE
 f text; fn_oid regprocedure; owner_name text; owner_role oid;
 secdef boolean; cfg text[]; role_name text;
 funcs text[]:=ARRAY[
  'scc.a11_report_saved_link(uuid,uuid,jsonb)',
  'scc.a11_link_reports()',
  'scc.a11_saved_products(uuid,uuid,jsonb)',
  'scc.a11_central_admin(uuid,uuid,jsonb)'
 ];
BEGIN
 SELECT oid INTO owner_role FROM pg_roles WHERE rolname='scc_migration_login';
 IF owner_role IS NULL THEN RAISE EXCEPTION 'M34 requires restricted migration owner'; END IF;
 FOREACH f IN ARRAY funcs LOOP
  fn_oid:=to_regprocedure(f);
  IF fn_oid IS NULL THEN RAISE EXCEPTION 'M34 function missing: %',f; END IF;
  SELECT pg_get_userbyid(p.proowner),p.prosecdef,p.proconfig
   INTO owner_name,secdef,cfg FROM pg_proc p WHERE p.oid=fn_oid;
  IF owner_name IS DISTINCT FROM 'scc_migration_login'
   OR secdef IS DISTINCT FROM true
   OR NOT coalesce(cfg @> ARRAY['search_path=pg_catalog'],false)
  THEN RAISE EXCEPTION 'M34 function owner/security/search_path mismatch: %',f; END IF;
  IF EXISTS(
   SELECT 1 FROM aclexplode(coalesce((SELECT p.proacl FROM pg_proc p WHERE p.oid=fn_oid),acldefault('f',owner_role))) a
   WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
  ) THEN RAISE EXCEPTION 'M34 PUBLIC execute remains: %',f; END IF;
 END LOOP;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
  OR NOT has_function_privilege('scc_app_login','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_report_saved_link(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_link_reports()','EXECUTE')
 THEN RAISE EXCEPTION 'M34 runtime grants are not wrapper-only'; END IF;
 FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
  FOREACH f IN ARRAY funcs LOOP
   IF has_function_privilege(role_name,to_regprocedure(f),'EXECUTE') THEN
    RAISE EXCEPTION 'M34 unexpected % execute on %',role_name,f;
   END IF;
  END LOOP;
 END LOOP;
END $proof$;

COMMIT;

   OR jsonb_typeof(p_payload->'expectedReportedAt') IS DISTINCT FROM 'string'
   OR jsonb_typeof(p_payload->'decision') IS DISTINCT FROM 'string'
   OR p_payload->>'decision' NOT IN ('ACKNOWLEDGE','RETIRE')
   OR p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;
  report_target:=(p_payload->>'linkId')::uuid;
  report_decision:=p_payload->>'decision';
  dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  BEGIN
   expected_reported_at:=(p_payload->>'expectedReportedAt')::timestamptz;
  EXCEPTION WHEN OTHERS THEN
   RETURN jsonb_build_object('status','invalid');
  END;
  PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-review-request:'||rid::text,0));
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op
    OR prior.action IS DISTINCT FROM 'A11_LINK_REPORT_REVIEWED'
    OR prior."entityType" IS DISTINCT FROM 'AffiliateLink'
    OR prior."entityRef" IS DISTINCT FROM report_target::text
    OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig
    OR prior."safeMetadata"->>'decision' IS DISTINCT FROM report_decision
   THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   PERFORM pg_advisory_xact_lock(hashtextextended('a11-link-report-link:'||report_target::text,0));
   SELECT e.action,e."occurredAt" INTO latest_action,latest_reported_at
   FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED')
   ORDER BY e."occurredAt" DESC,e.id DESC LIMIT 1;
   IF latest_action IS DISTINCT FROM 'A11_LINK_REPORT'
    OR latest_reported_at IS DISTINCT FROM expected_reported_at
   THEN RETURN jsonb_build_object('status','conflict');END IF;
   SELECT l.status INTO link_status FROM scc."AffiliateLink" l WHERE l.id=report_target FOR UPDATE;
   IF link_status IS DISTINCT FROM 'ACTIVE' THEN RETURN jsonb_build_object('status','conflict');END IF;
   IF report_decision='RETIRE' THEN
    -- Retires this destination only in SmartCarConnect; it never calls or mutates the provider portal.
    UPDATE scc."AffiliateLink" SET status='RETIRED',"updatedAt"=now_at WHERE id=report_target AND status='ACTIVE';
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   END IF;
   SELECT greatest(now_at,coalesce(max(e."occurredAt")+interval '1 millisecond',now_at))
    INTO review_at FROM scc."AuditEvent" e
   WHERE e."entityType"='AffiliateLink' AND e."entityRef"=report_target::text
    AND e.action IN ('A11_LINK_REPORT','A11_LINK_REPORT_REVIEWED');
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,'A11_LINK_REPORT_REVIEWED','AffiliateLink',report_target::text,review_at,rid::text,
    jsonb_build_object('digest',dig,'decision',report_decision,'policyVersion','A11_LINK_REPORT_REVIEW_V1'),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSIF act IN ('comparisonGroupCreate','comparisonMemberDraft','comparisonMemberEdit','comparisonMemberReview','comparisonMemberDisable','comparisonGroupDisable') THEN
  IF jsonb_typeof(p_payload->'requestId') IS DISTINCT FROM 'string' OR (p_payload->>'requestId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
  rid:=(p_payload->>'requestId')::uuid;dig:=encode(sha256(convert_to(p_payload::text,'UTF8')),'hex');
  SELECT * INTO prior FROM scc."AuditEvent" WHERE id=rid;
  IF FOUND THEN
   IF prior."actorId" IS DISTINCT FROM u OR prior."platformOperatorId" IS DISTINCT FROM op OR prior.action IS DISTINCT FROM act OR prior."safeMetadata"->>'digest' IS DISTINCT FROM dig THEN RETURN jsonb_build_object('status','conflict');END IF;
  ELSE
   IF act='comparisonGroupCreate' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','name','basis','variantId')) OR jsonb_typeof(p_payload->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'basis') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    label:=btrim(p_payload->>'name');basis:=btrim(p_payload->>'basis');
    IF length(label) NOT BETWEEN 1 AND 120 OR length(basis) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF p_payload->>'variantId' IS NOT NULL THEN
     IF (p_payload->>'variantId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     chosen_variant:=(p_payload->>'variantId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" WHERE id=chosen_variant AND status='ACTIVE') THEN RETURN jsonb_build_object('status','conflict');END IF;
    END IF;
    gid:=rid;
    INSERT INTO scc."CommerceComparisonGroup"(id,name,"comparisonBasis","vehicleVariantId",active,"updatedAt") VALUES(gid,label,basis,chosen_variant,true,now_at);
   ELSIF act IN ('comparisonMemberDraft','comparisonMemberEdit') THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId','offerId','evidenceId','brand','specification','memberId','expectedDigest')) OR EXISTS(SELECT 1 FROM unnest(ARRAY['groupId','offerId','evidenceId']) k WHERE jsonb_typeof(p_payload->k) IS DISTINCT FROM 'string' OR (p_payload->>k) !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') OR jsonb_typeof(p_payload->'brand') IS DISTINCT FROM 'string' OR jsonb_typeof(p_payload->'specification') IS DISTINCT FROM 'string' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;oid:=(p_payload->>'offerId')::uuid;evidence:=(p_payload->>'evidenceId')::uuid;
    brand_value:=btrim(p_payload->>'brand');spec:=btrim(p_payload->>'specification');
    IF length(brand_value) NOT BETWEEN 1 AND 120 OR length(spec) NOT BETWEEN 1 AND 500 THEN RETURN jsonb_build_object('status','invalid');END IF;
    IF NOT EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" WHERE id=gid AND active) OR NOT scc.a11_offer_reviewed(oid)
      OR NOT scc.commerce_offer_evidence(oid,evidence) THEN RETURN jsonb_build_object('status','conflict');END IF;
    IF act='comparisonMemberEdit' THEN
     IF coalesce(p_payload->>'memberId','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' OR coalesce(p_payload->>'expectedDigest','') !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=(p_payload->>'memberId')::uuid;
     UPDATE scc."CommerceComparableOffer" SET "groupId"=gid,"evidenceId"=evidence,"reviewerId"=op,brand=brand_value,specification=spec,active=false,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE id=mid AND "offerId"=oid AND "targetDigest"=p_payload->>'expectedDigest';
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload?'memberId' OR p_payload?'expectedDigest' THEN RETURN jsonb_build_object('status','invalid');END IF;
     mid:=rid;
     INSERT INTO scc."CommerceComparableOffer"(id,"groupId","offerId","evidenceId","reviewerId",brand,specification,"targetDigest","reviewedAt","expiresAt",active,"updatedAt")
    VALUES(mid,gid,oid,evidence,op,brand_value,spec,repeat('0',64),now_at,now_at+interval '7 days',false,now_at);
    END IF;
    UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
   ELSIF act='comparisonGroupDisable' THEN
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','groupId')) OR (p_payload->>'groupId') IS NULL OR (p_payload->>'groupId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    gid:=(p_payload->>'groupId')::uuid;
    UPDATE scc."CommerceComparisonGroup" SET active=false,"updatedAt"=now_at WHERE id=gid AND active;
    IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
   ELSE
    IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_payload) k WHERE k NOT IN ('action','requestId','memberId','expectedDigest','confirmed')) OR (p_payload->>'memberId') IS NULL OR (p_payload->>'memberId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
    mid:=(p_payload->>'memberId')::uuid;
    IF act='comparisonMemberDisable' THEN
     UPDATE scc."CommerceComparableOffer" SET active=false,"updatedAt"=now_at WHERE id=mid AND active;
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
    ELSE
     IF p_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR coalesce(p_payload->>'expectedDigest','') !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('status','invalid');END IF;
     UPDATE scc."CommerceComparableOffer" m SET active=true,"reviewerId"=op,"reviewedAt"=now_at,"expiresAt"=now_at+interval '7 days',"updatedAt"=now_at
     WHERE m.id=mid AND (NOT m.active OR m."expiresAt"<=now_at) AND m."targetDigest"=p_payload->>'expectedDigest' AND m."targetDigest"=scc.commerce_comparison_digest(mid)
     AND scc.commerce_offer_evidence(m."offerId",m."evidenceId")
     AND EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" g WHERE g.id=m."groupId" AND g.active);
     IF NOT FOUND THEN RETURN jsonb_build_object('status','conflict');END IF;
     UPDATE scc."CommerceComparableOffer" SET "targetDigest"=scc.commerce_comparison_digest(mid) WHERE id=mid;
    END IF;
   END IF;
   INSERT INTO scc."AuditEvent"(id,"actorId","platformOperatorId",action,"entityType","entityRef","occurredAt","requestId","safeMetadata","updatedAt")
   VALUES(rid,u,op,act,'CommerceComparison',coalesce(mid,gid)::text,now_at,rid::text,jsonb_build_object('digest',dig),now_at);
  END IF;
  r:=scc.commerce_central_admin_m18(p_subject,p_session,'{"action":"list"}'::jsonb);
 ELSE
  r:=scc.commerce_central_admin_m18(p_subject,p_session,p_payload);
 END IF;
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'basis',"comparisonBasis",'variantId',"vehicleVariantId",'active',active) ORDER BY name,id),'[]'::jsonb) INTO groups FROM (SELECT * FROM scc."CommerceComparisonGroup" ORDER BY name,id LIMIT 200) g;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',m.id,'groupId',m."groupId",'offerId',m."offerId",'evidenceId',m."evidenceId",'brand',m.brand,'specification',m.specification,'active',m.active,'digest',m."targetDigest",'expiresAt',m."expiresAt") ORDER BY m.id),'[]'::jsonb) INTO members FROM (SELECT * FROM scc."CommerceComparableOffer" ORDER BY id LIMIT 400) m;
 -- Only verified, currently authorized exact identities; fixed threshold, no member filters.
 WITH cohort AS (
 SELECT p."matchSellerId" seller,p."matchItemId" item,p."matchVariantId" variant,
 count(DISTINCT p."userId") savers,
 count(DISTINCT p."userId") FILTER(WHERE EXISTS(SELECT 1 FROM scc."SavedProductEvent" e WHERE e."savedProductId"=p.id AND e.kind='REORDER_CLICK')) reorderers
 FROM scc.a11_policy_account() a JOIN scc."SavedProduct" p ON p."matchMarketplace"='SHOPEE_TH' AND p."matchPolicyVersion"=a."authorizationPolicyVersion" AND p."matchExpiresAt">now_at
 JOIN scc."AppUser" au ON au.id=p."userId" AND au.status='ACTIVE'
 GROUP BY 1,2,3 HAVING count(DISTINCT p."userId")>=5
 ), ranked AS (
 SELECT c.*,t.task_key,t.task_status,
 CASE WHEN EXISTS(
 SELECT 1 FROM scc.a11_policy_account() a JOIN scc."Seller" seller_row ON seller_row."marketplaceId"=a."marketplaceId" AND seller_row."externalSellerId"=c.seller
 JOIN scc."Offer" o ON o."marketplaceId"=a."marketplaceId" AND o."sellerId"=seller_row.id AND o."externalItemId"=c.item AND o."externalVariantKey"=c.variant
 JOIN scc."CommerceComparableOffer" m ON m."offerId"=o.id JOIN scc."CommerceComparisonGroup" g ON g.id=m."groupId"
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") original ON original.offer_id=o.id
 JOIN LATERAL scc.commerce_comparison_members(g.id,g."vehicleVariantId") alt ON alt.product_id<>original.product_id AND lower(btrim(alt.brand))<>lower(btrim(original.brand))
 WHERE (SELECT count(*) FROM scc.a11_eligible_links() l WHERE l.offer_id=alt.offer_id)=1
 ) THEN 'CENTRAL_AVAILABLE' ELSE 'MISSING' END comparison_status,
 CASE WHEN c.savers>=50 THEN 4 WHEN c.savers>=20 THEN 3 WHEN c.savers>=10 THEN 2 ELSE 1 END band_rank
 FROM cohort c JOIN scc.a11_tasks() t ON (t.seller,t.item,t.variant)=(c.seller,c.item,c.variant)
 ORDER BY band_rank DESC,c.seller,c.item,c.variant LIMIT 200
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('taskKey',task_key,'sellerId',seller,'itemId',item,'variantId',variant,'savedBand',CASE WHEN savers>=50 THEN '50+' WHEN savers>=20 THEN '20–49' WHEN savers>=10 THEN '10–19' ELSE '5–9' END,'reorderBand',CASE WHEN reorderers>=50 AND savers-reorderers>=5 THEN '50+' WHEN reorderers>=20 AND savers-reorderers>=5 THEN '20–49' WHEN reorderers>=10 AND savers-reorderers>=5 THEN '10–19' WHEN reorderers>=5 AND savers-reorderers>=5 THEN '5–9' ELSE NULL END,'linkStatus',task_status,'comparisonStatus',comparison_status) ORDER BY band_rank DESC,seller,item,variant),'[]'::jsonb) INTO demand FROM ranked;
 r:=r||jsonb_build_object('comparisonGroups',groups,'comparisonMembers',members,'demandOpportunities',demand,
 'comparisonEvidence',coalesce((SELECT jsonb_agg(x ORDER BY x->>'offerId',x->>'evidenceId') FROM (SELECT DISTINCT jsonb_build_object('offerId',c."offerId",'evidenceId',e.id,'reference',e.reference) x FROM scc."CatalogReview" c JOIN scc."EvidenceSource" e ON e.id=c."evidenceId" WHERE c."offerId" IS NOT NULL AND scc.commerce_offer_evidence(c."offerId",e.id) ORDER BY x LIMIT 400) evidence_rows),'[]'::jsonb),
 'comparisonVariants',coalesce((SELECT jsonb_agg(x) FROM (SELECT jsonb_build_object('id',v.id,'title',concat_ws(' ',mk.name,mo.name,v.code,v."yearFrom"||'–'||v."yearTo")) x FROM scc."VehicleVariant" v JOIN scc."VehicleModel" mo ON mo.id=v."modelId" AND mo.status='ACTIVE' JOIN scc."VehicleMake" mk ON mk.id=mo."makeId" AND mk.status='ACTIVE' JOIN scc."EvidenceSource" e ON e.id=v."evidenceId" AND e."reviewStatus"='VERIFIED' WHERE v.status='ACTIVE' ORDER BY mk.name,mo.name,v.code,v.id LIMIT 200) variants),'[]'::jsonb));
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'linkId',x.link_id,'title',x.title,'sellerName',x.seller_name,'sellerId',x.seller_id,
  'itemId',x.item_id,'variantId',x.variant_id,'listingUrl',x.listing_url,
  'affiliateUrl',x.affiliate_url,'reportedAt',x.reported_at
 ) ORDER BY x.reported_at DESC,x.link_id),'[]'::jsonb)
 INTO link_reports FROM scc.a11_link_reports() x;
 RETURN r||jsonb_build_object('linkReports',link_reports);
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

DO $proof$
DECLARE
 f text; fn_oid regprocedure; owner_name text; owner_role oid;
 secdef boolean; cfg text[]; role_name text;
 funcs text[]:=ARRAY[
  'scc.a11_report_saved_link(uuid,uuid,jsonb)',
  'scc.a11_link_reports()',
  'scc.a11_saved_products(uuid,uuid,jsonb)',
  'scc.a11_central_admin(uuid,uuid,jsonb)'
 ];
BEGIN
 SELECT oid INTO owner_role FROM pg_roles WHERE rolname='scc_migration_login';
 IF owner_role IS NULL THEN RAISE EXCEPTION 'M34 requires restricted migration owner'; END IF;
 FOREACH f IN ARRAY funcs LOOP
  fn_oid:=to_regprocedure(f);
  IF fn_oid IS NULL THEN RAISE EXCEPTION 'M34 function missing: %',f; END IF;
  SELECT pg_get_userbyid(p.proowner),p.prosecdef,p.proconfig
   INTO owner_name,secdef,cfg FROM pg_proc p WHERE p.oid=fn_oid;
  IF owner_name IS DISTINCT FROM 'scc_migration_login'
   OR secdef IS DISTINCT FROM true
   OR NOT coalesce(cfg @> ARRAY['search_path=pg_catalog'],false)
  THEN RAISE EXCEPTION 'M34 function owner/security/search_path mismatch: %',f; END IF;
  IF EXISTS(
   SELECT 1 FROM aclexplode(coalesce((SELECT p.proacl FROM pg_proc p WHERE p.oid=fn_oid),acldefault('f',owner_role))) a
   WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
  ) THEN RAISE EXCEPTION 'M34 PUBLIC execute remains: %',f; END IF;
 END LOOP;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
  OR NOT has_function_privilege('scc_app_login','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_report_saved_link(uuid,uuid,jsonb)','EXECUTE')
  OR has_function_privilege('scc_app_login','scc.a11_link_reports()','EXECUTE')
 THEN RAISE EXCEPTION 'M34 runtime grants are not wrapper-only'; END IF;
 FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role','scc_runtime'] LOOP
  FOREACH f IN ARRAY funcs LOOP
   IF has_function_privilege(role_name,to_regprocedure(f),'EXECUTE') THEN
    RAISE EXCEPTION 'M34 unexpected % execute on %',role_name,f;
   END IF;
  END LOOP;
 END LOOP;
END $proof$;

COMMIT;
