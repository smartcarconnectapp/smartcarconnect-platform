\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE
 t timestamptz:=statement_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
 gs uuid:=gen_random_uuid(); gsid uuid:=gen_random_uuid(); gu uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 org uuid:=gen_random_uuid(); cg uuid:=gen_random_uuid(); cv uuid:=gen_random_uuid(); cp uuid:=gen_random_uuid();
 cd uuid:=gen_random_uuid(); cm uuid:=gen_random_uuid(); ca uuid:=gen_random_uuid(); cs uuid:=gen_random_uuid();
 s uuid:=gen_random_uuid(); last_share uuid:=gen_random_uuid(); j jsonb;
 sig text:='scc.owner_position_history(uuid,uuid,uuid,uuid,uuid,text)';
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 IF has_function_privilege('scc_app_login',sig,'EXECUTE') OR has_function_privilege('anon',sig,'EXECUTE')
  OR has_function_privilege('authenticated',sig,'EXECUTE') OR has_function_privilege('service_role',sig,'EXECUTE')
 THEN RAISE EXCEPTION 'runtime grant must remain closed'; END IF;
 INSERT INTO auth.users(id) VALUES(subj),(gs);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(gsid,gs);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(u,subj,t),(gu,gs,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','Owner fixture',u,t),(cg,'ORGANIZATION','Fleet fixture',u,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,u,'OWNER',t),(gen_random_uuid(),g,gu,'VIEWER',t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(org,cg,'Fleet fixture','ACTIVE',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),cg,u,'OWNER',t-interval '2 days',u,t),(cm,cg,gu,'DRIVER',t-interval '2 days',u,t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t),(cv,cg,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt")
 VALUES(p,v,g,t-interval '2 days',t),(cp,cv,cg,t-interval '2 days',t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(ca,cm,cg,gu,cv,cp,u,t-interval '2 days',cg,t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(d,u,repeat('a',64),t-interval '2 days',t+interval '1 day'),(cd,gu,repeat('b',64),t-interval '2 days',t+interval '1 day');
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt","companyDriverAssignmentId")
 VALUES(s,v,p,g,u,d,t-interval '45 minutes',t-interval '15 minutes',t-interval '9 minutes',NULL),
 (last_share,v,p,g,u,d,t-interval '8 minutes',t+interval '10 minutes',NULL,NULL),
 (cs,cv,cp,cg,gu,cd,t-interval '20 minutes',t-interval '10 minutes',t-interval '10 minutes',ca);
 INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
 SELECT k,gen_random_uuid(),t-offset_m*interval '1 minute',t-offset_m*interval '1 minute'+interval '1 second',
 CASE WHEN expired THEN t-interval '1 second' ELSE t+interval '1 hour' END,x,100,20
 FROM (VALUES(s,36,15.10,false),(s,31,15.10,false),(s,20,15.20,false),(s,17,15.21,true),
 (s,12,15.27,false),(last_share,6,15.30,false),(cs,15,15.80,false)) pts(k,offset_m,x,expired);
 j:=scc.owner_position_history(subj,sid,v,p,g,'PERSONAL');
 IF j->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(j->'points')<>4
 OR (j#>>'{points,0,latitude}')::numeric IS DISTINCT FROM (j#>>'{points,1,latitude}')::numeric
 OR j#>>'{points,1,segmentStart}' IS DISTINCT FROM 'false'
 OR j#>>'{points,2,segmentStart}' IS DISTINCT FROM 'true'
 OR j#>>'{points,3,segmentStart}' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'owned timeline, repeated stationary point, clipped end, expiry or gaps differ'; END IF;
 IF scc.owner_position_history(gs,gsid,v,p,g,'PERSONAL')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_position_history(subj,gsid,v,p,g,'PERSONAL')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_position_history(subj,sid,v,cp,g,'PERSONAL')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_position_history(subj,sid,v,p,cg,'PERSONAL')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_position_history(subj,sid,cv,cp,org,'PERSONAL')->>'status' IS DISTINCT FROM 'denied'
 OR scc.owner_position_history(gs,gsid,cv,cp,org,'COMPANY')->>'status' IS DISTINCT FROM 'denied'
 OR jsonb_array_length(scc.owner_position_history(subj,sid,cv,cp,org,'COMPANY')->'points') IS DISTINCT FROM 1
 THEN RAISE EXCEPTION 'viewer, session, cross-car or company boundary differs'; END IF;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=t WHERE id=ca;
 UPDATE scc."DurableAndroidDevice" SET "revokedAt"=t WHERE id=d;
 IF jsonb_array_length(scc.owner_position_history(subj,sid,cv,cp,org,'COMPANY')->'points') IS DISTINCT FROM 0
 OR jsonb_array_length(scc.owner_position_history(subj,sid,v,p,g,'PERSONAL')->'points') IS DISTINCT FROM 0
 THEN RAISE EXCEPTION 'revoked reporter still produces history'; END IF;
 RAISE NOTICE 'M63 position history owner/driver isolation, stationary fixes, gaps, expiry, revocation and closed grant PASS';
END $test$;
ROLLBACK;
