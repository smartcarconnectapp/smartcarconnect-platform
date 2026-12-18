-- B05 targeted, disposable PG only. Reuses B01 writer setup to create one observation.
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
 pair text:=repeat('a',64); device text:=repeat('b',64); next_device text:=repeat('c',64); r jsonb; body jsonb; receipt uuid; lo timestamptz; hi timestamptz; cat uuid; odo uuid:=gen_random_uuid(); personal_g uuid:=gen_random_uuid(); personal_v uuid:=gen_random_uuid(); personal_p uuid:=gen_random_uuid(); fleet_use uuid:=gen_random_uuid(); mixed_a uuid:=gen_random_uuid();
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

 lo:=t-interval '5 minutes'; hi:=t-interval '1 second';
 SELECT id INTO cat FROM scc."ExpenseCategory" WHERE code='MAINTENANCE';
 IF cat IS NULL THEN RAISE EXCEPTION 'fixture category not seeded'; END IF;
 INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,status,"recordedById","updatedAt")
 VALUES(gen_random_uuid(),v,p,cat,lo,1200,'THB','GENERAL','ACTIVE',o,t),
 (gen_random_uuid(),v,p,cat,lo+interval '1 minute',300,'THB','GENERAL','ACTIVE',o,t),
 (gen_random_uuid(),v,p,cat,hi,999,'THB','GENERAL','ACTIVE',o,t),
 (gen_random_uuid(),v,p,cat,lo+interval '1 minute',700,'THB','GENERAL','VOIDED',o,t);
 INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"verificationStatus","recordedById","updatedAt")
 VALUES(gen_random_uuid(),v,p,lo,100,'MANUAL','VERIFIED',o,t),(odo,v,p,hi,160,'MANUAL','VERIFIED',o,t);
 INSERT INTO scc."OdometerRecord"(id,"vehicleId","periodId","occurredAt","valueKm",source,"verificationStatus","recordedById","updatedAt","correctionOfId")
 VALUES(gen_random_uuid(),v,p,hi,150,'MANUAL','VERIFIED',o,t,odo);
 r:=scc.b05_vehicle_cost(owner_subject,owner_session,a,lo,hi);
 IF r->>'status' IS DISTINCT FROM 'ready' OR (r#>>'{cash,0,minorUnits}')::numeric IS DISTINCT FROM 150000
 OR (r#>>'{cash,0,entryCount}')::numeric IS DISTINCT FROM 2 OR (r->>'verifiedMeters')::numeric IS DISTINCT FROM 50000
 OR r#>'{cash,0,note}' IS NOT NULL THEN RAISE EXCEPTION 'canonical projection: %, %, %',r->>'status',r->'cash',r->>'verifiedMeters'; END IF;
 r:=scc.b05_vehicle_cost(owner_subject,owner_session,a,lo+interval '1 second',hi);
 IF r->>'verifiedMeters' IS NOT NULL THEN RAISE EXCEPTION 'mixed cutoff emitted ratio basis'; END IF;
 IF scc.b05_vehicle_cost(foreign_subject,foreign_session,a,lo,hi) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b05_vehicle_cost(driver_subject,driver_session,a,lo,hi) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b05_vehicle_cost(owner_subject,foreign_session,a,lo,hi) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 THEN RAISE EXCEPTION 'unauthorized cost data'; END IF;
 IF scc.b05_vehicle_cost(owner_subject,owner_session,a,lo-interval '24 hours',hi) IS DISTINCT FROM '{"status":"invalid"}'::jsonb
 THEN RAISE EXCEPTION 'unbounded request accepted'; END IF;
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(personal_g,'PERSONAL','private fixture',outsider,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),personal_g,outsider,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(personal_v,personal_g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt")
 VALUES(personal_p,personal_v,personal_g,t-interval '1 day',t);
 INSERT INTO scc."FleetVehicleUse"(id,"garageId","vehicleId","periodId","ownerUserId","acceptedById","startsAt","updatedAt")
 VALUES(fleet_use,g,personal_v,personal_p,outsider,o,t-interval '1 hour',t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","fleetUseId","updatedAt")
 VALUES(mixed_a,fm,g,d,personal_v,personal_p,o,t-interval '30 minutes',NULL,fleet_use,t);
 INSERT INTO scc."Expense"(id,"vehicleId","periodId","categoryId","occurredAt",amount,currency,kind,status,"recordedById","updatedAt")
 VALUES(gen_random_uuid(),personal_v,personal_p,cat,lo,8888,'THB','GENERAL','ACTIVE',outsider,t);
 IF scc.b05_vehicle_cost(owner_subject,owner_session,mixed_a,lo,hi) IS DISTINCT FROM '{"status":"mixed_use_not_supported"}'::jsonb
 THEN RAISE EXCEPTION 'private mixed-use ledger became visible'; END IF;
 IF has_function_privilege('anon','scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.b05_vehicle_cost(uuid,uuid,uuid,timestamptz,timestamptz)','EXECUTE')
 THEN RAISE EXCEPTION 'B05 RPC ACL mismatch'; END IF;
 RAISE NOTICE 'B05 canonical cash, exact bounds, correction, role/session denial, mixed-use isolation and ACL PASS';
END $test$;
ROLLBACK;