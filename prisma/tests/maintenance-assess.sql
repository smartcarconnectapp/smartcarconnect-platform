-- A06 deterministic calculation and isolation fixture; no production rules.
DO $test$
BEGIN
 IF scc.maintenance_assess('TIME','2024-01-31',NULL,NULL,NULL,1,'2024-02-29')->>'state'<>'DUE' THEN RAISE EXCEPTION 'calendar clamp';END IF;
 IF scc.maintenance_assess('EITHER','2025-01-01',NULL,NULL,10000,12,'2026-01-01')->>'state'<>'DUE' THEN RAISE EXCEPTION 'either known due';END IF;
 IF scc.maintenance_assess('EITHER','2025-01-01',NULL,NULL,10000,12,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'missing distance';END IF;
 IF scc.maintenance_assess('DISTANCE','2025-01-01',1000,10500,10000,NULL,'2025-01-02')->>'state'<>'DUE_SOON' THEN RAISE EXCEPTION 'distance near';END IF;
 IF scc.maintenance_assess('DISTANCE','2025-01-01',1000,500,10000,NULL,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'decrease';END IF;
 IF scc.maintenance_assess('CONDITION',NULL,NULL,NULL,NULL,NULL,'2025-01-02')->>'state'<>'INSPECT' THEN RAISE EXCEPTION 'condition';END IF;
 IF scc.maintenance_assess(NULL,'2025-01-01',1000,10000,10000,12,'2025-01-02')->>'state'<>'UNKNOWN' THEN RAISE EXCEPTION 'missing rule';END IF;
END $test$;

BEGIN;
INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES('60000000-0000-4000-8000-000000000001','a06-fixture-make','Synthetic make','ACTIVE',now());
INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES('60000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000001','a06-fixture-model','Synthetic model','ACTIVE',now());
INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES('60000000-0000-4000-8000-000000000003','Synthetic test only','urn:ci:a06',now(),'VERIFIED',now());
INSERT INTO scc."VehicleVariant"(id,"modelId",code,market,"evidenceId",status,"updatedAt") VALUES('60000000-0000-4000-8000-000000000004','60000000-0000-4000-8000-000000000002','a06-fixture-variant','TH','60000000-0000-4000-8000-000000000003','ACTIVE',now());
UPDATE scc."Vehicle" SET "makeId"='60000000-0000-4000-8000-000000000001',"modelId"='60000000-0000-4000-8000-000000000002',"variantId"='60000000-0000-4000-8000-000000000004' WHERE id='20000000-0000-4000-8000-000000000004';
INSERT INTO scc."MaintenanceRule"(id,"taskId",revision,"evidenceId","monthInterval","triggerType",status,"updatedAt") SELECT '60000000-0000-4000-8000-000000000005',id,1,'60000000-0000-4000-8000-000000000003',1,'TIME','ACTIVE',now() FROM scc."MaintenanceTask" WHERE code='ENGINE_OIL';
INSERT INTO scc."MaintenanceRuleApplicability"(id,"ruleId","variantId","updatedAt") VALUES(gen_random_uuid(),'60000000-0000-4000-8000-000000000005','60000000-0000-4000-8000-000000000004',now());
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE r jsonb;x jsonb;
BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'code'='ENGINE_OIL';
 IF x->>'state' IS DISTINCT FROM 'DUE' OR x->>'dueDate' IS DISTINCT FROM '2025-05-02' OR x->>'ruleRevision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'verified exact rule with explicit completion failed: %',x;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'code'<>'ENGINE_OIL' AND j->>'state'<>'UNKNOWN') THEN RAISE EXCEPTION 'unmatched rule leaked';END IF;
END $t$;
RESET ROLE;
UPDATE scc."EvidenceSource" SET "reviewStatus"='REJECTED' WHERE id='60000000-0000-4000-8000-000000000003';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE r jsonb;
BEGIN
 r:=scc.personal_maintenance('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"action":"list"}');
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'state'<>'UNKNOWN' OR j->>'dueDate' IS NOT NULL OR j->>'dueKm' IS NOT NULL) THEN RAISE EXCEPTION 'rejected evidence retained due target';END IF;
END $t$;
RESET ROLE;
ROLLBACK;

-- A08 isolated synthetic vehicle-product fitment only; no commercial or real-world fitment claims.
BEGIN;
INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt") VALUES
 ('80000000-0000-4000-8000-000000000001','Synthetic A08 source','urn:ci:a08',now(),'VERIFIED',now()),
 ('80000000-0000-4000-8000-000000000002','Synthetic A08 conflicting source','urn:ci:a08:conflict',now(),'VERIFIED',now());
INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES('80000000-0000-4000-8000-000000000003','a08-test','Synthetic make','ACTIVE',now());
INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES('80000000-0000-4000-8000-000000000004','80000000-0000-4000-8000-000000000003','a08-test','Synthetic model','ACTIVE',now());
INSERT INTO scc."Engine"(id,"makeId",code,"evidenceId","updatedAt") VALUES('80000000-0000-4000-8000-000000000005','80000000-0000-4000-8000-000000000003','SYNTH-ENGINE','80000000-0000-4000-8000-000000000001',now());
INSERT INTO scc."VehicleVariant"(id,"modelId","engineId",code,market,"yearFrom","yearTo","evidenceId",status,"updatedAt") VALUES
 ('80000000-0000-4000-8000-000000000006','80000000-0000-4000-8000-000000000004','80000000-0000-4000-8000-000000000005','A','TH',2005,2015,'80000000-0000-4000-8000-000000000001','ACTIVE',now()),
 ('80000000-0000-4000-8000-000000000007','80000000-0000-4000-8000-000000000004','80000000-0000-4000-8000-000000000005','B','TH',2005,2015,'80000000-0000-4000-8000-000000000001','ACTIVE',now());
UPDATE scc."Vehicle" SET "makeId"='80000000-0000-4000-8000-000000000003',"modelId"='80000000-0000-4000-8000-000000000004',"variantId"='80000000-0000-4000-8000-000000000006',"modelYear"=2008,"enteredEngine"=NULL,"enteredVariant"=NULL,"enteredTransmission"=NULL,"enteredDrivetrain"=NULL WHERE id='20000000-0000-4000-8000-000000000004';
INSERT INTO scc."Manufacturer"(id,code,name,"updatedAt") VALUES('80000000-0000-4000-8000-000000000008','A08_TEST','Synthetic manufacturer',now());
INSERT INTO scc."Part"(id,"manufacturerId","categoryId","partCode","normalizedCode",name,kind,status,"updatedAt")
 SELECT '80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000008',id,'TEST-1','TEST1','Synthetic filter','AFTERMARKET','ACTIVE',now() FROM scc."PartCategory" WHERE code='OIL_FILTER';
INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId","verificationStatus","verifiedAt","updatedAt") VALUES('80000000-0000-4000-8000-000000000010','80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000006','80000000-0000-4000-8000-000000000001','VERIFIED',now(),now());
INSERT INTO scc."Product"(id,title,"partId","partEvidenceId","partVerificationStatus",status,"updatedAt") VALUES
 ('80000000-0000-4000-8000-000000000011','Synthetic selected listing identity','80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000001','VERIFIED','ACTIVE',now()),
 ('80000000-0000-4000-8000-000000000012','Synthetic unverified listing identity',NULL,NULL,'UNVERIFIED','DRAFT',now()),
 ('80000000-0000-4000-8000-000000000013','Synthetic retired listing identity','80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000001','VERIFIED','RETIRED',now());
DO $t$ BEGIN
 BEGIN
  UPDATE scc."Product" SET "partId"='80000000-0000-4000-8000-000000000009',"partEvidenceId"='80000000-0000-4000-8000-000000000001' WHERE id='80000000-0000-4000-8000-000000000012';
  RAISE EXCEPTION 'A08 unverified part link permitted';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM NOT LIKE '%product_fitment_evidence%' THEN RAISE;END IF;
 END;
END $t$;
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN
 r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}');
 IF r->>'variantKnown' IS DISTINCT FROM 'true' OR jsonb_array_length(r->'matches')<>1 OR r->'matches'->0->>'productId'<>'80000000-0000-4000-8000-000000000011' THEN RAISE EXCEPTION 'A08 exact match failed: %',r;END IF;
 IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"WIPER"}')->'matches')<>0 THEN RAISE EXCEPTION 'A08 wrong category';END IF;
 IF scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000099','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}')->>'status'<>'denied' THEN RAISE EXCEPTION 'A08 dead session';END IF;
 IF has_table_privilege(current_user,'scc."Product"','SELECT') OR has_table_privilege(current_user,'scc."PartCompatibility"','INSERT') THEN RAISE EXCEPTION 'A08 broad grant';END IF;
