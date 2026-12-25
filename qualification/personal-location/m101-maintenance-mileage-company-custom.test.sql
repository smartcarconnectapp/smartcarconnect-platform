\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only';END IF;END $guard$;
CREATE TEMP TABLE m101company AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() g,gen_random_uuid() org,gen_random_uuid() v,gen_random_uuid() p;
DO $seed$
DECLARE i m101company%ROWTYPE;t timestamptz:=statement_timestamp();j jsonb; x jsonb;
BEGIN
 SELECT * INTO i FROM m101company;
 INSERT INTO auth.users(id) VALUES(i.os),(i.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.ose,i.os),(i.dse,i.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.o,i.os,t),(i.d,i.ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'ORGANIZATION','M101 fixture company',i.o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(i.org,i.g,'M101 fixture company','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId",nickname,"updatedAt") VALUES(i.v,i.g,'Company fixture',t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '2 days',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),i.g,i.o,'OWNER',t-interval '2 days',i.o,t),(gen_random_uuid(),i.g,i.d,'DRIVER',t-interval '2 days',i.o,t);
 j:=scc.personal_services(i.os,i.ose,i.v,jsonb_build_object('action','record','requestId',gen_random_uuid(),'performedAt',to_char((t-interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','custom gear filter','odometerKm','119000','tasks','[]'::jsonb,'customIntervalKm','1000'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'custom company record %',j;END IF;
 j:=scc.personal_usage(i.os,i.ose,i.v,jsonb_build_object('action','odometer','requestId',gen_random_uuid(),'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','119050'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'company actual %',j;END IF;
 j:=scc.personal_maintenance(i.os,i.ose,i.v,jsonb_build_object('action','setPlan','requestId',gen_random_uuid(),'taskCode','ENGINE_OIL','expectedRevision','0','nextKm','120000'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'company target %',j;END IF;
 j:=scc.personal_maintenance(i.os,i.ose,i.v,'{"action":"list"}');
 SELECT z INTO x FROM jsonb_array_elements(j->'items') z WHERE z->>'code'='ENGINE_OIL';
 IF x->>'dueKm'<>'120000' THEN RAISE EXCEPTION 'target UI parity %',x;END IF;
 IF (SELECT count(*) FROM scc.maintenance_mileage_due_v1(i.v,i.p) d WHERE d.due_km=120000 AND d.current_km=119050 AND NOT d.approximate)<>2 THEN RAISE EXCEPTION 'company custom/target due';END IF;
 IF NOT scc.maintenance_mileage_owner_v1(i.o,i.v,i.p) OR scc.maintenance_mileage_owner_v1(i.d,i.v,i.p) THEN RAISE EXCEPTION 'owner/driver scope';END IF;
END $seed$;
UPDATE scc.maintenance_mileage_gate_v1 SET enabled=true WHERE singleton;
DO $registered$ DECLARE i m101company%ROWTYPE;BEGIN
 SELECT * INTO i FROM m101company;
 PERFORM scc.maintenance_mileage_push_owner_v1(i.os,i.ose,'register','https://fcm.googleapis.com/fcm/send/m101-company-owner',repeat('B',87),NULL);
 PERFORM scc.maintenance_mileage_push_owner_v1(i.ds,i.dse,'register','https://fcm.googleapis.com/fcm/send/m101-company-driver',repeat('B',87),NULL);
END $registered$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
DO $verify$ DECLARE i m101company%ROWTYPE;j jsonb;c integer;
BEGIN
 SELECT * INTO i FROM m101company;
 IF (SELECT count(*) FROM scc.maintenance_mileage_notice_v1 WHERE vehicle_id=i.v)<>2 THEN RAISE EXCEPTION 'company notice count';END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.os,i.ose,'inbox',NULL,repeat('B',87),NULL);
 IF jsonb_array_length(j->'events')<>2 THEN RAISE EXCEPTION 'owner inbox %',j;END IF;
 j:=scc.maintenance_mileage_push_owner_v1(i.ds,i.dse,'inbox',NULL,repeat('B',87),NULL);
 IF jsonb_array_length(j->'events')<>0 THEN RAISE EXCEPTION 'driver inbox leak';END IF;
 SELECT count(*) INTO c FROM scc.maintenance_mileage_push_claim_v1(repeat('B',87));
 IF c<>2 OR EXISTS(SELECT FROM scc.maintenance_mileage_push_delivery_v1 d JOIN scc.maintenance_mileage_push_sub_v1 s ON s.id=d.subscription_id WHERE s.user_id=i.d) THEN RAISE EXCEPTION 'driver push leak or owner missing';END IF;
END $verify$;
DO $same_target$
DECLARE i m101company%ROWTYPE;j jsonb;
BEGIN
 SELECT * INTO i FROM m101company;
 j:=scc.personal_maintenance(i.os,i.ose,i.v,jsonb_build_object('action','setPlan','requestId',gen_random_uuid(),'taskCode','ENGINE_OIL','expectedRevision','1','nextKm','120000','nextDate',to_char((statement_timestamp() AT TIME ZONE 'Asia/Bangkok')::date+30,'YYYY-MM-DD')));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'edit same target %',j;END IF;
 UPDATE scc.maintenance_mileage_scan_v1 SET checked_at=statement_timestamp()-interval '6 minutes';
END $same_target$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
DO $same_count$ BEGIN IF (SELECT count(*) FROM scc.maintenance_mileage_notice_v1)<>2 THEN RAISE EXCEPTION 'same target edit duplicated notice';END IF;END $same_count$;
DO $reset$
DECLARE i m101company%ROWTYPE;t timestamptz:=clock_timestamp();j jsonb;
BEGIN
 SELECT * INTO i FROM m101company;
 j:=scc.personal_usage(i.os,i.ose,i.v,jsonb_build_object('action','reset','requestId',gen_random_uuid(),'occurredAt',to_char(t AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','200','resetReason','fixture meter replacement'));
  IF j->>'status'<>'denied' THEN RAISE EXCEPTION 'company reset API permission changed %',j;END IF;
 -- Simulate an explicitly corrected legacy meter record in isolated DB only; company reset API must remain denied.
 INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"recordedById","idempotencyKey","updatedAt","resetReason")
 VALUES(gen_random_uuid(),i.v,i.p,t,200,'MANUAL',i.o,'m101:isolated-reset',clock_timestamp(),'fixture meter replacement');
 UPDATE scc.maintenance_mileage_scan_v1 SET checked_at=statement_timestamp()-interval '6 minutes';
END $reset$;
SELECT scc.maintenance_mileage_scan_batch_v1(16);
DO $after$ DECLARE i m101company%ROWTYPE;j jsonb;
BEGIN
 SELECT * INTO i FROM m101company;
 IF EXISTS(SELECT FROM scc.maintenance_mileage_due_v1(i.v,i.p)) OR EXISTS(SELECT FROM scc.maintenance_mileage_notice_v1 WHERE vehicle_id=i.v AND resolved_at IS NULL) THEN RAISE EXCEPTION 'reset still due';END IF;
 IF EXISTS(SELECT FROM scc.maintenance_mileage_push_delivery_v1 d WHERE scc.maintenance_mileage_push_recheck_v1(d.id,repeat('B',87)) IS NOT NULL) THEN RAISE EXCEPTION 'stale dispatch after reset';END IF;
 UPDATE scc."FleetMembership" SET status='REVOKED',"revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "garageId"=i.g AND "userId"=i.o;
 j:=scc.maintenance_mileage_push_owner_v1(i.os,i.ose,'inbox',NULL,repeat('B',87),NULL);
 IF jsonb_array_length(j->'events')<>0 THEN RAISE EXCEPTION 'revoked owner inbox leak';END IF;
END $after$;
ROLLBACK;
SELECT 'M101_COMPANY_CUSTOM_TARGET_AND_RESET_PASS';
