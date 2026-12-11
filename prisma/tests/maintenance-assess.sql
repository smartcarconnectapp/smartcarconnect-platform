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
