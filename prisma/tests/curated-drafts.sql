-- A09 isolated owner role and draft lifecycle; rollback all fixture data.
-- Fixture activation uses the stored millisecond precision without rounding into the future.
-- Production authorization and future-activation denial remain unchanged.
BEGIN;
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'A09 ordinary owner admitted';END IF;
END $t$;
RESET ROLE;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT '90000000-0000-4000-8000-000000000001',id,'OWNER','ACTIVE',date_trunc('milliseconds',transaction_timestamp()),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE r jsonb;p jsonb:='{"action":"create","requestId":"90000000-0000-4000-8000-000000000002","title":"Synthetic curated filter","category":"OIL_FILTER","listingUrl":"https://example.test/item","listingVariant":"Synthetic variant","imageUrl":"","fitmentNote":"Unverified synthetic candidate","sourceReference":"https://example.test/evidence","rightsNote":"Synthetic test only"}';e jsonb;
BEGIN
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'status'<>'DRAFT' OR r->'items'->0->>'evidenceStatus'<>'UNVERIFIED' THEN RAISE EXCEPTION 'A09 create %',r;END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);
 IF r->'items'->0->>'revision'<>'1' THEN RAISE EXCEPTION 'A09 replay';END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p||'{"title":"Changed replay"}')->>'status'<>'conflict' THEN RAISE EXCEPTION 'A09 altered replay';END IF;
 e:=p||'{"action":"edit","requestId":"90000000-0000-4000-8000-000000000003","productId":"90000000-0000-4000-8000-000000000002","expectedRevision":1,"title":"Updated draft"}';
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',e);
 IF r->'items'->0->>'revision'<>'2' OR r->'items'->0->>'title'<>'Updated draft' THEN RAISE EXCEPTION 'A09 edit %',r;END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',e||'{"requestId":"90000000-0000-4000-8000-000000000004"}')->>'status'<>'conflict' THEN RAISE EXCEPTION 'A09 stale edit';END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p||'{"requestId":"90000000-0000-4000-8000-000000000005","listingUrl":"javascript:alert(1)"}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'A09 unsafe URL';END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"disable","requestId":"90000000-0000-4000-8000-000000000006","productId":"90000000-0000-4000-8000-000000000002","expectedRevision":2}');
 IF r->'items'->0->>'status'<>'RETIRED' THEN RAISE EXCEPTION 'A09 disable %',r;END IF;
 IF has_table_privilege(current_user,'scc."Product"','INSERT') THEN RAISE EXCEPTION 'A09 broad grant';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."CatalogReview" WHERE "productId"='90000000-0000-4000-8000-000000000002' AND state='WITHDRAWN')<>2 OR (SELECT count(*) FROM scc."AuditEvent" WHERE "entityRef"='90000000-0000-4000-8000-000000000002' AND "platformOperatorId"='90000000-0000-4000-8000-000000000001')<>3 THEN RAISE EXCEPTION 'A09 audit or review lifecycle';END IF;
END $t$;
UPDATE scc."PlatformOperator" SET status='REVOKED',"revokedAt"=now() WHERE id='90000000-0000-4000-8000-000000000001';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"list"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'A09 revoked admitted';END IF;END $t$;
RESET ROLE;
ROLLBACK;

-- A09 review-to-A08 integration; synthetic data only, never shipped to DEV.
BEGIN;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT '91000000-0000-4000-8000-000000000001',id,'OWNER','ACTIVE',date_trunc('milliseconds',transaction_timestamp()),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE p jsonb:='{"action":"create","requestId":"91000000-0000-4000-8000-000000000002","title":"Synthetic wiper","category":"WIPER","listingUrl":"https://example.test/item","listingVariant":"Synthetic variant","imageUrl":"","fitmentNote":"Synthetic review fixture","sourceReference":"https://example.test/product","rightsNote":"Synthetic only"}';a jsonb:='{"action":"approve","requestId":"91000000-0000-4000-8000-000000000003","productId":"91000000-0000-4000-8000-000000000002","expectedRevision":1,"manufacturer":"A09 fixture maker","partIdentity":"WIPER-TEST","make":"A09 fixture car","model":"A09 fixture model","engine":"A09ENG","variant":"A09VAR","yearFrom":2005,"yearTo":2014,"transmission":"AT","drivetrain":"2WD","variantReference":"https://example.test/vehicle","fitmentReference":"https://example.test/fitment","reviewReason":"Synthetic reviewed test only","confirmed":true}';r jsonb;
BEGIN
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);IF r->>'status'<>'ready' THEN RAISE EXCEPTION 'A09 wiper create returned %',r;END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a||'{"confirmed":false}')->>'status'<>'invalid' THEN RAISE EXCEPTION 'confirmation guard';END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a);
 IF r->>'status'<>'ready' OR r->'items'->0->>'status'<>'ACTIVE' OR r->'items'->0->>'revision'<>'2' THEN RAISE EXCEPTION 'approval %',r;END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a);IF r->'items'->0->>'revision'<>'2' THEN RAISE EXCEPTION 'approval replay';END IF;
 -- Deliberate contradictory vehicle identity: no new product link or side effects.
 p:=p||'{"requestId":"91000000-0000-4000-8000-000000000005","title":"Conflicting candidate"}';
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);
 IF r->>'status'<>'ready' THEN RAISE EXCEPTION 'second draft';END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a||'{"requestId":"91000000-0000-4000-8000-000000000006","productId":"91000000-0000-4000-8000-000000000005","yearTo":2015}');
 IF r->>'status'<>'conflict' OR r->>'reason'<>'variant conflict' THEN RAISE EXCEPTION 'variant conflict guard %',r;END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"reject","requestId":"91000000-0000-4000-8000-000000000007","productId":"91000000-0000-4000-8000-000000000005","expectedRevision":1,"reviewReason":"Synthetic contradiction"}');
 IF r->>'status'<>'ready' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') x WHERE x->>'id'='91000000-0000-4000-8000-000000000005' AND x->>'evidenceStatus'='REJECTED' AND x->>'status'='DRAFT') THEN RAISE EXCEPTION 'reject %',r;END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."VehicleVariant" WHERE code='A09VAR')<>1 OR (SELECT count(*) FROM scc."PartCompatibility" f JOIN scc."Part" p ON p.id=f."partId" WHERE p."normalizedCode"='WIPER-TEST')<>1 OR EXISTS(SELECT 1 FROM scc."Product" WHERE id='91000000-0000-4000-8000-000000000005' AND "partId" IS NOT NULL) OR (SELECT count(*) FROM scc."EvidenceSource" WHERE title IN ('Owner-reviewed vehicle identity','Owner-reviewed product fitment'))<>2 THEN RAISE EXCEPTION 'conflicting approval did not rollback';END IF;
