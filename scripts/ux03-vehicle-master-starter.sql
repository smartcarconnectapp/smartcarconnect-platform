-- UX03 #73. Reviewed factual names only; no prices, images, manuals or marketing copy.
-- Source URLs observed 2026-12-14; coverage is not a claim of production years or parts compatibility.
-- Candidate data import, not a migration, not invoked automatically. Run only in approved isolated/DEV delivery route.
BEGIN;
CREATE TEMP TABLE ux03_vehicle_names(make_code text,make_name text,model_code text,model_name text,source_url text,PRIMARY KEY(make_code,model_code)) ON COMMIT DROP;
INSERT INTO ux03_vehicle_names VALUES
('toyota','Toyota','yaris-ativ','Yaris ATIV','https://www.toyota.co.th/grade'),
('toyota','Toyota','corolla-altis','Corolla Altis','https://www.toyota.co.th/grade'),
('toyota','Toyota','fortuner','Fortuner','https://www.toyota.co.th/grade'),
('toyota','Toyota','hilux-champ','Hilux Champ','https://www.toyota.co.th/grade'),
('toyota','Toyota','hilux-vigo','Hilux Vigo','https://aftersales.toyota.co.th/ecopack/packages'),
('honda','Honda','city','City','https://www.honda.co.th/models'),
('honda','Honda','city-hatchback','City Hatchback','https://www.honda.co.th/models'),
('honda','Honda','civic','Civic','https://www.honda.co.th/models'),
('honda','Honda','cr-v','CR-V','https://www.honda.co.th/models'),
('honda','Honda','hr-v','HR-V','https://www.honda.co.th/models'),
('honda','Honda','accord','Accord','https://www.honda.co.th/models'),
('honda','Honda','wr-v','WR-V','https://www.honda.co.th/models'),
('honda','Honda','br-v','BR-V','https://www.honda.co.th/models'),
('honda','Honda','e-n1','e:N1','https://www.honda.co.th/models'),
('honda','Honda','e-n2','e:N2','https://www.honda.co.th/models'),
('honda','Honda','step-wgn','STEP WGN','https://www.honda.co.th/models'),
('isuzu','Isuzu','d-max','D-MAX','https://www.isuzu-tis.com/service/owners-manual'),
('isuzu','Isuzu','mu-x','MU-X','https://www.isuzu-tis.com/service/owners-manual'),
('mitsubishi','Mitsubishi','triton','Triton','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','pajero-sport','Pajero Sport','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','attrage','Attrage','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','mirage','Mirage','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','xpander','Xpander','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','xpander-cross','Xpander Cross','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','xforce','Xforce','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('mitsubishi','Mitsubishi','outlander','Outlander','https://www.mitsubishi-motors.co.th/en/after-sales/promotion-and-other-services/owner-manual'),
('ford','Ford','ranger','Ranger','https://www.ford.co.th/buying/price-list/'),
('ford','Ford','everest','Everest','https://www.ford.co.th/buying/price-list/'),
('mazda','Mazda','mazda2','Mazda2','https://www.mazda.co.th/en/owner-manual'),
('mazda','Mazda','cx-3','CX-3','https://www.mazda.co.th/en/owner-manual'),
('mazda','Mazda','cx-30','CX-30','https://www.mazda.co.th/en/owner-manual'),
('mazda','Mazda','bt-50','BT-50','https://www.mazda.co.th/en/cars/new-mazda-bt50/spec'),
('nissan','Nissan','almera','Almera','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','navara','Navara','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','kicks','Kicks','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','x-trail','X-Trail','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','serena','Serena','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','terra','Terra','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','leaf','Leaf','https://en.nissan.co.th/vehicles/all-models.html'),
('nissan','Nissan','march','March','https://en.nissan.co.th/news/MotorShow.html'),
('suzuki','Suzuki','swift','Swift','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','ciaz','Ciaz','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','celerio','Celerio','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','ertiga','Ertiga','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','carry','Carry','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','jimny','Jimny','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','sx4','SX4','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','xl7','XL7','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','fronx','Fronx','https://www.suzuki.co.th/services/usermanual'),
('suzuki','Suzuki','e-vitara','e Vitara','https://www.suzuki.co.th/services/usermanual'),
('byd','BYD','atto-3','Atto 3','https://www.byd.com/en-th/index'),
('byd','BYD','dolphin','Dolphin','https://www.byd.com/en-th/index'),
('byd','BYD','seal','Seal','https://www.byd.com/en-th/car/seal'),
('byd','BYD','sealion-6','Sealion 6','https://www.byd.com/en-th/index'),
('byd','BYD','sealion-7','Sealion 7','https://www.byd.com/en-th/index'),
('byd','BYD','m6','M6','https://www.byd.com/en-th/index');
-- No reactivation or overwrite of curated rows; fail on identity collisions instead.
INSERT INTO scc."VehicleMake"(id,code,name,status,"updatedAt")
 SELECT gen_random_uuid(),x.make_code,x.make_name,'ACTIVE',now() FROM (SELECT DISTINCT make_code,make_name FROM ux03_vehicle_names) x
 WHERE NOT EXISTS(SELECT 1 FROM scc."VehicleMake" m WHERE lower(regexp_replace(m.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.make_name,'[^a-zA-Z0-9]','','g')))
 ON CONFLICT(code) DO NOTHING;
DO $check$ BEGIN
 IF EXISTS(SELECT 1 FROM ux03_vehicle_names x WHERE (SELECT count(*) FROM scc."VehicleMake" m WHERE lower(regexp_replace(m.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.make_name,'[^a-zA-Z0-9]','','g')) AND m.status='ACTIVE')<>1) THEN RAISE EXCEPTION 'UX03 ambiguous/inactive make';END IF;
END $check$;
INSERT INTO scc."VehicleModel"(id,"makeId",code,name,status,"updatedAt")
 SELECT gen_random_uuid(),m.id,x.model_code,x.model_name,'ACTIVE',now() FROM ux03_vehicle_names x JOIN scc."VehicleMake" m ON lower(regexp_replace(m.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.make_name,'[^a-zA-Z0-9]','','g')) AND m.status='ACTIVE'
 WHERE NOT EXISTS(SELECT 1 FROM scc."VehicleModel" v WHERE v."makeId"=m.id AND lower(regexp_replace(v.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.model_name,'[^a-zA-Z0-9]','','g')))
 ON CONFLICT("makeId",code) DO NOTHING;
DO $check$ BEGIN
 IF EXISTS(SELECT 1 FROM ux03_vehicle_names x WHERE (SELECT count(*) FROM scc."VehicleModel" v JOIN scc."VehicleMake" m ON m.id=v."makeId" WHERE lower(regexp_replace(m.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.make_name,'[^a-zA-Z0-9]','','g')) AND lower(regexp_replace(v.name,'[^a-zA-Z0-9]','','g'))=lower(regexp_replace(x.model_name,'[^a-zA-Z0-9]','','g')) AND v.status='ACTIVE' AND m.status='ACTIVE')<>1) THEN RAISE EXCEPTION 'UX03 ambiguous/inactive model';END IF;
END $check$;
-- Exact Thai-market 26MY Nissan Almera grades: manufacturer launch explicitly names E/EL/V/VL CVT.
-- Manufacturer specifications list HRA0 999 cc gasoline, CVT and FWD for the four grades.
-- No other years are inferred. No part compatibility rows are created.
DO $variant$
DECLARE mk uuid; md uuid; en uuid; ev uuid:='755a6f01-3c71-4b2d-a27c-530000000001'; g text;
BEGIN
 SELECT id INTO STRICT mk FROM scc."VehicleMake" WHERE lower(name)='nissan' AND status='ACTIVE';
 SELECT id INTO STRICT md FROM scc."VehicleModel" WHERE "makeId"=mk AND lower(name)='almera' AND status='ACTIVE';
 INSERT INTO scc."EvidenceSource"(id,title,publisher,reference,"observedAt",version,"rightsNote","reviewStatus","updatedAt")
 VALUES(ev,'Nissan Thailand Almera 26MY grade and specifications','Nissan Motor (Thailand)','https://en.nissan.co.th/news/nissan-almera-26my-arrives-with-euro-6-emission-standard.html ; https://www.nissan.co.th/vehicles/new-vehicles/new-almera/specifications.html','2026-12-14T00:00:00Z','26MY TH','Factual identifiers and specifications only; no source media copied.','VERIFIED',now()) ON CONFLICT(id) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM scc."EvidenceSource" WHERE id=ev AND "reviewStatus"='VERIFIED' AND version='26MY TH' AND publisher='Nissan Motor (Thailand)' AND reference='https://en.nissan.co.th/news/nissan-almera-26my-arrives-with-euro-6-emission-standard.html ; https://www.nissan.co.th/vehicles/new-vehicles/new-almera/specifications.html') THEN RAISE EXCEPTION 'UX03 evidence collision';END IF;
 INSERT INTO scc."Engine"(id,"makeId",code,"fuelType","displacementCc","evidenceId","updatedAt")
 VALUES(gen_random_uuid(),mk,'HRA0','GASOLINE',999,ev,now()) ON CONFLICT("makeId",code) DO NOTHING;
 SELECT id INTO STRICT en FROM scc."Engine" WHERE "makeId"=mk AND code='HRA0' AND "fuelType"='GASOLINE' AND "displacementCc"=999;
 FOREACH g IN ARRAY ARRAY['E CVT','EL CVT','V CVT','VL CVT'] LOOP
  INSERT INTO scc."VehicleVariant"(id,"modelId","engineId",code,market,"yearFrom","yearTo",transmission,drivetrain,"evidenceId",status,"updatedAt")
  VALUES(gen_random_uuid(),md,en,'2026 '||g,'TH',2026,2026,'CVT','FWD',ev,'ACTIVE',now()) ON CONFLICT("modelId",market,code) DO NOTHING;
  IF NOT EXISTS(SELECT 1 FROM scc."VehicleVariant" v WHERE v."modelId"=md AND v.code='2026 '||g AND v.market='TH' AND v."yearFrom"=2026 AND v."yearTo"=2026 AND v."engineId"=en AND v.transmission='CVT' AND v.drivetrain='FWD' AND v."evidenceId"=ev AND v.status='ACTIVE') THEN RAISE EXCEPTION 'UX03 variant collision'; END IF;
 END LOOP;
END $variant$;
COMMIT;