END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "variantId"='80000000-0000-4000-8000-000000000007' WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}')->'matches')<>0 THEN RAISE EXCEPTION 'A08 wrong variant';END IF;END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "variantId"='80000000-0000-4000-8000-000000000006',"modelYear"=2020 WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}');IF r->>'variantKnown'<>'false' OR jsonb_array_length(r->'matches')<>0 THEN RAISE EXCEPTION 'A08 wrong year';END IF;END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "modelYear"=2008 WHERE id='20000000-0000-4000-8000-000000000004';
INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId","verificationStatus",conditions,"updatedAt") VALUES('80000000-0000-4000-8000-000000000014','80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000006','80000000-0000-4000-8000-000000000002','UNVERIFIED','Requires further check',now());
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}')->'matches')<>0 THEN RAISE EXCEPTION 'A08 conflicting evidence';END IF;END $t$;
RESET ROLE;
DELETE FROM scc."PartCompatibility" WHERE id='80000000-0000-4000-8000-000000000014';
-- One canonical part can have independently verified compatibility with more than one variant.
INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId","verificationStatus","verifiedAt","updatedAt") VALUES('80000000-0000-4000-8000-000000000015','80000000-0000-4000-8000-000000000009','80000000-0000-4000-8000-000000000007','80000000-0000-4000-8000-000000000001','VERIFIED',now(),now());
UPDATE scc."Vehicle" SET "variantId"='80000000-0000-4000-8000-000000000007' WHERE id='20000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}')->'matches')<>1 THEN RAISE EXCEPTION 'A08 shared part second variant';END IF;END $t$;
RESET ROLE;
UPDATE scc."Vehicle" SET "variantId"='80000000-0000-4000-8000-000000000006' WHERE id='20000000-0000-4000-8000-000000000004';
INSERT INTO scc."Part"(id,"manufacturerId","categoryId","partCode","normalizedCode",name,kind,status,"updatedAt")
 SELECT '80000000-0000-4000-8000-000000000016','80000000-0000-4000-8000-000000000008',id,'TEST-OIL','TESTOIL','Synthetic oil','AFTERMARKET','ACTIVE',now() FROM scc."PartCategory" WHERE code='ENGINE_OIL';