END $t$;
UPDATE scc."Vehicle" SET "makeId"=(SELECT id FROM scc."VehicleMake" WHERE code='a09 fixture car'),"modelId"=(SELECT id FROM scc."VehicleModel" WHERE code='a09 fixture model'),"variantId"=(SELECT id FROM scc."VehicleVariant" WHERE code='A09VAR'),"modelYear"=2010,"enteredEngine"=NULL,"enteredTransmission"=NULL,"enteredDrivetrain"=NULL,"enteredVariant"=NULL WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"WIPER"}');
 IF r->>'variantKnown'<>'true' OR jsonb_array_length(r->'matches')<>1 OR r->'matches'->0->>'productId'<>'91000000-0000-4000-8000-000000000002' THEN RAISE EXCEPTION 'A09 actual native integration %',r;END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "modelYear"=2020 WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN
 IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"WIPER"}')->'matches')<>0 THEN RAISE EXCEPTION 'wrong year';END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "modelYear"=2010 WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','{"action":"disable","requestId":"91000000-0000-4000-8000-000000000004","productId":"91000000-0000-4000-8000-000000000002","expectedRevision":2}')->>'status'<>'ready' THEN RAISE EXCEPTION 'disable';END IF;
 IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"WIPER"}')->'matches')<>0 THEN RAISE EXCEPTION 'retired product matched';END IF;
END $t$;
RESET ROLE;
ROLLBACK;

-- A09 fluid approval must have both product and vehicle evidence; unknown quantity remains null.
BEGIN;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT '92000000-0000-4000-8000-000000000001',id,'OWNER','ACTIVE',date_trunc('milliseconds',transaction_timestamp()),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE p jsonb:='{"action":"create","requestId":"92000000-0000-4000-8000-000000000002","title":"Synthetic engine oil","category":"ENGINE_OIL","listingUrl":"https://example.test/oil","listingVariant":"Synthetic variant","imageUrl":"","fitmentNote":"Synthetic review fixture","sourceReference":"https://example.test/product","rightsNote":"Synthetic only"}';a jsonb:='{"action":"approve","requestId":"92000000-0000-4000-8000-000000000003","productId":"92000000-0000-4000-8000-000000000002","expectedRevision":1,"manufacturer":"A09 oil fixture","partIdentity":"OIL-TEST","make":"A09 oil car","model":"A09 oil model","engine":"A09OILENG","variant":"A09OILVAR","yearFrom":2005,"yearTo":2014,"transmission":"AT","drivetrain":"2WD","variantReference":"https://example.test/vehicle","fitmentReference":"https://example.test/fitment","reviewReason":"Synthetic reviewed test only","confirmed":true}';f jsonb:='{"specCode":"A09OILSPEC","viscosity":"SYNTH","standard":"SYNTH-STANDARD","requirementReference":"https://example.test/requirement","specReference":"https://example.test/spec","quantity":""}';r jsonb;
BEGIN
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',p);IF r->>'status'<>'ready' THEN RAISE EXCEPTION 'oil draft %',r;END IF;
 IF scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a)->>'status'<>'invalid' THEN RAISE EXCEPTION 'missing fluid proof';END IF;
 r:=scc.curated_products('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004',a||f);
 IF r->>'status'<>'ready' OR r->'items'->0->>'status'<>'ACTIVE' THEN RAISE EXCEPTION 'fluid approval %',r;END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "makeId"=(SELECT id FROM scc."VehicleMake" WHERE code='a09 oil car'),"modelId"=(SELECT id FROM scc."VehicleModel" WHERE code='a09 oil model'),"variantId"=(SELECT id FROM scc."VehicleVariant" WHERE code='A09OILVAR'),"modelYear"=2010,"enteredEngine"=NULL,"enteredTransmission"=NULL,"enteredDrivetrain"=NULL,"enteredVariant"=NULL WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}');
 IF r->>'variantKnown'<>'true' OR jsonb_array_length(r->'matches')<>1 OR r->'matches'->0->>'productId'<>'92000000-0000-4000-8000-000000000002' OR r->'requirements'->0->'quantity' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'fluid match %',r;END IF;
END $t$;
RESET ROLE;
UPDATE scc."EvidenceSource" SET "reviewStatus"='REJECTED' WHERE reference='https://example.test/spec';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}')->'matches')<>0 THEN RAISE EXCEPTION 'revoked oil spec matched';END IF;END $t$;
RESET ROLE;
ROLLBACK;
