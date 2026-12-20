\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
END $guard$;

CREATE TEMP TABLE ids AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() g,gen_random_uuid() org,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() m,gen_random_uuid() a,gen_random_uuid() att,gen_random_uuid() device,gen_random_uuid() share,gen_random_uuid() evt;
DO $seed$ DECLARE i ids%ROWTYPE; t timestamptz:=clock_timestamp(); BEGIN
 SELECT * INTO i FROM ids;
 INSERT INTO auth.users(id) VALUES(i.os),(i.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.ose,i.os),(i.dse,i.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.o,i.os,t),(i.d,i.ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'ORGANIZATION','B09 company loopback',i.o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(i.org,i.g,'Company fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(i.v,i.g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '1 hour',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),i.g,i.o,'OWNER',t-interval '1 hour',i.o,t),(i.m,i.g,i.d,'DRIVER',t-interval '1 hour',i.o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(i.a,i.m,i.g,i.d,i.v,i.p,i.o,t-interval '1 hour',i.g,t);
END $seed$;
DO $start$ DECLARE i ids%ROWTYPE; BEGIN
 SELECT * INTO i FROM ids;
 IF scc.b09_company_driver_issue_scope(i.os,i.ose,i.v,i.org,i.p,i.att,repeat('a',64)) IS DISTINCT FROM false OR
 scc.b09_company_driver_issue_scope(i.ds,i.dse,i.v,i.org,i.p,i.att,repeat('a',64)) IS DISTINCT FROM true OR
  scc.b09_durable_android_claim_route(i.att,repeat('a',64),i.device,repeat('b',64)) IS DISTINCT FROM i.device THEN RAISE EXCEPTION 'exact device enrollment failed'; END IF;
 IF scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.org,'{"consent":false,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.b09_company_phone_location_for_vehicle(i.device,repeat('c',64),'start',i.share,i.v,i.p,i.org,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.org,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'exact company start consent and credential checks failed'; END IF;
END $start$;
DO $receipt$ DECLARE i ids%ROWTYPE; body jsonb; BEGIN
 SELECT * INTO i FROM ids;
 body:=jsonb_build_object('eventId',i.evt,'occurredAt',to_char((clock_timestamp() AT TIME ZONE 'UTC'),'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1.234,'longitude',2.345,'accuracyMeters',12);
 IF scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'permit',i.share,i.v,i.p,i.org,'{}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'ingest',i.share,i.v,i.p,i.org,body) IS DISTINCT FROM '{"status":"ready","replayed":false}'::jsonb
 OR scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'ingest',i.share,i.v,i.p,i.org,body) IS DISTINCT FROM '{"status":"ready","replayed":true}'::jsonb
 THEN RAISE EXCEPTION 'permit, ingestion, or one receipt per event failed'; END IF;
END $receipt$;
DO $map$ DECLARE i ids%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO i FROM ids;
 j:=scc.b09_company_owner_location(i.os,i.ose,i.v,i.p,i.org);
 IF (j->>'status',j->>'sharingState',j#>>'{scope,scopeId}',(j#>>'{latest,latitude}')::numeric) IS DISTINCT FROM ('ready','sharing',i.org::text,1.234::numeric)
 OR scc.b09_company_owner_location(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_company_owner_location(i.os,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_company_owner_location(i.os,i.ose,i.v,i.p,gen_random_uuid()) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"sharing"}'::jsonb
 THEN RAISE EXCEPTION 'owner map projection or driver isolation failed'; END IF;
 IF has_function_privilege('scc_app_login','scc.b09_company_phone_location_for_vehicle(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b09_company_owner_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.b09_company_driver_issue_scope(uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected runtime grant'; END IF;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE id=i.a;
END $map$;
DO $closed$ DECLARE i ids%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO i FROM ids;
 j:=scc.b09_company_owner_location(i.os,i.ose,i.v,i.p,i.org);
 IF (j->>'status',j->>'sharingState',j->'latest') IS DISTINCT FROM ('ready','stopped','null'::jsonb)
 OR scc.b09_company_driver_location_for_vehicle(i.ds,i.dse,i.v,i.p,i.org) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'permit',i.share,i.v,i.p,i.org,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'stop',i.share,i.v,i.p,i.org,'{}')->>'sharingState' IS DISTINCT FROM 'stopped'
 OR (SELECT count(*) FROM scc."PersonalLocationPoint" WHERE "shareId"=i.share)<>1
 THEN RAISE EXCEPTION 'revoke, stop, point hiding or idempotence failed'; END IF;
END $closed$;
ROLLBACK;
SELECT 'PASS B09 company-only M44: consent, verified handset, receipt/idempotence, owner-only map, revoke, stop, closed grants' AS proof;
