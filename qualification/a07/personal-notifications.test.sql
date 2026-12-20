BEGIN;
DO $test$
DECLARE
 t timestamptz:=clock_timestamp(); subj uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); usr uuid:=gen_random_uuid();
 guest_subj uuid:=gen_random_uuid(); guest_sid uuid:=gen_random_uuid(); guest uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); v2 uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid();
 r uuid; base jsonb; p2base jsonb; snapshot jsonb; settings jsonb;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(subj),(guest_subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(sid,subj),(guest_sid,guest_subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(usr,subj,t),(guest,guest_subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'PERSONAL','A07 fixture',usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),g,usr,'OWNER',t),(gen_random_uuid(),g,guest,'VIEWER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t),(v2,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 day',t),(p2,v2,g,t-interval '1 day',t);
 INSERT INTO scc."VehicleDocumentExpiry"(id,"vehicleId","periodId",type,"expiresOn","updatedAt") VALUES(gen_random_uuid(),v,p,'ROAD_TAX',(t AT TIME ZONE 'Asia/Bangkok')::date+7,t);
 base:=jsonb_build_object('periodId',p,'action','list');
 p2base:=jsonb_build_object('periodId',p2,'action','list');
 IF NOT has_function_privilege('scc_app_login','scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','scc.personal_notifications(uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','scc.a07_candidates(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'A07 ACL'; END IF;
 IF scc.personal_notifications(guest_subj,guest_sid,v,base)->>'status' IS DISTINCT FROM 'denied'
 OR scc.personal_notifications(subj,guest_sid,v,base)->>'status' IS DISTINCT FROM 'denied'
 OR scc.personal_notifications(subj,sid,v,p2base)->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'A07 scope or invalid session'; END IF;
 snapshot:=scc.personal_notifications(subj,sid,v,base);
 IF snapshot->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(snapshot->'reminders') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'A07 not disabled by default: %',snapshot; END IF;
 settings:=base||'{"action":"setPreference","category":"ROAD_TAX","enabled":true,"daysBefore":[30,7],"expectedRevision":0}'::jsonb;
 snapshot:=scc.personal_notifications(subj,sid,v,settings);
 r:=(snapshot#>>'{reminders,0,id}')::uuid;
 IF r IS NULL OR snapshot#>>'{reminders,0,category}' IS DISTINCT FROM 'ROAD_TAX' THEN RAISE EXCEPTION 'A07 due reminder missing: %',snapshot; END IF;
 IF scc.personal_notifications(subj,sid,v,settings)#>>'{reminders,0,id}' IS DISTINCT FROM r::text
 THEN RAISE EXCEPTION 'A07 duplicate or failed preference retry'; END IF;
 snapshot:=scc.personal_notifications(subj,sid,v2,p2base);
 IF jsonb_array_length(snapshot->'reminders') IS DISTINCT FROM 0 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(snapshot->'preferences') c WHERE c->>'category'='ROAD_TAX' AND c->>'enabled'='true') THEN RAISE EXCEPTION 'A07 recipient preference or vehicle scope changed'; END IF;
 settings:=base||jsonb_build_object('action','ack','reminderId',r);
 snapshot:=scc.personal_notifications(subj,sid,v,settings);
 IF snapshot#>>'{reminders,0,state}' IS DISTINCT FROM 'SENT' THEN RAISE EXCEPTION 'A07 first acknowledgement: %', snapshot; END IF;
 snapshot:=scc.personal_notifications(subj,sid,v,settings);
 IF snapshot#>>'{reminders,0,state}' IS DISTINCT FROM 'SENT' THEN RAISE EXCEPTION 'A07 repeated acknowledgement: %', snapshot; END IF;
 IF (SELECT count(*) FROM scc."NotificationDelivery" WHERE "reminderId"=r AND channel='IN_APP')<>1 THEN RAISE EXCEPTION 'A07 unexpected delivery count'; END IF;
 RAISE NOTICE 'A07 native in-app: default closed, active owner/session/period, candidates/dedupe, account preference and vehicle split, acknowledgement, ACL PASS';
END $test$;
ROLLBACK;
