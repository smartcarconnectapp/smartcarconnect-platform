\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
CREATE TEMP TABLE m91company AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() g,gen_random_uuid() org,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() device,gen_random_uuid() share,gen_random_uuid() baseline;
GRANT SELECT ON m91company TO scc_app_login;
DO $seed$
DECLARE i m91company%ROWTYPE; t timestamptz:=clock_timestamp(); j jsonb;
BEGIN
 SELECT * INTO i FROM m91company;
 INSERT INTO auth.users(id) VALUES(i.os),(i.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.ose,i.os),(i.dse,i.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.o,i.os,t),(i.d,i.ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'ORGANIZATION','Mileage fixture company',i.o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(i.org,i.g,'Mileage fixture company','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(i.v,i.g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '2 hours',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),i.g,i.o,'OWNER',t-interval '2 hours',i.o,t),(gen_random_uuid(),i.g,i.d,'DRIVER',t-interval '2 hours',i.o,t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(i.device,i.d,repeat('d',64),t-interval '1 day',t+interval '1 day');
 j:=scc.personal_usage(i.os,i.ose,i.v,jsonb_build_object('action','odometer','requestId',i.baseline,'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','120000'));
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company actual %',j; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt") VALUES(i.share,i.v,i.p,i.g,i.d,i.device,t-interval '30 minutes',t-interval '20 minutes',t-interval '25 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(i.share,t-interval '30 minutes',1);
 FOR k IN 0..3 LOOP
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(i.share,gen_random_uuid(),t-interval '29 minutes'+k*interval '15 seconds',t-interval '28 minutes',t+interval '6 days',15.0+k*.002,100.0,5);
 END LOOP;
END $seed$;
SET LOCAL ROLE scc_app_login;
DO $verify$ DECLARE i m91company%ROWTYPE; j jsonb;
BEGIN
 SELECT * INTO i FROM m91company;
 j:=scc.gps_mileage_estimate_v1(i.os,i.ose,i.v,i.p,i.baseline);
 IF j->>'status' IS DISTINCT FROM 'ready' OR j->>'estimatedKm' IS DISTINCT FROM '120001' THEN RAISE EXCEPTION 'company owner mileage %',j; END IF;
 IF scc.gps_mileage_estimate_v1(i.ds,i.dse,i.v,i.p,i.baseline)->>'status' IS DISTINCT FROM 'denied' OR scc.gps_mileage_estimate_v1(i.os,i.dse,i.v,i.p,i.baseline)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'company driver/session isolation failed'; END IF;
 IF has_function_privilege(current_user,'scc.gps_mileage_finalize_v1()','EXECUTE') OR has_table_privilege(current_user,'scc.gps_mileage_round_v1','SELECT') THEN RAISE EXCEPTION 'app can access private aggregate internals'; END IF;
END $verify$;
RESET ROLE;
DO $revoked$ DECLARE i m91company%ROWTYPE; BEGIN
 SELECT * INTO i FROM m91company;
 UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "garageId"=i.g AND "userId"=i.o;
 IF scc.gps_mileage_estimate_v1(i.os,i.ose,i.v,i.p,i.baseline)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked owner read remains'; END IF;
END $revoked$;
ROLLBACK;
SELECT 'M91_COMPANY_OWNER_RUNTIME_SCOPE_PASS';