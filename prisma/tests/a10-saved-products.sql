-- A10 isolated actual private boundary; no commercial or production effects.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000101'),('00000000-0000-4000-8000-000000000102');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000101'),('10000000-0000-4000-8000-000000000102','00000000-0000-4000-8000-000000000102');
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000101';s uuid:='10000000-0000-4000-8000-000000000101';
 v uuid:='00000000-0000-4000-8000-000000000102';t uuid:='10000000-0000-4000-8000-000000000102';
 rid text:='a1000000-0000-4000-8000-000000000001';r jsonb; p jsonb; e jsonb; edit jsonb;
BEGIN
 IF scc.identity_admit(u,s)->>'status'<>'active' OR scc.identity_admit(v,t)->>'status'<>'active' THEN RAISE EXCEPTION 'fixture admission';END IF;
 IF scc.personal_saved_products(u,t,'{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'wrong session';END IF;
 p:=jsonb_build_object('action','save','requestId',rid,'url','https://shopee.co.th/product/123/456');
 r:=scc.personal_saved_products(u,s,p);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'scope'<>'VEHICLE' THEN RAISE EXCEPTION 'save %',r;END IF;
 r:=scc.personal_saved_products(u,s,p);
 IF jsonb_array_length(r->'items')<>1 THEN RAISE EXCEPTION 'retry';END IF;
 r:=scc.personal_saved_products(u,s,p||'{"requestId":"a1000000-0000-4000-8000-000000000002"}');
 IF jsonb_array_length(r->'items')<>1 THEN RAISE EXCEPTION 'duplicate';END IF;
 IF scc.personal_saved_products(u,s,p||'{"url":"https://shopee.co.th.evil.test/item"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'unsafe url';END IF;
 IF jsonb_array_length(scc.personal_saved_products(v,t,'{"action":"list"}')->'items')<>0 THEN RAISE EXCEPTION 'private list leak';END IF;
 edit:=jsonb_build_object('action','edit','id',rid,'expectedRevision',1,'title','Fixture','category','Oil','scope','VEHICLE');
 IF scc.personal_saved_products(v,t,edit)->>'status'<>'denied' THEN RAISE EXCEPTION 'cross user edit';END IF;
 r:=scc.personal_saved_products(u,s,edit);
 IF r->'items'->0->>'revision'<>'2' THEN RAISE EXCEPTION 'edit';END IF;
 IF scc.personal_saved_products(u,s,edit||'{"title":"stale"}')->>'status'<>'conflict' THEN RAISE EXCEPTION 'stale edit';END IF;
 e:=jsonb_build_object('action','click','id',rid,'requestId','a1000000-0000-4000-8000-000000000003');
 r:=scc.personal_saved_products(u,s,e);
 IF r->'items'->0->>'clickCount'<>'1' OR r->'items'->0->>'purchaseCount'<>'0' THEN RAISE EXCEPTION 'click not purchase';END IF;
 r:=scc.personal_saved_products(u,s,e);
 IF r->'items'->0->>'clickCount'<>'1' THEN RAISE EXCEPTION 'click retry';END IF;
 r:=scc.personal_saved_products(u,s,e||'{"action":"confirmPurchase","requestId":"a1000000-0000-4000-8000-000000000004"}');
 IF r->'items'->0->>'purchaseCount'<>'1' THEN RAISE EXCEPTION 'purchase';END IF;
 BEGIN PERFORM 1 FROM scc."SavedProduct";RAISE EXCEPTION 'direct read accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=scc.personal_saved_products(u,s,'{"action":"export"}');
 IF jsonb_array_length(r->'items')<>1 OR jsonb_array_length(r->'items'->0->'events')<>2 OR r->'items'->0->>'originalUrl'<>'https://shopee.co.th/product/123/456' THEN RAISE EXCEPTION 'private export';END IF;
 IF jsonb_array_length(scc.personal_saved_products(v,t,'{"action":"export"}')->'items')<>0 THEN RAISE EXCEPTION 'cross account export';END IF;
 r:=scc.personal_saved_products(u,s,jsonb_build_object('action','remove','id',rid,'expectedRevision',2));
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'items')<>0 THEN RAISE EXCEPTION 'remove';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF EXISTS(SELECT 1 FROM scc."SavedProductEvent" WHERE "savedProductId"='a1000000-0000-4000-8000-000000000001') THEN RAISE EXCEPTION 'event deletion';END IF;END $t$;
ROLLBACK;

-- UX04: exercise actual authenticated outer writer and underlying owner-only mutation.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000101'),('00000000-0000-4000-8000-000000000102');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000101'),('10000000-0000-4000-8000-000000000102','00000000-0000-4000-8000-000000000102');
SET LOCAL ROLE scc_app_login;
DO $setup$
DECLARE u uuid:='00000000-0000-4000-8000-000000000101'; s uuid:='10000000-0000-4000-8000-000000000101'; v uuid:='00000000-0000-4000-8000-000000000102'; t uuid:='10000000-0000-4000-8000-000000000102'; rid text:='a1000000-0000-4000-8000-000000000011'; r jsonb;
BEGIN
 PERFORM scc.identity_admit(u,s);PERFORM scc.identity_admit(v,t);
 r:=scc.a11_saved_products(u,s,jsonb_build_object('action','save','requestId',rid,'url','https://shopee.co.th/product/123/456','scope','PERSONAL'));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture save';END IF;
 r:=scc.a11_saved_products(u,s,jsonb_build_object('action','edit','id',rid,'expectedRevision',1,'title','Original fixture','category','Oil','scope','PERSONAL'));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture edit';END IF;
 PERFORM scc.a11_saved_products(u,s,jsonb_build_object('action','confirmPurchase','id',rid,'requestId','a1000000-0000-4000-8000-000000000014'));
 PERFORM scc.a11_saved_products(u,s,'{"action":"save","requestId":"a1000000-0000-4000-8000-000000000012","url":"https://s.lazada.co.th/duplicate","scope":"PERSONAL"}');
