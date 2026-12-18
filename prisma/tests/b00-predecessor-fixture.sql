-- B00 isolated upgrade fixture; intentionally persists in the disposable predecessor DB.
BEGIN;
INSERT INTO scc."AppUser"(id,"updatedAt") VALUES('b0000000-0000-4000-8000-000000000001',now());
INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES('b0000000-0000-4000-8000-000000000002','PERSONAL','B00 predecessor fixture','b0000000-0000-4000-8000-000000000001',now());
INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES('b0000000-0000-4000-8000-000000000003','b0000000-0000-4000-8000-000000000002',now());
INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES('b0000000-0000-4000-8000-000000000004','b0000000-0000-4000-8000-000000000003','b0000000-0000-4000-8000-000000000002',now()-interval '1 day',now());
INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","updatedAt") VALUES('b0000000-0000-4000-8000-000000000005','b0000000-0000-4000-8000-000000000003','b0000000-0000-4000-8000-000000000004',now(),1234,'MANUAL','b0000000-0000-4000-8000-000000000001',now());
COMMIT;
