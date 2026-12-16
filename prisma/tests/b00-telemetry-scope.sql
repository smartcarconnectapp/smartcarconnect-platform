-- B00 synthetic PostgreSQL fixture, no real locations. Run as isolated DB owner; all data rolled back.
BEGIN;
DO $test$
DECLARE
 t timestamptz:=date_trunc('milliseconds',clock_timestamp());
 u uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); other uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); g2 uuid:=gen_random_uuid();
 v uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid();
 fm uuid:=gen_random_uuid(); fa uuid:=gen_random_uuid(); co uuid:=gen_random_uuid();
 pol uuid:=gen_random_uuid(); pol2 uuid:=gen_random_uuid(); hw uuid:=gen_random_uuid();
 hs uuid:=gen_random_uuid(); ms uuid:=gen_random_uuid(); hc uuid:=gen_random_uuid(); mc uuid:=gen_random_uuid();
 hb uuid:=gen_random_uuid(); mb uuid:=gen_random_uuid(); win uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid(); hwin uuid:=gen_random_uuid();
 obs uuid:=gen_random_uuid(); mo uuid:=gen_random_uuid(); row_h scc."TelemetryObservation"%ROWTYPE; row_m scc."TelemetryObservation"%ROWTYPE;
BEGIN
 INSERT INTO scc."AppUser"(id,"updatedAt") VALUES(u,t),(d,t),(other,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','B00 fixture',u,t),(g2,'ORGANIZATION','B00 unrelated fixture',other,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(gen_random_uuid(),g,'B00 fixture','ACTIVE',t),(gen_random_uuid(),g2,'B00 unrelated fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t),(v2,g2,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t),(p2,v2,g2,t-interval '1 day',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(fm,g,d,'DRIVER',t-interval '1 day',u,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt") VALUES(fa,fm,g,d,v,p,u,t-interval '1 day',g,t);
 INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt") VALUES(co,d,'PHASE2_LOCATION_WORK_TIME','fixture-only',t-interval '1 hour',t);
 INSERT INTO scc."TrackingPolicyRevision"(id,"garageId",revision,"timeZone","retentionSeconds","maxDelaySeconds","movingIntervalSeconds","stationaryIntervalSeconds","effectiveFrom","createdById") VALUES(pol,g,1,'Asia/Bangkok',3600,10,10,300,t-interval '1 hour',u),(pol2,g2,1,'Asia/Bangkok',3600,10,10,300,t-interval '1 hour',other);
 INSERT INTO scc."TelemetryHardwareApproval"(id,manufacturer,"modelCode","firmwareVersion","protocolVersion","approvedById","approvedAt") VALUES(hw,'synthetic','fixture','fixture','fixture',u,t-interval '1 hour');
 INSERT INTO scc."TelemetrySource"(id,"garageId","sourceKind","hardwareApprovalId","enrolledById","enrolledAt") VALUES(hs,g,'HARDWARE',hw,u,t-interval '1 hour'),(ms,g,'PERSONAL_PHONE',NULL,d,t-interval '1 hour');
 INSERT INTO scc."TelemetryCredential"(id,"sourceId","garageId","sourceKind","keyRef","validFrom","validUntil") VALUES(hc,hs,g,'HARDWARE','fixture-hardware-only',t-interval '1 hour',t+interval '1 hour'),(mc,ms,g,'PERSONAL_PHONE','fixture-phone-only',t-interval '1 hour',t+interval '1 hour');
 INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES(hb,hs,g,'HARDWARE',v,p,g,u,t-interval '1 hour'),(mb,ms,g,'PERSONAL_PHONE',v,p,g,u,t-interval '1 hour');
 BEGIN
  INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES(gen_random_uuid(),hs,g,'HARDWARE',v2,p2,g2,u,t);
  RAISE EXCEPTION 'cross-tenant binding accepted';
 EXCEPTION WHEN check_violation OR foreign_key_violation THEN RAISE NOTICE 'PASS cross-tenant binding denied'; END;
 BEGIN
  INSERT INTO scc."TelemetryBinding"(id,"sourceId","garageId","sourceKind","vehicleId","periodId","ownershipGarageId","boundById","startsAt") VALUES(gen_random_uuid(),hs,g,'HARDWARE',v,p,g,u,t);
  RAISE EXCEPTION 'overlapping source binding accepted';
 EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'PASS source overlap denied'; END;
 INSERT INTO scc."HardwareTrackingWindow"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","policyId","authorizedById",purpose,"startsAt","endsAt") VALUES(hwin,hb,hs,g,'HARDWARE',v,p,pol,u,'synthetic vehicle security',t-interval '30 minutes',t+interval '30 minutes');
 INSERT INTO scc."TrackingWorkWindow"(id,"policyId","garageId","driverAssignmentId","vehicleId","periodId","userId","startsAt","endsAt") VALUES(win,pol,g,fa,v,p,d,t-interval '30 minutes',t+interval '30 minutes');
 BEGIN
  INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","permissionGrantedAt","startsAt","endsAt") VALUES(gen_random_uuid(),mb,ms,g,'PERSONAL_PHONE',v,p,win,fa,d,t-interval '1 hour',t-interval '20 minutes',t+interval '20 minutes');
  RAISE EXCEPTION 'personal phone without consent accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS missing consent denied'; END;
 INSERT INTO scc."MobileTrackingSession"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","windowId","driverAssignmentId","userId","consentId","permissionGrantedAt","startsAt","endsAt") VALUES(sess,mb,ms,g,'PERSONAL_PHONE',v,p,win,fa,d,co,t-interval '1 hour',t-interval '20 minutes',t+interval '20 minutes');
 INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","hardwareWindowId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude) VALUES(obs,hb,hs,g,'HARDWARE',v,p,hc,hwin,pol,'hardware-fixture-1',t,t,t+interval '10 minutes',0,0) RETURNING * INTO row_h;
 INSERT INTO scc."TelemetryObservation"(id,"bindingId","sourceId","garageId","sourceKind","vehicleId","periodId","credentialId","mobileSessionId","policyId","producerEventId","occurredAt","receivedAt","expiresAt",latitude,longitude) VALUES(mo,mb,ms,g,'PERSONAL_PHONE',v,p,mc,sess,pol,'mobile-fixture-1',t,t,t+interval '10 minutes',0,0) RETURNING * INTO row_m;
 RAISE NOTICE 'PASS separate hardware and voluntary phone scoped observations';
 BEGIN
  row_h.id:=gen_random_uuid(); INSERT INTO scc."TelemetryObservation" SELECT (row_h).*;
  RAISE EXCEPTION 'duplicate event admitted';
 EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS duplicate source event denied'; END;
 BEGIN
  row_h.id:=gen_random_uuid();row_h."producerEventId":='retention-bad';row_h."expiresAt":=t+interval '2 hours';INSERT INTO scc."TelemetryObservation" SELECT (row_h).*;
  RAISE EXCEPTION 'hardware excessive retention admitted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS hardware retention denied'; END;
 BEGIN
  row_h.id:=gen_random_uuid();row_h."producerEventId":='delay-bad';row_h."expiresAt":=t+interval '10 minutes';row_h."occurredAt":=t-interval '11 seconds';INSERT INTO scc."TelemetryObservation" SELECT (row_h).*;
  RAISE EXCEPTION 'excessive delivery delay admitted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS bounded delivery delay'; END;
 BEGIN
  row_h.id:=gen_random_uuid();row_h."producerEventId":='wrong-policy';row_h."occurredAt":=t;row_h."policyId":=pol2;INSERT INTO scc."TelemetryObservation" SELECT (row_h).*;
  RAISE EXCEPTION 'foreign retention policy admitted';
 EXCEPTION WHEN check_violation OR foreign_key_violation THEN RAISE NOTICE 'PASS cross-tenant policy denied'; END;
 BEGIN
  UPDATE scc."TelemetryObservation" SET latitude=1 WHERE id=obs;
  RAISE EXCEPTION 'observation rewritten';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS immutable observation'; END;
 BEGIN
  row_m.id:=gen_random_uuid();row_m."producerEventId":='off-duty';row_m."occurredAt":=t+interval '21 minutes';row_m."receivedAt":=row_m."occurredAt";row_m."expiresAt":=t+interval '30 minutes';INSERT INTO scc."TelemetryObservation" SELECT (row_m).*;
  RAISE EXCEPTION 'off-duty observation admitted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS outside phone session denied'; END;
 UPDATE scc."Consent" SET "revokedAt"=t,"updatedAt"=t WHERE id=co;
 BEGIN
  row_m.id:=gen_random_uuid();row_m."producerEventId":='revoked-phone';row_m."occurredAt":=t;row_m."receivedAt":=t;row_m."expiresAt":=t+interval '10 minutes';INSERT INTO scc."TelemetryObservation" SELECT (row_m).*;
  RAISE EXCEPTION 'revoked phone consent accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS revoked consent denied'; END;
 UPDATE scc."HardwareTrackingWindow" SET "revokedAt"=t WHERE id=hwin;
 BEGIN
  row_h.id:=gen_random_uuid();row_h."producerEventId":='revoked-hardware';row_h."policyId":=pol;INSERT INTO scc."TelemetryObservation" SELECT (row_h).*;
  RAISE EXCEPTION 'revoked hardware window accepted';
 EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS revoked hardware authorization denied'; END;
 IF (SELECT count(*) FROM scc."TelemetryObservation" WHERE id IN(obs,mo))<>2 THEN RAISE EXCEPTION 'fixture observations not preserved'; END IF;
 IF (SELECT count(*) FROM scc."TelemetryObservation")<>2 THEN RAISE EXCEPTION 'rejected observation retained'; END IF;
END $test$;
SET LOCAL ROLE scc_app_login;
DO $$ BEGIN
 BEGIN PERFORM count(*) FROM scc."TelemetryObservation"; RAISE EXCEPTION 'application can read raw telemetry'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS application raw read denied'; END;
END $$;
RESET ROLE;
ROLLBACK;
