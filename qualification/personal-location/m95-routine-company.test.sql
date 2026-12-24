\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
DO $test$
DECLARE t timestamptz:=clock_timestamp(); os uuid:=gen_random_uuid(); ose uuid:=gen_random_uuid(); ds uuid:=gen_random_uuid(); dse uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); driver uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); org uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); ass uuid:=gen_random_uuid(); att uuid:=gen_random_uuid(); device uuid:=gen_random_uuid(); share uuid:=gen_random_uuid();
 batch jsonb:='[]'; reply jsonb; secret text:=repeat('b',64); route_id uuid;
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
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(v,p,'Company test route','[[15,100],[15.01,100]]',t-interval '1 hour',t-interval '30 minutes',0) RETURNING id INTO route_id;
 INSERT INTO scc.gps_routine_verified_route VALUES(route_id,t);
 IF scc.gps_routine_policy_owner_v1(ds,dse,v,p,org,'COMPANY',true,jsonb_build_object('action','set','routeId',route_id,'toleranceMeters',200))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver configure';END IF;
 IF scc.gps_routine_policy_owner_v1(os,ose,v,p,org,'COMPANY',true,jsonb_build_object('action','set','routeId',route_id,'toleranceMeters',200))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner configure';END IF;
 IF scc.gps_routine_start_v1('company',device,secret,share,v,p,org,'{"consent":true,"permission":true,"archiveConsent":true,"routineNoticePolicy":"ROUTINE_ROUTE_V1"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'company start';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '2 minutes',"endsAt"=t+interval '7 hours' WHERE id=share;
 UPDATE scc.gps_routine_share SET consented_at=t-interval '2 minutes' WHERE share_id=share;
 FOR i IN 0..3 LOOP
  batch:=batch||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '60 seconds'+i*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.005,'longitude',100.02,'accuracyMeters',5));
 END LOOP;
 IF scc.gps_routine_batch_v1('company',device,secret,share,v,p,g,jsonb_build_object('events',batch),false,false)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong org admitted';END IF;
 reply:=scc.gps_routine_batch_v1('company',device,secret,share,v,p,org,jsonb_build_object('events',batch),false,false);
 IF reply->>'accepted' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=share)<>1 THEN RAISE EXCEPTION 'company routine %',reply;END IF;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(os,ose,NULL)->'events')<>1 OR jsonb_array_length(scc.gps_routine_inbox_v1(ds,dse,NULL)->'events')<>0 THEN RAISE EXCEPTION 'company notice visibility';END IF;
 UPDATE scc."FleetMembership" SET "revokedAt"=clock_timestamp(),status='REVOKED',"updatedAt"=clock_timestamp() WHERE "garageId"=g AND "userId"=o;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(os,ose,NULL)->'events')<>0 THEN RAISE EXCEPTION 'revoked owner';END IF;
 RAISE NOTICE 'M95 company owner, driver, wrong organization, revoke PASS';
END $test$;
ROLLBACK;
