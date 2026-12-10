-- Isolated DB only. Fixtures rolled back.
BEGIN;
DO $$
DECLARE
  u uuid := '10000000-0000-0000-0000-000000000001';
  g uuid := '10000000-0000-0000-0000-000000000002';
  v uuid := '10000000-0000-0000-0000-000000000003';
  v2 uuid := '10000000-0000-0000-0000-000000000004';
  p uuid := '10000000-0000-0000-0000-000000000005';
  p2 uuid := '10000000-0000-0000-0000-000000000006';
  cat uuid := '10000000-0000-0000-0000-000000000007';
  e uuid := '10000000-0000-0000-0000-000000000008';
  f uuid := '10000000-0000-0000-0000-000000000009';
  x uuid := '10000000-0000-0000-0000-000000000010';
BEGIN
  INSERT INTO scc."AppUser" (id,"authSubject","updatedAt") VALUES (u,u,now());
  INSERT INTO scc."Garage" (id,kind,name,"createdById","updatedAt") VALUES (g,'PERSONAL','CI fixture',u,now());
  INSERT INTO scc."Vehicle" (id,"garageId","updatedAt") VALUES (v,g,now()),(v2,g,now());
  INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (p,v,g,now(),now()),(p2,v2,g,now(),now());
  INSERT INTO scc."ExpenseCategory" (id,code,name,"updatedAt") VALUES (cat,'ci-fixture','CI fixture',now());
  INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,kind,"recordedById","idempotencyKey","updatedAt") VALUES (e,v,p,cat,now(),1500,'FUEL',u,'ci-expense',now());
  INSERT INTO scc."FuelRecord" (id,"vehicleId","periodId","expenseId","updatedAt") VALUES (f,v,p,e,now());
  BEGIN
    INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","updatedAt") VALUES (x,v,p,cat,now(),-1,u,now());
    RAISE EXCEPTION 'negative expense accepted';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS negative amount rejected'; END;
  BEGIN
    INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","idempotencyKey","updatedAt") VALUES (x,v,p,cat,now(),1,u,'ci-expense',now());
    RAISE EXCEPTION 'duplicate idempotency accepted';
  EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS idempotency duplicate rejected'; END;
  BEGIN
    INSERT INTO scc."Expense" (id,"vehicleId","periodId","categoryId","occurredAt",amount,"recordedById","updatedAt") VALUES (x,v,p2,cat,now(),1,u,now());
    RAISE EXCEPTION 'cross-vehicle ownership accepted';
  EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS cross-vehicle ownership rejected'; END;
  BEGIN
    INSERT INTO scc."FuelRecord" (id,"vehicleId","periodId","expenseId","updatedAt") VALUES (x,v2,p2,e,now());
    RAISE EXCEPTION 'duplicate expense link accepted';
  EXCEPTION WHEN unique_violation OR foreign_key_violation THEN RAISE NOTICE 'PASS duplicate/cross-vehicle fuel link rejected'; END;
  BEGIN
    INSERT INTO scc."VehicleOwnershipPeriod" (id,"vehicleId","garageId","startedAt","updatedAt") VALUES (x,v,g,now(),now());
    RAISE EXCEPTION 'second open ownership accepted';
  EXCEPTION WHEN unique_violation OR exclusion_violation THEN RAISE NOTICE 'PASS second open ownership rejected'; END;
  INSERT INTO scc."VehicleDocumentExpiry" (id,"vehicleId","periodId",type,"updatedAt") VALUES (x,v,p,'ROAD_TAX',now());
  BEGIN
    INSERT INTO scc."VehicleInsurancePolicy" (id,"vehicleId","periodId","expiryId",type,"updatedAt") VALUES (f,v,p,x,'VOLUNTARY_INSURANCE',now());
    RAISE EXCEPTION 'wrong compliance type accepted';
  EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS policy cannot bind tax record'; END;
  RAISE NOTICE 'PASS valid quick fuel expense and unknown expiry';
END $$;
SET CONSTRAINTS ALL IMMEDIATE;
ROLLBACK;
