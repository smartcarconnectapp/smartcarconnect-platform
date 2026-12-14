-- M28: widen existing private category icon vocabulary without rewriting rows.
BEGIN;
ALTER TABLE scc."SavedProductCategory"
 DROP CONSTRAINT "SavedProductCategory_iconKey_check",
 ADD CONSTRAINT "SavedProductCategory_iconKey_check" CHECK ("iconKey" IN ('package','car','house','wrench','pet','shopping','shirt','food','monitor','bike','smartphone','headphones','plug','sprout','heart','dumbbell','notebook','baby','generic'));

-- Existing function body, signature, ownership and ACL retained; only icon allowlist expands.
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
COMMIT;
