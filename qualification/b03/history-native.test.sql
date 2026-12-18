-- B03 targeted, disposable PG only. Reuses B01 writer setup to create one observation.
BEGIN;
DO $test$
DECLARE
 t timestamptz(3):=date_trunc('milliseconds',clock_timestamp());
 owner_subject uuid:=gen_random_uuid(); owner_session uuid:=gen_random_uuid();
 driver_subject uuid:=gen_random_uuid(); driver_session uuid:=gen_random_uuid();
 foreign_subject uuid:=gen_random_uuid(); foreign_session uuid:=gen_random_uuid();
 o uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); other_g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid();
 fm uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); pol uuid:=gen_random_uuid();
 src2 uuid:=gen_random_uuid(); src uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); sid2 uuid:=gen_random_uuid(); ev uuid:=gen_random_uuid();
 pair text:=repeat('a',64); device text:=repeat('b',64); next_device text:=repeat('c',64); r jsonb; body jsonb; receipt uuid;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(owner_subject),(driver_subject),(foreign_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_session,owner_subject),(driver_session,driver_subject),(foreign_session,foreign_subject);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,owner_subject,t),(d,driver_subject,t),(outsider,foreign_subject,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','fixture B01',o,t),(other_g,'ORGANIZATION','other fixture',outsider,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt")
 VALUES(gen_random_uuid(),g,'fixture B01','ACTIVE',t),(gen_random_uuid(),other_g,'other fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),g,o,'OWNER',t-interval '1 day',o,t),
 (gen_random_uuid(),other_g,outsider,'OWNER',t-interval '1 day',outsider,t),(fm,g,d,'DRIVER',t-interval '1 day',o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(a,fm,g,d,v,p,o,t-interval '1 day',g,t);
 INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById")
 VALUES(pol,g,1,'Asia/Bangkok',3,1,300,300,t-interval '1 hour',o);
 IF scc.b01_android_enrollment(foreign_subject,foreign_session,'issue',a,src,pair,NULL)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'cross-tenant owner accepted'; END IF;
 IF scc.b01_android_enrollment(owner_subject,owner_session,'issue',a,src,pair,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner enrollment failed'; END IF;
 IF scc.b01_android_enrollment(foreign_subject,foreign_session,'redeem',a,src,pair,device)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign redemption accepted'; END IF;
 IF scc.b01_android_enrollment(driver_subject,driver_session,'redeem',a,src,pair,device)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'authorized redemption failed'; END IF;
 IF scc.b01_android_enrollment(driver_subject,driver_session,'redeem',a,src,pair,next_device)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'one-time code replayed'; END IF;
 body:=jsonb_build_object('sessionId',sid,'permission',true,'consent',true,'controlRevision',1);
 IF scc.b01_android_work(src,a,device,'start',body)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'start outside work allowed'; END IF;
 INSERT INTO scc."TrackingWorkWindow"(id,"policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt")
 VALUES(gen_random_uuid(),pol,g,a,v,p,d,t-interval '5 minutes',t+interval '5 minutes');
 IF scc.b01_android_work(src,a,device,'start',jsonb_set(body,'{permission}','false'))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'start without permission accepted'; END IF;
 r:=scc.b01_android_work(src,a,device,'start',body);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'intervalSeconds' IS DISTINCT FROM '300' THEN RAISE EXCEPTION 'start failed: %',r; END IF;
 IF scc.b01_android_work(src,a,device,'permit',jsonb_build_object('sessionId',sid))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'per-slot check failed'; END IF;
 IF scc.b01_android_work(src,a,device,'start',body)->>'sessionId' IS DISTINCT FROM sid::text THEN RAISE EXCEPTION 'start retry not idempotent'; END IF;
 body:=jsonb_build_object('sessionId',sid,'eventId',ev,'occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',0.5,'longitude',0.7,'accuracyMeters',12.25);
 IF scc.b01_android_work(src,a,device,'ingest',body||'{"garageId":"forged"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'client scope override accepted'; END IF;
 IF scc.b01_android_work(src,a,device,'ingest',body||'{"latitude":91}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'bad coordinate accepted'; END IF;
 IF scc.b01_android_work(src,a,device,'ingest',body||'{"occurredAt":"2001-01-01T00:00:00.000Z"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'stale observation accepted'; END IF;
 r:=scc.b01_android_work(src,a,device,'ingest',body);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->>'replayed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'ingest failed: %',r; END IF;
 receipt:=(r->>'receiptId')::uuid;

 -- Range is an event-time filter; an allowed history read survives normal Stop, not withdrawn consent.
 r:=scc.b03_android_history(owner_subject,owner_session,a,t-interval '1 minute',t+interval '1 minute');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'points') IS DISTINCT FROM 1
 OR r#>>'{points,0,id}' IS DISTINCT FROM receipt::text
 THEN RAISE EXCEPTION 'expected retained owner point: %',r->>'status'; END IF;
 IF scc.b03_android_history(foreign_subject,foreign_session,a,t-interval '1 minute',t+interval '1 minute') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b03_android_history(driver_subject,driver_session,a,t-interval '1 minute',t+interval '1 minute') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b03_android_history(owner_subject,foreign_session,a,t-interval '1 minute',t+interval '1 minute') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'unauthorized history access'; END IF;
 r:=scc.b03_android_history(owner_subject,owner_session,a,t-interval '2 minutes',t-interval '1 minute');
 IF r->'points' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'range filter ignored'; END IF;
 IF scc.b03_android_history(owner_subject,owner_session,a,t-interval '25 hours',t+interval '1 minute') IS DISTINCT FROM '{"status":"invalid"}'::jsonb
 THEN RAISE EXCEPTION 'unbounded history'; END IF;
 IF scc.b01_android_work(src,a,device,'stop',jsonb_build_object('sessionId',sid,'controlRevision',2))->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'normal stop fixture failed'; END IF;
 r:=scc.b03_android_history(owner_subject,owner_session,a,t-interval '1 minute',t+interval '1 minute');
 IF jsonb_array_length(r->'points') IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'legitimate pre-stop history disappeared'; END IF;
 UPDATE scc."Consent" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "userId"=d;
 r:=scc.b03_android_history(owner_subject,owner_session,a,t-interval '1 minute',t+interval '1 minute');
 IF r->'points' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'history exposed after withdrawal'; END IF;
 UPDATE scc."Consent" SET "revokedAt"=NULL,"updatedAt"=clock_timestamp() WHERE "userId"=d;
 PERFORM pg_sleep(3.1);
 r:=scc.b03_android_history(owner_subject,owner_session,a,t-interval '1 minute',t+interval '1 minute');
 IF r->'points' IS DISTINCT FROM '[]'::jsonb OR NOT EXISTS(SELECT FROM scc."TelemetryObservation" WHERE id=receipt)
 THEN RAISE EXCEPTION 'expiry not enforced independently of deletion'; END IF;
 IF has_table_privilege('scc_app_login','scc."TelemetryObservation"','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege('authenticated','scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 OR has_function_privilege('anon','scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 OR has_function_privilege('service_role','scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.b03_android_history(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 THEN RAISE EXCEPTION 'unintended table or RPC permission'; END IF;
 RAISE NOTICE 'B03 protected history: owner/tenant/session, UTC range, normal STOP, consent, observation expiry and ACL PASS';
END $test$;
ROLLBACK;