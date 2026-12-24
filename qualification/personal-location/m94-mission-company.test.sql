\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); os uuid:=gen_random_uuid(); ose uuid:=gen_random_uuid(); ds uuid:=gen_random_uuid(); dse uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); driver uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); org uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); ass uuid:=gen_random_uuid(); att uuid:=gen_random_uuid(); device uuid:=gen_random_uuid(); share uuid:=gen_random_uuid();
 batch jsonb:='[]'; reply jsonb; secret text:=repeat('b',64);
BEGIN
 INSERT INTO auth.users(id) VALUES(os),(ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(ose,os),(dse,ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,os,t),(driver,ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','company speed fixture',o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(org,g,'Company speed fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 hour',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt") VALUES(gen_random_uuid(),g,o,'OWNER',t-interval '1 hour',o,t),(m,g,driver,'DRIVER',t-interval '1 hour',o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt") VALUES(ass,m,g,driver,v,p,o,t-interval '1 hour',g,t);
 IF scc.b09_company_driver_issue_scope(ds,dse,v,org,p,att,repeat('a',64)) IS DISTINCT FROM true OR scc.b09_durable_android_claim_route(att,repeat('a',64),device,secret) IS DISTINCT FROM device THEN RAISE EXCEPTION 'driver enrollment';END IF;
 IF scc.gps_speed_owner_v1(ds,dse,'COMPANY',v,p,org,'set',80,true,NULL)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver may not configure';END IF;
 IF scc.gps_speed_owner_v1(os,ose,'COMPANY',v,p,org,'set',100,true,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company owner preference';END IF;
 UPDATE scc.gps_speed_pref SET changed_at=t-interval '3 minutes' WHERE period_id=p;
 IF scc.gps_edge_start_v1('company',device,secret,share,v,p,org,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company start';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '2 minutes',"endsAt"=t+interval '7 hours' WHERE id=share;
 IF scc.gps_mission_owner_v1(ds,dse,'COMPANY',v,p,org,'get',NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'driver mission scope';END IF;
 IF scc.gps_mission_owner_v1(os,ose,'COMPANY',v,p,org,'set',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'label','Company test','latitude',15,'longitude',100,'radiusMeters',100,'dwellMinutes',30,'notifyOverrun',false)))->>'status'<>'ready' THEN RAISE EXCEPTION 'company mission set';END IF;
 FOR i IN 0..3 LOOP
  batch:=batch||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '60 seconds'+i*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15+i*.005,'longitude',100,'accuracyMeters',5));
 END LOOP;
 IF scc.gps_mission_batch_v1('company',device,secret,share,v,p,g,jsonb_build_object('events',batch),true)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong org admitted';END IF;
 reply:=scc.gps_mission_batch_v1('company',device,secret,share,v,p,org,jsonb_build_object('events',batch),true);
 IF reply->>'accepted' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_speed_notice WHERE share_id=share)<>1 THEN RAISE EXCEPTION 'company fallback speed %',reply;END IF;
 IF jsonb_array_length(scc.gps_speed_owner_v1(os,ose,NULL,NULL,NULL,NULL,'inbox',NULL,NULL,NULL)->'events')<>1 OR
 jsonb_array_length(scc.gps_speed_owner_v1(ds,dse,NULL,NULL,NULL,NULL,'inbox',NULL,NULL,NULL)->'events')<>0 THEN RAISE EXCEPTION 'company visibility';END IF;
 UPDATE scc."FleetMembership" SET "revokedAt"=clock_timestamp(),status='REVOKED',"updatedAt"=clock_timestamp() WHERE "garageId"=g AND "userId"=o;
 IF jsonb_array_length(scc.gps_speed_owner_v1(os,ose,NULL,NULL,NULL,NULL,'inbox',NULL,NULL,NULL)->'events')<>0 THEN RAISE EXCEPTION 'revoked owner can see incident';END IF;
 IF scc.gps_mission_owner_v1(os,ose,'COMPANY',v,p,org,'get',NULL)->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked company owner mission access';END IF;
 RAISE NOTICE 'M94 company owner/driver scope, existing speed wrapper, revoked owner PASS';
END $test$;
ROLLBACK;
