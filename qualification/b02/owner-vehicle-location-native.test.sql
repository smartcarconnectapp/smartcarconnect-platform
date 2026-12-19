-- B02 targeted, disposable PG only. Reuses B01 writer setup to create one observation.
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
 pair text:=repeat('a',64); device text:=repeat('b',64); next_device text:=repeat('c',64); r jsonb; body jsonb; receipt uuid; og uuid:=gen_random_uuid(); pg uuid:=gen_random_uuid(); pv uuid:=gen_random_uuid(); pp uuid:=gen_random_uuid();
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(owner_subject),(driver_subject),(foreign_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_session,owner_subject),(driver_session,driver_subject),(foreign_session,foreign_subject);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,owner_subject,t),(d,driver_subject,t),(outsider,foreign_subject,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','fixture B01',o,t),(other_g,'ORGANIZATION','other fixture',outsider,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt")
 VALUES(og,g,'fixture B01','ACTIVE',t),(gen_random_uuid(),other_g,'other fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),g,o,'OWNER',t-interval '1 day',o,t),
 (gen_random_uuid(),other_g,outsider,'OWNER',t-interval '1 day',outsider,t),(fm,g,d,'DRIVER',t-interval '1 day',o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(a,fm,g,d,v,p,o,t-interval '1 day',g,t);
 INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById")
 VALUES(pol,g,1,'Asia/Bangkok',3600,60,300,300,t-interval '1 hour',o);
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
 -- B02 checks on the real protected writer fixture, no live data.
 r:=scc.b02_android_visibility(owner_subject,owner_session,a);
 IF r->>'authority' IS DISTINCT FROM 'active' OR jsonb_array_length(r->'points')<>1
    OR r#>>'{points,0,id}' IS DISTINCT FROM receipt::text THEN
   RAISE EXCEPTION 'owner did not receive exactly one committed observation'; END IF;
 IF scc.b02_android_visibility(foreign_subject,foreign_session,a) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_android_visibility(driver_subject,driver_session,a) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_android_visibility(owner_subject,foreign_session,a) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_android_visibility(owner_subject,owner_session,gen_random_uuid()) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'visibility scope leak'; END IF;
 r:=scc.b02_owner_vehicle_location(owner_subject,owner_session,v,p,og);
 IF r->>'sharingState' IS DISTINCT FROM 'sharing' OR r#>>'{scope,kind}' IS DISTINCT FROM 'COMPANY'
 OR (r#>>'{latest,latitude}')::numeric IS DISTINCT FROM 0.5 OR (r->'latest') ? 'id' THEN RAISE EXCEPTION 'company vehicle lookup failed'; END IF;
 IF scc.b02_owner_vehicle_location(driver_subject,driver_session,v,p,og) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_owner_vehicle_location(foreign_subject,foreign_session,v,p,og) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_owner_vehicle_location(owner_subject,foreign_session,v,p,og) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_owner_vehicle_location(owner_subject,owner_session,v,gen_random_uuid(),og) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b02_owner_vehicle_location(owner_subject,owner_session,v,p,other_g) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'owner lookup scope leak'; END IF;
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(pg,'PERSONAL','personal fixture',o,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),pg,o,'OWNER',t),(gen_random_uuid(),pg,d,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(pv,pg,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(pp,pv,pg,t-interval '1 day',t);
 r:=scc.b02_owner_vehicle_location(owner_subject,owner_session,pv,pp,pg);
 IF r#>>'{scope,kind}' IS DISTINCT FROM 'PERSONAL' OR r->>'sharingState' IS DISTINCT FROM 'not_started' OR r->'latest' IS DISTINCT FROM 'null'::jsonb
 OR scc.b02_owner_vehicle_location(driver_subject,driver_session,pv,pp,pg) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'personal owner scope or delegation leak'; END IF;
 IF has_function_privilege('anon','scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.b02_owner_vehicle_location(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'owner snapshot incorrect grants'; END IF;

 -- Consent withdrawal takes effect on the read side even while work session appears otherwise active.
 UPDATE scc."Consent" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE "userId"=d;
 r:=scc.b02_android_visibility(owner_subject,owner_session,a);
 IF r->>'authority' IS DISTINCT FROM 'inactive' OR r ? 'points' THEN RAISE EXCEPTION 'revoked consent left points visible'; END IF;
 UPDATE scc."Consent" SET "revokedAt"=NULL,"updatedAt"=clock_timestamp() WHERE "userId"=d;
 -- Additional admitted phone must not replace the already observed phone.
 IF scc.b01_android_enrollment(owner_subject,owner_session,'issue',a,src2,repeat('d',64),NULL)->>'status' IS DISTINCT FROM 'ready'
 OR scc.b01_android_enrollment(driver_subject,driver_session,'redeem',a,src2,repeat('d',64),repeat('e',64))->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'second source fixture failed'; END IF;
 r:=scc.b02_android_visibility(owner_subject,owner_session,a);
 IF r->>'authority' IS DISTINCT FROM 'ambiguous' OR r ? 'points' THEN RAISE EXCEPTION 'ambiguous source had coordinates'; END IF;
 IF scc.b01_android_enrollment(owner_subject,owner_session,'revoke',a,src2,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second source revoke failed'; END IF;
 IF scc.b01_android_work(src,a,device,'stop',jsonb_build_object('sessionId',sid,'controlRevision',2))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'stop fixture failed'; END IF;
 r:=scc.b02_android_visibility(owner_subject,owner_session,a);
 IF r->>'authority' IS DISTINCT FROM 'inactive' OR r ? 'points' THEN RAISE EXCEPTION 'stopped work still returned coordinates'; END IF;
 r:=scc.b02_owner_vehicle_location(owner_subject,owner_session,v,p,og);
 IF r->>'sharingState' IS DISTINCT FROM 'stopped' OR r->'latest' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'stopped owner snapshot leaked'; END IF;
 UPDATE scc."FleetMembership" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp(),status='REVOKED'
   WHERE "garageId"=g AND "userId"=o;
 IF scc.b02_android_visibility(owner_subject,owner_session,a) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'revoked owner still has access'; END IF;
 IF scc.b02_owner_vehicle_location(owner_subject,owner_session,v,p,og) IS DISTINCT FROM '{"status":"denied"}'::jsonb THEN RAISE EXCEPTION 'revoked owner snapshot leaked'; END IF;
 IF has_table_privilege('scc_app_login','scc."TelemetryObservation"','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege('anon','scc.b02_android_visibility(uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b02_android_visibility(uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','scc.b02_android_visibility(uuid,uuid,uuid)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.b02_android_visibility(uuid,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'incorrect grants'; END IF;
 RAISE NOTICE 'B02 owner read, cross-tenant/session/driver denial, ambiguity, stop, consent and ACL PASS';
END $test$;
ROLLBACK;
