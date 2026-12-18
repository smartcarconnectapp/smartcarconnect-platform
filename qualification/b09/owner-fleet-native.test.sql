-- B09 fleet targeted, disposable PG only. Reuses B01 writer setup to create one observation.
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
 pair text:=repeat('a',64); device text:=repeat('b',64); next_device text:=repeat('c',64); r jsonb; body jsonb; receipt uuid; test_profile uuid; p_body jsonb; case_ref uuid; org_ref uuid; extra_v uuid; extra_p uuid; extra_m uuid:=gen_random_uuid(); second_page jsonb; no_assignment int; ambiguous int; ready_assignment int; distinct_vehicles int; early timestamptz; early_id uuid:=gen_random_uuid();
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

 p_body:=jsonb_build_object('expectedRevision',0,'mode','routine','routes',
  '[{"id":"route-1","toleranceMeters":120,"coordinates":[{"latitude":13,"longitude":100},{"latitude":13,"longitude":100.01}]}]'::jsonb);
 IF scc.b04_route_review(foreign_subject,foreign_session,a,'configure',p_body) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b04_route_review(driver_subject,driver_session,a,'read','{}') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b04_route_review(owner_subject,foreign_session,a,'read','{}') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'B04 cross-role authorization'; END IF;
 r:=scc.b04_route_review(owner_subject,owner_session,a,'configure',p_body);
 IF r->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'configure: %',r; END IF;
 IF scc.b04_route_review(owner_subject,owner_session,a,'configure',p_body) IS DISTINCT FROM '{"status":"conflict"}'::jsonb
 THEN RAISE EXCEPTION 'stale editor overwrote route'; END IF;
 r:=scc.b04_route_review(owner_subject,owner_session,a,'read','{}');
 test_profile:=(r->>'profileId')::uuid;
 IF test_profile IS NULL OR r->>'mode' IS DISTINCT FROM 'routine' THEN RAISE EXCEPTION 'incorrect readback'; END IF;
 IF scc.b04_route_review(owner_subject,owner_session,a,'exception',jsonb_build_object('profileId',gen_random_uuid(),'from',t,'to',t+interval '5 minutes')) IS DISTINCT FROM '{"status":"conflict"}'::jsonb
 THEN RAISE EXCEPTION 'accepted foreign/stale profile'; END IF;
 early:=t-interval '4 minutes';
 -- Disposable fixture only: construct one earlier admitted event to avoid waiting four wall-clock minutes.
 UPDATE scc."RouteReviewProfile" SET created_at=early-interval '10 seconds' WHERE id=test_profile;
 UPDATE scc."TelemetrySource" SET "enrolledAt"=early-interval '1 second' WHERE id=src;
 UPDATE scc."TelemetryBinding" SET "startsAt"=early-interval '1 second' WHERE "sourceId"=src;
 UPDATE scc."TelemetryCredential" SET "validFrom"=early-interval '1 second' WHERE "sourceId"=src AND "revokedAt" IS NULL;
 UPDATE scc."Consent" SET "grantedAt"=early-interval '1 second' WHERE "userId"=d AND "revokedAt" IS NULL;
 UPDATE scc."MobileTrackingSession" SET "startsAt"=early-interval '1 second',"permissionGrantedAt"=early-interval '1 second' WHERE id=sid;
 INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId",
   "mobileSessionId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT early_id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","mobileSessionId","policyId",
   gen_random_uuid()::text,early,early,early+interval '1 hour',latitude,longitude,"accuracyMeters" FROM scc."TelemetryObservation" WHERE id=receipt;
 r:=scc.b04_route_review(owner_subject,owner_session,a,'inputs','{}');
 IF jsonb_array_length(r->'points') IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'protected input did not see two observations'; END IF;
 p_body:=jsonb_build_object('profileId',test_profile,'finding','review','firstId',early_id,'secondId',receipt);
 IF scc.b04_route_review(owner_subject,owner_session,a,'record',p_body||jsonb_build_object('firstId',gen_random_uuid())) IS DISTINCT FROM '{"status":"conflict"}'::jsonb
 THEN RAISE EXCEPTION 'invented evidence accepted'; END IF;
 r:=scc.b04_route_review(owner_subject,owner_session,a,'record',p_body);
 IF r->>'finding' IS DISTINCT FROM 'review' THEN RAISE EXCEPTION 'route incident first: %',r; END IF;
 r:=scc.b04_route_review(owner_subject,owner_session,a,'record',p_body);
 IF r->>'finding' IS DISTINCT FROM 'review' THEN RAISE EXCEPTION 'route incident replay: %',r; END IF;
 IF (SELECT count(*) FROM scc."RouteReviewIncident" WHERE "profile_id"=test_profile AND resolved_at IS NULL)<>1
 THEN RAISE EXCEPTION 'route incident replay not deduplicated'; END IF;


 IF scc.b06_driver_assignment(driver_subject,driver_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=g),v,p) IS DISTINCT FROM a
 OR scc.b06_driver_assignment(owner_subject,owner_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=g),v,p) IS NOT NULL
 OR scc.b06_driver_assignment(driver_subject,driver_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=other_g),v,p) IS NOT NULL
 OR scc.b06_driver_assignment(driver_subject,foreign_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=g),v,p) IS NOT NULL
 OR scc.b06_driver_assignment(driver_subject,driver_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=g),v,gen_random_uuid()) IS NOT NULL
 THEN RAISE EXCEPTION 'driver context resolver exposed a wrong assignment'; END IF;
 IF has_function_privilege('authenticated','scc.b06_driver_assignment(uuid,uuid,uuid,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'resolver grants too broad'; END IF;

 SELECT id INTO case_ref FROM scc."RouteReviewIncident" WHERE profile_id=test_profile AND resolved_at IS NULL;
 IF case_ref IS NULL THEN RAISE EXCEPTION 'B06 fixture incident missing'; END IF;
 IF scc.b06_route_review_case(foreign_subject,foreign_session,a,case_ref,'read','{}') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b06_route_review_case(owner_subject,foreign_session,a,case_ref,'read','{}') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b06_route_review_case(owner_subject,owner_session,a,gen_random_uuid(),'read','{}') IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'unscoped case visible'; END IF;
 r:=scc.b06_route_review_case(owner_subject,owner_session,a,case_ref,'append','{"expectedVersion":0,"kind":"request_clarification","label":"clarification_needed"}');
 IF r->>'caseState' IS DISTINCT FROM 'awaiting_context' THEN RAISE EXCEPTION 'owner clarification failed: %',r; END IF;
 r:=scc.b06_route_review_case(driver_subject,driver_session,a,case_ref,'append','{"expectedVersion":1,"kind":"resolved","label":"normal_exception"}');
 IF r IS DISTINCT FROM '{"status":"denied"}'::jsonb THEN RAISE EXCEPTION 'driver could resolve own case'; END IF;
 r:=scc.b06_route_review_case(driver_subject,driver_session,a,case_ref,'append','{"expectedVersion":1,"kind":"explanation","label":"normal_exception","note":"road closed"}');
 IF r->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'driver explanation failed: %',r; END IF;
 r:=scc.b06_route_review_case(owner_subject,owner_session,a,case_ref,'append','{"expectedVersion":1,"kind":"resolved","label":"record_corrected"}');
 IF r IS DISTINCT FROM '{"status":"conflict"}'::jsonb THEN RAISE EXCEPTION 'stale decision accepted'; END IF;
 r:=scc.b06_route_review_case(owner_subject,owner_session,a,case_ref,'append','{"expectedVersion":2,"kind":"corrected","label":"record_corrected","note":"construction detour"}');
 IF r->>'revision' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'owner correction did not append'; END IF;
 r:=scc.b06_route_review_case(owner_subject,owner_session,a,case_ref,'append','{"expectedVersion":3,"kind":"resolved","label":"record_corrected"}');
 IF r->>'caseState' IS DISTINCT FROM 'resolved' THEN RAISE EXCEPTION 'owner final action failed'; END IF;
 r:=scc.b06_route_review_case(driver_subject,driver_session,a,case_ref,'read','{}');
 IF r#>>'{items,1,note}' IS DISTINCT FROM 'road closed' OR jsonb_array_length(r->'items') IS DISTINCT FROM 4
 OR (SELECT count(*) FROM scc."TelemetryObservation")<>2
 THEN RAISE EXCEPTION 'chronology or raw evidence preservation mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM scc."RouteReviewIncident" WHERE id=case_ref AND resolved_at IS NOT NULL)
 THEN RAISE EXCEPTION 'human decision overwrote machine incident'; END IF;


 SELECT id INTO org_ref FROM scc."FleetOrganization" WHERE "garageId"=g;
 FOR idx IN 1..14 LOOP
   extra_v:=gen_random_uuid(); extra_p:=gen_random_uuid();
   INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(extra_v,g,t);
   INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(extra_p,extra_v,g,t-interval '1 day',t);
   IF idx=1 THEN
    INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(extra_m,g,outsider,'DRIVER',t-interval '1 day',o,t);
    INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
     VALUES(gen_random_uuid(),fm,g,d,extra_v,extra_p,o,t-interval '1 day',g,t),(gen_random_uuid(),extra_m,g,outsider,extra_v,extra_p,o,t-interval '1 day',g,t);
   END IF;
 END LOOP;
 r:=scc.b07_owner_fleet_answer(owner_subject,owner_session,org_ref,NULL);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items') IS DISTINCT FROM 12 OR r->>'next' IS NULL
   THEN RAISE EXCEPTION 'fleet first page mismatch'; END IF;
 second_page:=scc.b07_owner_fleet_answer(owner_subject,owner_session,org_ref,(r->>'next')::uuid);
 IF jsonb_array_length(second_page->'items') IS DISTINCT FROM 3 OR second_page->>'next' IS NOT NULL
 THEN RAISE EXCEPTION 'fleet last page mismatch'; END IF;
 SELECT count(*) FILTER (WHERE x->>'assignmentState'='none'),
   count(*) FILTER (WHERE x->>'assignmentState'='ambiguous' AND x->'snapshot'='null'::jsonb),
   count(*) FILTER (WHERE x->>'assignmentState'='one' AND x->>'vehicleId'=v::text AND x#>>'{snapshot,status}'='ready'),
   count(DISTINCT x->>'vehicleId')
 INTO no_assignment,ambiguous,ready_assignment,distinct_vehicles
 FROM jsonb_array_elements((r->'items')||(second_page->'items')) x;
 IF no_assignment<>13 OR ambiguous<>1 OR ready_assignment<>1 OR distinct_vehicles<>15 THEN RAISE EXCEPTION 'unexpected assignment/vehicle dedup'; END IF;
 IF scc.b07_owner_fleet_answer(driver_subject,driver_session,org_ref,NULL) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b07_owner_fleet_answer(owner_subject,foreign_session,org_ref,NULL) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b07_owner_fleet_answer(owner_subject,owner_session,(SELECT id FROM scc."FleetOrganization" WHERE "garageId"=other_g),NULL) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'organization scope leak'; END IF;
 IF (SELECT count(*) FROM scc."RouteReviewIncident" WHERE profile_id=test_profile)<>1
 OR (SELECT count(*) FROM scc."TelemetryObservation")<>2 THEN RAISE EXCEPTION 'fleet overview mutated observation or case'; END IF;
 RAISE NOTICE 'B09 fleet: 15 vehicles across two pages, no default for ambiguity, owner/tenant/session denial and read-only persistence PASS';
END $test$;
ROLLBACK;