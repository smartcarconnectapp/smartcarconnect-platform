\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
END $guard$;

CREATE TEMP TABLE ids AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() g,gen_random_uuid() org,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() m,gen_random_uuid() a,gen_random_uuid() att,gen_random_uuid() device,gen_random_uuid() share,gen_random_uuid() evt;
DO $seed$ DECLARE i ids%ROWTYPE; t timestamptz:=clock_timestamp(); BEGIN
 SELECT * INTO i FROM ids;
 INSERT INTO auth.users(id) VALUES(i.os),(i.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.ose,i.os),(i.dse,i.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.o,i.os,t),(i.d,i.ds,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'ORGANIZATION','B09 company loopback',i.o,t);
 INSERT INTO scc."FleetOrganization"(id,"garageId","displayName",status,"updatedAt") VALUES(i.org,i.g,'Company fixture','ACTIVE',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(i.v,i.g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '1 hour',t);
 INSERT INTO scc."FleetMembership"(id,"garageId","userId",role,"joinedAt","grantedById","updatedAt")
 VALUES(gen_random_uuid(),i.g,i.o,'OWNER',t-interval '1 hour',i.o,t),(i.m,i.g,i.d,'DRIVER',t-interval '1 hour',i.o,t);
 INSERT INTO scc."FleetDriverAssignment"(id,"membershipId","garageId","userId","vehicleId","periodId","assignedById","startsAt","ownedPeriodGarageId","updatedAt")
 VALUES(i.a,i.m,i.g,i.d,i.v,i.p,i.o,t-interval '1 hour',i.g,t);
END $seed$;
DO $start$ DECLARE i ids%ROWTYPE; BEGIN
 SELECT * INTO i FROM ids;
 IF scc.b09_company_driver_issue_scope(i.os,i.dse,i.v,i.org,i.p,i.att,repeat('a',64)) IS DISTINCT FROM false OR
 scc.b09_company_driver_issue_scope(i.ds,i.dse,i.v,i.org,i.p,i.att,repeat('a',64)) IS DISTINCT FROM true OR
  scc.b09_durable_android_claim_route(i.att,repeat('a',64),i.device,repeat('b',64)) IS DISTINCT FROM i.device THEN RAISE EXCEPTION 'exact device enrollment failed'; END IF;
 IF scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.org,'{"consent":false,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'start',i.share,i.v,i.p,i.g,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.b09_company_phone_location_for_vehicle(i.device,repeat('c',64),'start',i.share,i.v,i.p,i.org,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied' OR
    scc.gps_edge_start_v1('company',i.device,repeat('b',64),i.share,i.v,i.p,i.org,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'exact company start consent and credential checks failed'; END IF;
END $start$;
DO $batch_scope$ DECLARE i ids%ROWTYPE; t timestamptz:=clock_timestamp(); e jsonb; reply jsonb; grant_id uuid:=gen_random_uuid(); new_share uuid:=gen_random_uuid(); BEGIN
 SELECT * INTO i FROM ids;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '1 minute',"endsAt"=least("endsAt",t+interval '7 hours') WHERE id=i.share;
 e:=jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '30 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1,'longitude',2,'accuracyMeters',10),
 jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1.1,'longitude',2.1,'accuracyMeters',20));
 reply:=scc.gps_edge_batch_v1('company',i.device,repeat('b',64),i.share,i.v,i.p,i.org,jsonb_build_object('events',e));
 IF reply->>'accepted' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'legacy company batch %',reply; END IF;
 IF scc.gps_edge_batch_v1('company',i.device,repeat('b',64),i.share,i.v,i.p,i.g,jsonb_build_object('events',e))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong org'; END IF;
 IF scc.b09_company_phone_location_for_vehicle(i.device,repeat('b',64),'stop',i.share,i.v,i.p,i.org,'{}')->>'sharingState' IS DISTINCT FROM 'stopped' THEN RAISE EXCEPTION 'legacy stop'; END IF;
 UPDATE scc."FleetDriverAssignment" SET "revokedAt"=clock_timestamp(),"updatedAt"=clock_timestamp() WHERE id=i.a;

 INSERT INTO scc.company_vehicle_driver_grant(id,organization_id,vehicle_id,period_id,recipient_id,issued_by,issued_at,invite_until,accepted_at,ends_at)
 VALUES(grant_id,i.org,i.v,i.p,i.d,i.o,t-interval '10 minutes',t+interval '1 day',t-interval '5 minutes',t+interval '1 day');
 IF scc.gps_edge_start_v1('company-grant',i.device,repeat('b',64),new_share,i.v,i.p,i.org,'{"consent":true,"permission":true,"archiveConsent":true}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'grant start failed'; END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '1 minute',"endsAt"=least("endsAt",t+interval '7 hours') WHERE id=new_share;
 IF scc.gps_edge_batch_v1('company',i.device,repeat('b',64),new_share,i.v,i.p,i.org,jsonb_build_object('events',e))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'grant incorrectly admitted via legacy'; END IF;
 reply:=scc.gps_edge_batch_v1('company-grant',i.device,repeat('b',64),new_share,i.v,i.p,i.org,jsonb_build_object('events',e));
 IF reply->>'accepted' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'grant batch %',reply; END IF;
 UPDATE scc.company_vehicle_driver_grant SET closed_at=clock_timestamp() WHERE id=grant_id;
 IF scc.gps_edge_batch_v1('company-grant',i.device,repeat('b',64),new_share,i.v,i.p,i.org,jsonb_build_object('events',e))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'grant revoked replay'; END IF;
 RAISE NOTICE 'M90 legacy and grant company raw batch, explicit Stop and revoked grant isolation PASS';
END $batch_scope$;
ROLLBACK;
\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN
 IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF;
END $guard$;
CREATE TEMP TABLE q AS SELECT gen_random_uuid() os,gen_random_uuid() ose,gen_random_uuid() ds,gen_random_uuid() dse,gen_random_uuid() o,gen_random_uuid() d,gen_random_uuid() v,NULL::uuid g,NULL::uuid p,gen_random_uuid() i,gen_random_uuid() replacement,gen_random_uuid() att,gen_random_uuid() stale_att,gen_random_uuid() handset,gen_random_uuid() sh,gen_random_uuid() evt;
DO $seed$ DECLARE k q%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO k FROM q;
 INSERT INTO auth.users(id) VALUES(k.os),(k.ds);
 INSERT INTO auth.sessions(id,user_id) VALUES(k.ose,k.os),(k.dse,k.ds);
 INSERT INTO scc."AppUser"(id,"authSubject","displayName","updatedAt") VALUES(k.o,k.os,'Fixture Owner',clock_timestamp()),(k.d,k.ds,'Fixture Guest',clock_timestamp());
 j:=scc.personal_garage(k.os,k.ose,'create',k.v,'{"nickname":"Guest test fixture"}');
 IF j->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'create fixture vehicle';END IF;
 j:=scc.personal_garage(k.os,k.ose,'list',NULL,NULL);
 UPDATE q SET g=(j->>'garageId')::uuid,p=(SELECT (q->>'periodId')::uuid FROM jsonb_array_elements(j->'vehicles') q WHERE q->>'id'=k.v::text);
END $seed$;
DO $invite$ DECLARE k q%ROWTYPE; BEGIN
 SELECT * INTO k FROM q;
 IF scc.b09_personal_drive_invitation_action(k.os,k.ose,'issue',k.i,k.v,k.g,k.d,NULL,clock_timestamp()+interval '2 hours',k.p)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'issue exact invite'; END IF;
 IF scc.b09_personal_guest_issue_scope(k.ds,k.dse,k.v,k.i,k.p,k.att,repeat('a',64)) THEN RAISE EXCEPTION 'unaccepted invite enrollment';END IF;
 IF scc.b09_personal_drive_invitation_action(k.ds,k.dse,'accept',k.i,NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'accept exact invite'; END IF;
END $invite$;
DO $device$ DECLARE k q%ROWTYPE; BEGIN
 SELECT * INTO k FROM q;
 IF scc.b09_personal_guest_issue_scope(k.os,k.ose,k.v,k.i,k.p,k.att,repeat('a',64))
 OR scc.b09_personal_guest_issue_scope(k.ds,k.dse,k.v,k.i,gen_random_uuid(),k.att,repeat('a',64))
 OR scc.b09_personal_guest_issue_scope(k.ds,k.dse,k.v,k.i,k.p,k.att,repeat('a',64)) IS DISTINCT FROM true
 OR scc.b09_guest_aware_enrollment_status(k.os,k.ose,k.att) IS NOT NULL
 OR scc.b09_durable_android_claim_route(k.att,repeat('a',64),k.handset,repeat('b',64)) IS NOT NULL
 OR scc.b09_guest_aware_claim_route(k.att,repeat('c',64),k.handset,repeat('b',64)) IS NOT NULL
 OR scc.b09_guest_aware_claim_route(k.att,repeat('a',64),k.handset,repeat('b',64)) IS DISTINCT FROM k.handset
 OR scc.b09_guest_aware_claim_route(k.att,repeat('a',64),k.handset,repeat('b',64)) IS NOT NULL
 OR scc.b09_guest_aware_enrollment_status(k.ds,k.dse,k.att) IS DISTINCT FROM 'linked'
 OR NOT scc.b09_personal_guest_issue_scope(k.ds,k.dse,k.v,k.i,k.p,k.stale_att,repeat('d',64))
 THEN RAISE EXCEPTION 'guest account challenge isolation, claim, or replay';END IF;
END $device$;
DO $consent$ DECLARE k q%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO k FROM q;
 j:=scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'audience',k.sh,k.v,k.p,k.i,'{}');
 IF j IS DISTINCT FROM jsonb_build_object('status','ready','ownerLabel','Fixture Owner','audienceOwnerId',k.o)
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'start',k.sh,k.v,k.p,k.i,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'start',k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'audienceOwnerId',k.d))->>'status' IS DISTINCT FROM 'denied'
 OR scc.gps_edge_start_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'audienceOwnerId',k.o,'archiveConsent',true))->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'named recipient consent isolation';END IF;
END $consent$;
DO $batch_guest$ DECLARE k q%ROWTYPE; t timestamptz:=clock_timestamp(); e jsonb; reply jsonb; BEGIN
 SELECT * INTO k FROM q;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '1 minute',"endsAt"=least("endsAt",t+interval '7 hours') WHERE id=k.sh;
 e:=jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '30 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1,'longitude',2,'accuracyMeters',10),
 jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1.1,'longitude',2.1,'accuracyMeters',20));
 reply:=scc.gps_edge_batch_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('events',e));
 IF reply->>'accepted' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'guest batch %',reply; END IF;
 IF scc.gps_edge_batch_v1('personal',k.handset,repeat('b',64),k.sh,k.v,k.p,k.g,jsonb_build_object('events',e))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'guest incorrect personal admission'; END IF;
 IF scc.b09_personal_drive_invitation_action(k.os,k.ose,'revoke',k.i,NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'guest revoke failed'; END IF;
 IF scc.gps_edge_batch_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('events',e))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'guest revoked replay'; END IF;
 RAISE NOTICE 'M90 guest batch and exact audience/role/revoke isolation PASS';
END $batch_guest$;
ROLLBACK;
