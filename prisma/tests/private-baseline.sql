-- Actual database boundary checks, disposable CI only.
BEGIN;
DO $$
DECLARE
 u uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid();
 p uuid:=gen_random_uuid(); cat uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 f uuid:=gen_random_uuid();
BEGIN
 INSERT INTO scc."AppUser" (id,"authSubject","updatedAt") VALUES (u,u,now());
 INSERT INTO scc."Garage" (id,kind,name,"createdById","updatedAt") VALUES (g,'PERSONAL','fixture',u,now());
 INSERT INTO scc."Vehicle" (id,"garageId","updatedAt") VALUES (v,g,now());
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","endedAt","updatedAt") VALUES (p,v,g,'2025-01-01','2025-06-01',now());
 BEGIN
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","endedAt","updatedAt") VALUES (gen_random_uuid(),v,g,'2025-04-01','2025-07-01',now());
 RAISE EXCEPTION 'overlapping closed periods accepted';
 EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'PASS historical ownership overlap rejected'; END;
 INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (gen_random_uuid(),v,g,'2025-06-01',now());
 RAISE NOTICE 'PASS adjacent ownership periods accepted';
 INSERT INTO scc."ExpenseCategory" (id,code,name,"updatedAt") VALUES (cat,'baseline-boundary','fixture',now());
 INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,kind,"recordedById","updatedAt") VALUES (e,v,p,cat,'2025-03-01',1000,'FUEL',u,now());
 INSERT INTO scc."FuelRecord" (id,"vehicleId","periodId","expenseId","updatedAt") VALUES (f,v,p,e,now());
 BEGIN
 INSERT INTO scc."ChargingRecord" (id,"vehicleId","periodId","expenseId","updatedAt") VALUES (gen_random_uuid(),v,p,e,now());
 RAISE EXCEPTION 'cross-subtype double link accepted';
 EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS incompatible second subtype rejected'; END;
 SET CONSTRAINTS ALL IMMEDIATE;
 RAISE NOTICE 'PASS complete typed expense accepted';
 SET CONSTRAINTS ALL DEFERRED;
 BEGIN
 INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,kind,"recordedById","updatedAt") VALUES (gen_random_uuid(),v,p,cat,'2025-03-01',1,'FUEL',u,now());
 SET CONSTRAINTS ALL IMMEDIATE;
 RAISE EXCEPTION 'missing typed detail accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS missing typed detail rejected'; END;
 BEGIN
 DELETE FROM scc."FuelRecord" WHERE id=f;
 SET CONSTRAINTS ALL IMMEDIATE;
 RAISE EXCEPTION 'orphan typed expense accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS deletion of required detail rejected'; END;
END $$;
SET CONSTRAINTS ALL IMMEDIATE;
DO $$
DECLARE r text; t record;
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity)<>130 THEN RAISE EXCEPTION 'RLS inventory'; END IF;
 FOR r IN SELECT rolname FROM pg_roles WHERE rolname=ANY(ARRAY['anon','authenticated','service_role','scc_runtime']) LOOP
   IF has_schema_privilege(r,'scc','USAGE') OR has_schema_privilege(r,'scc','CREATE') THEN RAISE EXCEPTION 'schema grant to %',r; END IF;
   FOR t IN SELECT c.oid FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP
     IF has_table_privilege(r,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'table grant to %',r; END IF;
   END LOOP;
   EXECUTE format('SET LOCAL ROLE %I',r);
   BEGIN
     PERFORM 1 FROM scc."Expense";
     RAISE EXCEPTION 'unintended direct data access by %',r;
   EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS direct access denied for %',r; END;
   RESET ROLE;
 END LOOP;
END $$;
ROLLBACK;