INSERT INTO scc."PartCompatibility"(id,"partId","variantId","evidenceId","verificationStatus","verifiedAt","updatedAt") VALUES('80000000-0000-4000-8000-000000000017','80000000-0000-4000-8000-000000000016','80000000-0000-4000-8000-000000000006','80000000-0000-4000-8000-000000000001','VERIFIED',now(),now());
INSERT INTO scc."Product"(id,title,"partId","partEvidenceId","partVerificationStatus",status,"updatedAt") VALUES('80000000-0000-4000-8000-000000000018','Synthetic oil identity','80000000-0000-4000-8000-000000000016','80000000-0000-4000-8000-000000000001','VERIFIED','ACTIVE',now());
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}');IF jsonb_array_length(r->'matches')<>0 OR jsonb_array_length(r->'requirements')<>0 THEN RAISE EXCEPTION 'A08 missing fluid requirement';END IF;END $t$;
RESET ROLE;
INSERT INTO scc."LubricantSpecification"(id,code,"fluidType",viscosity,standard,"updatedAt") VALUES('80000000-0000-4000-8000-000000000019','A08_SYNTH_SPEC','ENGINE_OIL','SYNTH-VISCOSITY','SYNTH-STANDARD',now());
INSERT INTO scc."LubricantRequirement"(id,"variantId","taskId","specificationId","evidenceId",quantity,unit,"verificationStatus","updatedAt") SELECT '80000000-0000-4000-8000-000000000020','80000000-0000-4000-8000-000000000006',id,'80000000-0000-4000-8000-000000000019','80000000-0000-4000-8000-000000000001',NULL,'L','VERIFIED',now() FROM scc."MaintenanceTask" WHERE code='ENGINE_OIL';
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}');IF jsonb_array_length(r->'matches')<>0 OR jsonb_array_length(r->'requirements')<>1 OR r->'requirements'->0->'quantity' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'A08 unproved oil spec or invented quantity: %',r;END IF;END $t$;
RESET ROLE;
INSERT INTO scc."PartLubricantSpecification"(id,"partId","specificationId","evidenceId","verificationStatus","updatedAt") VALUES('80000000-0000-4000-8000-000000000021','80000000-0000-4000-8000-000000000016','80000000-0000-4000-8000-000000000019','80000000-0000-4000-8000-000000000001','VERIFIED',now());
SET LOCAL ROLE scc_app_login;
DO $t$ DECLARE r jsonb;BEGIN r:=scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}');IF jsonb_array_length(r->'matches')<>1 OR r->'matches'->0->>'productId'<>'80000000-0000-4000-8000-000000000018' THEN RAISE EXCEPTION 'A08 verified lubricant spec: %',r;END IF;END $t$;
RESET ROLE;
INSERT INTO scc."PartLubricantSpecification"(id,"partId","specificationId","evidenceId","verificationStatus","updatedAt") VALUES('80000000-0000-4000-8000-000000000022','80000000-0000-4000-8000-000000000016','80000000-0000-4000-8000-000000000019','80000000-0000-4000-8000-000000000002','REJECTED',now());
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"ENGINE_OIL"}')->'matches')<>0 THEN RAISE EXCEPTION 'A08 conflicting oil spec';END IF;END $t$;
RESET ROLE;
UPDATE scc."EvidenceSource" SET "reviewStatus"='REJECTED' WHERE id='80000000-0000-4000-8000-000000000001';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF jsonb_array_length(scc.personal_product_matches('00000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','{"category":"OIL_FILTER"}')->'matches')<>0 THEN RAISE EXCEPTION 'A08 revoked evidence';END IF;END $t$;
RESET ROLE;
ROLLBACK;
