BEGIN;
DO $test$
DECLARE
 t timestamptz(3):=date_trunc('milliseconds',clock_timestamp());
 os uuid:=gen_random_uuid(); ob uuid:=gen_random_uuid();
 ds uuid:=gen_random_uuid(); db uuid:=gen_random_uuid();
 xs uuid:=gen_random_uuid(); xb uuid:=gen_random_uuid();
 o uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); x uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid();
 i uuid:=gen_random_uuid(); j uuid:=gen_random_uuid();
 inv_sig text:='scc.b09_personal_drive_invitation_action(uuid,uuid,text,uuid,uuid,uuid,uuid,timestamptz,timestamptz,uuid)';
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet
  THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(os),(ds),(xs);
 INSERT INTO auth.sessions(id,user_id) VALUES(ob,os),(db,ds),(xb,xs);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,os,t),(d,ds,t),(x,xs,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','fixture personal',o,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt")
  VALUES(gen_random_uuid(),g,o,'OWNER',t),(gen_random_uuid(),g,d,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt")
  VALUES(p,v,g,t-interval '1 day',t);
 IF scc.b09_personal_drive_invitation_action(os,xb,'issue',i,v,g,d,t,t+interval '1 hour')->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_personal_drive_invitation_action(ds,db,'issue',i,v,g,x,t,t+interval '1 hour')->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_personal_drive_invitation_action(os,ob,'issue',i,v,g,d,t,t+interval '31 days')->>'status' IS DISTINCT FROM 'invalid'
  THEN RAISE EXCEPTION 'caller isolation or expiry failure'; END IF;
 IF scc.b09_personal_drive_invitation_action(os,ob,'issue',i,v,g,d,t,t+interval '1 hour')->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'legitimate owner rejected'; END IF;
 IF scc.b09_personal_drive_invitation_action(os,ob,'issue',j,v,g,d,t,t+interval '1 hour')->>'status' IS DISTINCT FROM 'conflict'
  OR scc.b09_personal_drive_invitation_action(os,ob,'issue',j,v,g,x,t+interval '5 min',t+interval '1 hour')->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'multiple driver/duplicate rule'; END IF;
 IF jsonb_array_length(scc.b09_personal_drive_invitation_action(ds,db,'list',NULL,NULL,NULL,NULL,NULL,NULL)->'invitations') IS DISTINCT FROM 1
  OR scc.b09_personal_drive_invitation_action(xs,xb,'accept',i,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
  OR scc.b09_lock_active_personal_invitation(i,d,v,g,p) IS NOT NULL
  THEN RAISE EXCEPTION 'pending invite leaked or activated'; END IF;
 IF scc.b09_personal_drive_invitation_action(ds,db,'accept',i,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  OR scc.b09_personal_drive_invitation_action(xs,xb,'accept',j,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'accept failed'; END IF;

 IF jsonb_array_length(scc.b09_drive_vehicle_choices(os,ob,NULL,NULL)->'choices') IS DISTINCT FROM 1
  OR scc.b09_drive_vehicle_choices(os,ob,NULL,NULL)#>>'{choices,0,accessBasis}' IS DISTINCT FROM 'VEHICLE_OWNER'
  OR jsonb_array_length(scc.b09_drive_vehicle_choices(ds,db,NULL,NULL)->'choices') IS DISTINCT FROM 1
  OR jsonb_array_length(scc.b09_drive_vehicle_choices(xs,xb,NULL,NULL)->'choices') IS DISTINCT FROM 0
  OR jsonb_array_length(scc.b09_drive_vehicle_choices(os,ob,g,v)->'choices') IS DISTINCT FROM 0
  OR scc.b09_drive_vehicle_choices(os,xb,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'vehicle chooser leaked or omitted vehicle'; END IF;
 IF scc.b09_lock_active_personal_invitation(i,d,v,g,p) IS NULL
  OR scc.b09_lock_active_personal_invitation(i,d,v,g,gen_random_uuid()) IS NOT NULL
  OR scc.b09_lock_active_personal_invitation(i,x,v,g,p) IS NOT NULL
  OR scc.b09_lock_active_personal_invitation(j,x,v,g,p) IS NOT NULL
  THEN RAISE EXCEPTION 'wrong person, period or time admitted'; END IF;
 IF scc.b09_personal_drive_invitation_action(os,ob,'revoke',i,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'owner revoke failed'; END IF;
 IF scc.b09_lock_active_personal_invitation(i,d,v,g,p) IS NOT NULL
  OR jsonb_array_length(scc.b09_drive_vehicle_choices(ds,db,NULL,NULL)->'choices') IS DISTINCT FROM 0
  OR scc.b09_personal_drive_invitation_action(ds,db,'accept',i,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'denied'
  THEN RAISE EXCEPTION 'revoked grant usable'; END IF;
 IF scc.b09_personal_drive_invitation_action(xs,xb,'revoke',j,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
  THEN RAISE EXCEPTION 'recipient withdrawal failed'; END IF;
 IF EXISTS (SELECT 1 FROM scc."TelemetryObservation") OR EXISTS (SELECT 1 FROM scc."MobileTrackingSession")
  OR EXISTS (SELECT 1 FROM scc."FleetOrganization")
  OR has_function_privilege('anon',inv_sig,'EXECUTE') OR has_function_privilege('authenticated',inv_sig,'EXECUTE')
  OR has_function_privilege('service_role',inv_sig,'EXECUTE') OR has_function_privilege('scc_app_login',inv_sig,'EXECUTE')
  THEN RAISE EXCEPTION 'candidate leaked execution/telemetry/fleet'; END IF;
END $test$;
ROLLBACK;
SELECT 'B09_PERSONAL_INVITATIONS_PG_PASS';
