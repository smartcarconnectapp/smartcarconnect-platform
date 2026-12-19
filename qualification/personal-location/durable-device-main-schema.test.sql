\set ON_ERROR_STOP on
BEGIN;
DO $seed$
DECLARE
 os uuid:='11000000-0000-4000-8000-000000000001';
 ose uuid:='11000000-0000-4000-8000-000000000002';
 o uuid:='11000000-0000-4000-8000-000000000003';
 personal uuid:='11000000-0000-4000-8000-000000000004';
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(os);
 INSERT INTO auth.sessions(id,user_id) VALUES(ose,os);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(o,os,clock_timestamp());
 IF scc.personal_garage(os,ose,'create',personal,'{"nickname":"B09 personal fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'personal create'; END IF;
END;
$seed$;
DO $test$
DECLARE
 t timestamptz:=clock_timestamp();
 os uuid:='11000000-0000-4000-8000-000000000001'; ds uuid:=gen_random_uuid(); xs uuid:=gen_random_uuid();
 ose uuid:='11000000-0000-4000-8000-000000000002'; dse uuid:=gen_random_uuid(); xse uuid:=gen_random_uuid();
 o uuid:='11000000-0000-4000-8000-000000000003'; d uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid(); xg uuid:=gen_random_uuid(); org uuid:=gen_random_uuid(); xorg uuid:=gen_random_uuid();
 v uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); a uuid:=gen_random_uuid();
 personal uuid:='11000000-0000-4000-8000-000000000004'; pg uuid; pp uuid; j jsonb; personal_attempt uuid:=gen_random_uuid();
 attempt uuid:=gen_random_uuid(); drv_attempt uuid:=gen_random_uuid(); handset uuid:=gen_random_uuid(); second uuid:=gen_random_uuid();
 proof text:=repeat('a',64); cred text:=repeat('b',64); rotated text:=repeat('c',64);
 enrolled timestamptz;
BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
 INSERT INTO auth.users(id) VALUES(ds),(xs);
 INSERT INTO auth.sessions(id,user_id) VALUES(dse,ds),(xse,xs);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(d,ds,t),(outsider,xs,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(g,'ORGANIZATION','B09 fixture',o,t),(xg,'ORGANIZATION','B09 foreign',outsider,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(org,g,'B09 fixture','ACTIVE',t),(xorg,xg,'B09 foreign','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(v,g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(p,v,g,t-interval '1 hour',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),g,o,'OWNER',t-interval '1 hour',o,t),(m,g,d,'DRIVER',t-interval '1 hour',o,t),(gen_random_uuid(),xg,outsider,'OWNER',t-interval '1 hour',outsider,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(a,m,g,d,v,p,o,t-interval '1 hour',g,t);
 j:=scc.personal_garage(os,ose,'list',NULL,NULL);
 SELECT (q->>'periodId')::uuid INTO pp FROM jsonb_array_elements(j->'vehicles') q WHERE q->>'id'=personal::text;
 pg:=(j->>'garageId')::uuid;
 IF j->>'status' IS DISTINCT FROM 'ready' OR pp IS NULL OR pg IS NULL THEN RAISE EXCEPTION 'personal fixture creation'; END IF;
 IF scc.b09_durable_android_issue_scope(os,ose,personal,'PERSONAL',pg,pp,NULL,personal_attempt,proof) IS DISTINCT FROM true THEN RAISE EXCEPTION 'personal admission'; END IF;
 IF scc.b09_durable_android_issue_scope(xs,xse,v,'COMPANY',org,p,NULL,attempt,proof) IS DISTINCT FROM false OR
    scc.b09_durable_android_issue_scope(os,xse,v,'COMPANY',org,p,NULL,attempt,proof) IS DISTINCT FROM false OR
    scc.b09_durable_android_issue_scope(os,ose,v,'COMPANY',org,gen_random_uuid(),NULL,attempt,proof) IS DISTINCT FROM false OR
    scc.b09_durable_android_issue_scope(os,ose,v,'COMPANY',xorg,p,NULL,attempt,proof) IS DISTINCT FROM false THEN RAISE EXCEPTION 'scope or session leak'; END IF;
 IF scc.b09_durable_android_issue_scope(os,ose,v,'COMPANY',org,p,NULL,attempt,proof) IS DISTINCT FROM true THEN RAISE EXCEPTION 'company owner admission'; END IF;
 IF scc.b09_durable_android_enrollment_status(xs,xse,attempt) IS NOT NULL OR scc.b09_durable_android_enrollment_status(os,ose,attempt) IS DISTINCT FROM 'pending' THEN RAISE EXCEPTION 'status isolation'; END IF;
 IF NOT EXISTS(SELECT FROM scc.b09_durable_gps_admission(ds,dse,v,g,p) WHERE may_enroll AND NOT may_read_precise) THEN RAISE EXCEPTION 'driver visibility boundary'; END IF;
 IF scc.b09_durable_android_issue_scope(ds,dse,v,'COMPANY',org,p,NULL,drv_attempt,proof) IS DISTINCT FROM true THEN RAISE EXCEPTION 'driver issue'; END IF;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE id=a;
 IF scc.b09_durable_android_claim_route(drv_attempt,proof,second,repeat('d',64)) IS NOT NULL THEN RAISE EXCEPTION 'driver still admitted after revoke'; END IF;
 IF scc.b09_durable_android_claim_route(attempt,repeat('e',64),handset,cred) IS NOT NULL OR
    scc.b09_durable_android_claim_route(attempt,proof,handset,cred) IS DISTINCT FROM handset OR
    scc.b09_durable_android_claim_route(attempt,proof,handset,cred) IS NOT NULL THEN RAISE EXCEPTION 'one-time claim'; END IF;
 IF scc.b09_durable_android_claim_route(personal_attempt,proof,handset,cred) IS DISTINCT FROM handset
 THEN RAISE EXCEPTION 'personal account linking did not reuse its handset'; END IF;
 IF scc.b09_durable_android_enrollment_status(os,ose,personal_attempt) IS DISTINCT FROM 'linked'
 THEN RAISE EXCEPTION 'personal account linking status did not persist'; END IF;
 IF (SELECT count(*) FROM scc."DurableAndroidDevice" WHERE "userId"=o)<>1
 THEN RAISE EXCEPTION 'personal account linking created a duplicate'; END IF;
 IF EXISTS(SELECT FROM scc."PersonalLocationShare") OR EXISTS(SELECT FROM scc."PersonalLocationPoint")
 THEN RAISE EXCEPTION 'enrollment touched personal GPS'; END IF;
 SELECT "enrolledAt" INTO enrolled FROM scc."DurableAndroidDevice" WHERE id=handset;
 UPDATE scc."DurableAndroidDevice" SET "expiresAt"=clock_timestamp()+interval '1 hour' WHERE id=handset;
 IF scc.b09_durable_android_credential_route(handset,cred,'rotate',rotated) IS NULL THEN RAISE EXCEPTION 'rotation refused'; END IF;
 IF NOT EXISTS(SELECT FROM scc."DurableAndroidDevice" WHERE id=handset AND "enrolledAt"=enrolled AND "expiresAt"="renewedAt"+interval '30 days') THEN RAISE EXCEPTION 'same-device timestamp/expiry'; END IF;
 IF scc.b09_durable_android_credential_route(handset,cred,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'old credential accepted'; END IF;
 IF scc.b09_durable_android_revoke(xs,xse,handset) IS DISTINCT FROM false THEN RAISE EXCEPTION 'foreign revoke accepted'; END IF;
 IF scc.b09_durable_android_revoke(os,ose,handset) IS DISTINCT FROM true THEN RAISE EXCEPTION 'own revoke refused'; END IF;
 IF scc.b09_durable_android_credential_route(handset,rotated,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'revoked credential accepted'; END IF;
 IF EXISTS(SELECT FROM scc."TelemetryObservation") OR EXISTS(SELECT FROM scc."MobileTrackingSession") THEN RAISE EXCEPTION 'GPS touched'; END IF;
 IF has_function_privilege('scc_app_login','scc.b09_durable_android_revoke(uuid,uuid,uuid)','EXECUTE') OR
    has_function_privilege('authenticated','scc.b09_durable_android_credential_route(uuid,text,text,text)','EXECUTE') OR
    has_table_privilege('scc_app_login','scc."DurableAndroidDevice"','SELECT') THEN RAISE EXCEPTION 'runtime ACL open'; END IF;
END;
$test$;
ROLLBACK;
SELECT 'PASS B09 main-schema: personal owner, company owner, assigned driver, stale scope, one-time claim, rotation, revoke, GPS zero, ACL closed' AS proof;
