-- SCC-A06-TOYOTA-522-20261211: bounded manufacturer STANDARD REFERENCE candidate.
-- NOT a migration, NOT auto-applied, NOT a severe-duty schedule. Live use requires
-- separately authorized catalogue publication and explicit reference-scope acceptance.
-- Execute only in a controlled transaction. No personal record or role mutation.
DO $catalog$
BEGIN
 IF EXISTS(SELECT 1 FROM scc."VehicleMake") OR EXISTS(SELECT 1 FROM scc."VehicleModel")
 OR EXISTS(SELECT 1 FROM scc."VehicleVariant") OR EXISTS(SELECT 1 FROM scc."MaintenanceRule")
 OR EXISTS(SELECT 1 FROM scc."MaintenanceRuleApplicability") THEN
  RAISE EXCEPTION 'first catalogue intake requires empty master/rule baseline; reconcile, do not replay';
 END IF;
 IF (SELECT count(*) FROM scc."MaintenanceTask" WHERE code='OIL_FILTER' AND status='ACTIVE')<>1 THEN
  RAISE EXCEPTION 'canonical OIL_FILTER task missing';
 END IF;
END $catalog$;
INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt",version,"rightsNote","reviewStatus","updatedAt") VALUES
 ('62522000-0000-4000-8000-000000000001','Fortuner 2.8 Legender 2WD 2020 — Toyota model selector 522','Toyota Customer Service Thailand / Toyota Motor Asia','https://aftersales.toyota.co.th/maintenance_lookup_all_duration?model=522&type=n ; https://www.toyota-asia.com/news/V18Q4kwo9j',statement_timestamp(),'SCC observation 2026-12-11; manufacturer revision not stated','Public factual model identity only; no reproduced catalogue or price list','VERIFIED',now()),
 ('62522000-0000-4000-8000-000000000002','Toyota oil filter standard replacement reference — model 522','Toyota Customer Service Thailand','https://aftersales.toyota.co.th/maintenance_lookup_all_duration?model=522&type=n ; https://aftersales.toyota.co.th/general-repair/maintenance/related-parts/oil-filter ; https://aftersales.toyota.co.th/general-repair/maintenance',statement_timestamp(),'SCC observation 2026-12-11; manufacturer revision not stated','Public factual interval; no severe-duty confirmation or publisher effective dates claimed','VERIFIED',now());
INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt") VALUES('62522000-0000-4000-8000-000000000003','TOYOTA','Toyota','ACTIVE',now());
INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt") VALUES('62522000-0000-4000-8000-000000000004','62522000-0000-4000-8000-000000000003','FORTUNER','Fortuner','ACTIVE',now());
INSERT INTO scc."VehicleVariant"(id,"modelId",code,market,"yearFrom","yearTo",transmission,drivetrain,"evidenceId",status,"updatedAt")
VALUES('62522000-0000-4000-8000-000000000005','62522000-0000-4000-8000-000000000004','2.8 Legender AT 2WD 2020','TH',2020,2020,'AT','2WD','62522000-0000-4000-8000-000000000001','ACTIVE',now());
INSERT INTO scc."MaintenanceRule"(id,"taskId",revision,"evidenceId","effectiveFrom","effectiveTo","kmInterval","monthInterval","triggerType","conditionNotes",status,"updatedAt")
SELECT '62522000-0000-4000-8000-000000000006',id,1,'62522000-0000-4000-8000-000000000002',NULL,NULL,10000,6,'EITHER',
 'รอบอ้างอิงมาตรฐานจาก Toyota Thailand สำหรับ Fortuner 2.8 Legender AT 2WD ปี 2020 เท่านั้น ไม่ได้ยืนยันรอบสำหรับการใช้งานหนักหรือทุกสภาพการใช้งาน ให้ยึดคู่มือรถและสภาพจริงหากต้องตรวจหรือเปลี่ยนก่อนรอบอ้างอิง','ACTIVE',now()
FROM scc."MaintenanceTask" WHERE code='OIL_FILTER';
INSERT INTO scc."MaintenanceRuleApplicability"(id,"ruleId","variantId","updatedAt") VALUES('62522000-0000-4000-8000-000000000007','62522000-0000-4000-8000-000000000006','62522000-0000-4000-8000-000000000005',now());