END $setup$;
RESET ROLE;
-- Existing match shape, synthetic fixture only; no provider activation.
UPDATE scc."SavedProduct" SET "matchMarketplace"='SHOPEE_TH',"matchSellerId"='123',"matchItemId"='456',"matchVariantId"='SINGLE_VERIFIED',"matchPolicyVersion"='fixture-v1',"matchProofDigest"=repeat('a',64),"matchExpiresAt"=now()+interval '1 day' WHERE id='a1000000-0000-4000-8000-000000000011';
SET LOCAL ROLE scc_app_login;
DO $replace$
DECLARE u uuid:='00000000-0000-4000-8000-000000000101'; s uuid:='10000000-0000-4000-8000-000000000101'; v uuid:='00000000-0000-4000-8000-000000000102'; t uuid:='10000000-0000-4000-8000-000000000102'; rid text:='a1000000-0000-4000-8000-000000000011'; p jsonb; r jsonb; x jsonb;
BEGIN
 p:=jsonb_build_object('action','edit','id',rid,'expectedRevision',2,'title','Original fixture','category','Oil','scope','PERSONAL','url','https://s.lazada.co.th/replacement');
 IF scc.a11_saved_products(v,t,p)->>'status' IS DISTINCT FROM 'denied' OR scc.a11_saved_products(u,t,p)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign replacement';END IF;
 IF scc.a11_saved_products(u,s,p||'{"url":"https://shopee.co.th.evil.test/item"}')->>'status' IS DISTINCT FROM 'invalid' OR scc.a11_saved_products(u,s,p||'{"url":null}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'unsafe replacement';END IF;
 IF scc.a11_saved_products(u,s,p||'{"url":"https://s.lazada.co.th/duplicate"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'duplicate replacement';END IF;
 r:=scc.a11_saved_products(u,s,p);SELECT y INTO x FROM jsonb_array_elements(r->'items') y WHERE y->>'id'=rid;
 IF r->>'status' IS DISTINCT FROM 'ready' OR x->>'url' IS DISTINCT FROM p->>'url' OR x->>'revision' IS DISTINCT FROM '3' OR x->>'purchaseCount' IS DISTINCT FROM '1' OR x->>'category' IS DISTINCT FROM 'Oil' OR x->>'affiliateAvailable' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'replacement %',r;END IF;
 r:=scc.a11_saved_products(u,s,p);IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') y WHERE y->>'id'=rid AND y->>'revision'='3' AND y->>'url'=p->>'url') THEN RAISE EXCEPTION 'replacement retry';END IF;
 IF scc.a11_saved_products(u,s,p||'{"url":"https://s.lazada.co.th/stale"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale replacement';END IF;
 r:=scc.a11_saved_products(u,s,jsonb_build_object('action','click','id',rid,'requestId','a1000000-0000-4000-8000-000000000015'));
 IF r->'reorder'->>'originalUrl' IS DISTINCT FROM p->>'url' OR r->'reorder'->>'effectiveUrl' IS DISTINCT FROM p->>'url' OR r->'reorder'->>'source' IS DISTINCT FROM 'ORIGINAL' THEN RAISE EXCEPTION 'new original fallback';END IF;
END $replace$;
RESET ROLE;
DO $proof$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE id='a1000000-0000-4000-8000-000000000011' AND revision=3 AND num_nonnulls("matchMarketplace","matchSellerId","matchItemId","matchVariantId","matchPolicyVersion","matchProofDigest","matchExpiresAt")=0 AND "categoryId" IS NOT NULL) THEN RAISE EXCEPTION 'stale identity not cleared';END IF;
 IF (SELECT count(*) FROM scc."SavedProductEvent" WHERE "savedProductId"='a1000000-0000-4000-8000-000000000011')<>2 THEN RAISE EXCEPTION 'history lost or duplicated';END IF;
END $proof$;
ROLLBACK;
SELECT 'UX04 isolated owner link replacement/replay/privacy/fallback PASS' AS evidence;
