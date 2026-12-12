-- Synthetic fixture only; no real fitment or provider trust asserted.
BEGIN;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT 'a1000000-0000-4000-8000-000000000061',id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE u uuid:='00000000-0000-4000-8000-000000000004';s uuid:='10000000-0000-4000-8000-000000000004';v uuid:='20000000-0000-4000-8000-000000000004';
 p jsonb:='{"action":"create","requestId":"a1000000-0000-4000-8000-000000000062","title":"Synthetic A10 wiper","category":"WIPER","listingUrl":"https://shopee.co.th/product/123/456","listingVariant":"Synthetic size","imageUrl":"","fitmentNote":"Synthetic","sourceReference":"https://example.test/product","rightsNote":"CI fixture only"}';
 a jsonb:='{"action":"approve","requestId":"a1000000-0000-4000-8000-000000000063","productId":"a1000000-0000-4000-8000-000000000062","expectedRevision":1,"manufacturer":"A10 fixture maker","partIdentity":"WIPER-A10","make":"A10 fixture car","model":"A10 fixture model","engine":"A10ENG","variant":"A10VAR","yearFrom":2005,"yearTo":2014,"transmission":"AT","drivetrain":"2WD","variantReference":"https://example.test/vehicle","fitmentReference":"https://example.test/fitment","reviewReason":"Synthetic reviewed test only","confirmed":true}';
 o jsonb:='{"action":"review","requestId":"a1000000-0000-4000-8000-000000000064","productId":"a1000000-0000-4000-8000-000000000062","expectedRevision":2,"sellerName":"Synthetic shop","sellerReference":"https://shopee.co.th/shop/123","offerReference":"https://shopee.co.th/product/123/456","variantKey":"Synthetic size","reason":"Synthetic CI observation only","confirmed":true}';r jsonb;
BEGIN
 IF scc.a10_catalog_offers('00000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'nonowner admitted';END IF;
 IF scc.curated_products(u,s,p)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture draft';END IF;
 IF scc.curated_products(u,s,a)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture review';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"confirmed":false}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'unconfirmed';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"offerReference":"https://shopee.co.th/product/123/789"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'changed listing';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"expectedRevision":1}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale product';END IF;
 r:=scc.a10_catalog_offers(u,s,o);IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items'->0->'offers')<>1 THEN RAISE EXCEPTION 'review %',r;END IF;
 IF scc.a10_catalog_offers(u,s,o)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'retry';END IF;
 IF scc.a10_catalog_offers(u,s,o||'{"reason":"Changed request"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'altered retry';END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "makeId"=(SELECT id FROM scc."VehicleMake" WHERE code='a10 fixture car'),"modelId"=(SELECT id FROM scc."VehicleModel" WHERE code='a10 fixture model'),"variantId"=(SELECT id FROM scc."VehicleVariant" WHERE code='A10VAR'),"modelYear"=2010,"enteredEngine"=NULL,"enteredTransmission"=NULL,"enteredDrivetrain"=NULL,"enteredVariant"=NULL WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.a10_catalog_offers('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"pull","vehicleId":"20000000-0000-4000-8000-000000000004","category":"WIPER"}');
 IF r->>'releaseReady' IS DISTINCT FROM 'false' OR jsonb_array_length(r->'items')<>0 THEN RAISE EXCEPTION 'default closed %',r;END IF;
END $t$;
RESET ROLE;
-- CI only: simulate qualified release without publishing or granting any live release authority.
INSERT INTO scc."FeatureRelease"(id,"featureKey",environment,version,state,"rolloutPercent","changedById","updatedAt")
 VALUES(gen_random_uuid(),'A10_CURATED_FITMENT','DEV',1,'ACTIVE',100,'a1000000-0000-4000-8000-000000000061',now());
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.a10_catalog_offers('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"pull","vehicleId":"20000000-0000-4000-8000-000000000004","category":"WIPER"}');
 IF jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'url' IS DISTINCT FROM 'https://shopee.co.th/product/123/456' THEN RAISE EXCEPTION 'eligible pull %',r;END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "modelYear"=2020 WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.a10_catalog_offers('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"pull","vehicleId":"20000000-0000-4000-8000-000000000004","category":"WIPER"}')->'items')<>0 THEN RAISE EXCEPTION 'wrong year';END IF;END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "modelYear"=2010 WHERE id='20000000-0000-4000-8000-000000000004';
UPDATE scc."Offer" SET "observedAt"=now()-interval '8 days' WHERE "productId"='a1000000-0000-4000-8000-000000000062';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE u uuid:='00000000-0000-4000-8000-000000000004';s uuid:='10000000-0000-4000-8000-000000000004';r jsonb;off jsonb;
BEGIN
 IF jsonb_array_length(scc.a10_catalog_offers(u,s,'{"action":"pull","vehicleId":"20000000-0000-4000-8000-000000000004","category":"WIPER"}')->'items')<>0 THEN RAISE EXCEPTION 'stale offer';END IF;
 r:=scc.a10_catalog_offers(u,s,'{"action":"list"}');off:=r->'items'->0->'offers'->0;
 r:=scc.a10_catalog_offers(u,s,jsonb_build_object('action','withdrawSeller','requestId','a1000000-0000-4000-8000-000000000065','offerId',off->>'id','expectedObservedAt',off->>'observedAt'));
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->'offers'->0->>'sellerStatus' IS DISTINCT FROM 'RETIRED' OR r->'items'->0->'offers'->0->>'availability' IS DISTINCT FROM 'UNAVAILABLE' THEN RAISE EXCEPTION 'withdraw seller %',r;END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN IF (SELECT count(*) FROM scc."AuditEvent" WHERE action IN ('A10_review','A10_withdrawSeller'))<>2 THEN RAISE EXCEPTION 'review audit';END IF;END $t$;
ROLLBACK;
