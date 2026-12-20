\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
END $guard$;

CREATE TEMP TABLE ids AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() g,gen_random_uuid() org,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() m,gen_random_uuid() a,gen_random_uuid() att,gen_random_uuid() device,gen_random_uuid() share;
DO $seed$ DECLARE i ids%ROWTYPE; t timestamptz:=clock_timestamp(); BEGIN
 SELECT * INTO i FROM ids;
 INSERT INTO auth.users(id) VALUES(i.os),(i.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.ose,i.os),(i.dse,i.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.o,i.os,t),(i.d,i.ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'ORGANIZATION','B09 company status fixture',i.o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(i.org,i.g,'Company fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(i.v,i.g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '1 hour',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),i.g,i.o,'OWNER',t-interval '1 hour',i.o,t),(i.m,i.g,i.d,'DRIVER',t-interval '1 hour',i.o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(i.a,i.m,i.g,i.d,i.v,i.p,i.o,t-interval '1 hour',i.g,t);
END $seed$;
DO $prepare$ DECLARE i ids%ROWTYPE; BEGIN
 SELECT * INTO i FROM ids;
 IF scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"stopped"}'::jsonb OR
    scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.g) IS DISTINCT FROM '{"status":"denied"}'::jsonb OR
    scc.b09_company_driver_location_for_vehicle(i.os,i.ose,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"stopped"}'::jsonb OR
    scc.b09_company_driver_location_for_vehicle(i.ds,i.ose,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb OR
    scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,gen_random_uuid(),i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'driver organization/session/ownership period scope mismatch'; END IF;
 IF scc.b09_durable_android_issue_scope(i.ds,i.dse,i.v,'COMPANY',i.org,i.p,NULL,i.att,repeat('a',64)) IS DISTINCT FROM true OR
  scc.b09_durable_android_claim_route(i.att,repeat('a',64),i.device,repeat('b',64)) IS DISTINCT FROM i.device THEN RAISE EXCEPTION 'exact device enrollment failed'; END IF;
END $prepare$;
DO $start$ DECLARE i ids%ROWTYPE; BEGIN
 SELECT * INTO i FROM ids;
 IF scc.b09_company_phone_location(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.g,i.a,'{"consent":true,"permission":true}') ->> 'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'exact writer admission failed'; END IF;
END $start$;
DO $status$ DECLARE i ids%ROWTYPE; BEGIN
 SELECT * INTO i FROM ids;
 IF scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"sharing"}'::jsonb THEN RAISE EXCEPTION 'point-free sharing status failed'; END IF;
 IF has_function_privilege('scc_app_login','scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b09_company_driver_location_for_vehicle(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.b09_company_phone_location_with_authority(uuid,text,text,uuid,uuid,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected runtime grant'; END IF;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE id=i.a;
 IF scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb OR
 scc.b09_company_phone_location(i.device,repeat('b',64),'permit',i.share,i.v,i.p,i.g,i.a,'{}')->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'revocation ignored'; END IF;
 IF scc.b09_company_phone_location(i.device,repeat('b',64),'stop',i.share,i.v,i.p,i.g,i.a,'{}')->>'sharingState' IS DISTINCT FROM 'stopped' THEN RAISE EXCEPTION 'same driver handset cannot stop'; END IF;
END $status$;
ROLLBACK;
SELECT 'PASS company driver status, exact company+vehicle+period, real M44 identity, revoked denial, local Stop, no runtime grants' AS proof;
