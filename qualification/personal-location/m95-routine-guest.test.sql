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
DO $routine_guest$
DECLARE k q%ROWTYPE; t timestamptz:=clock_timestamp(); route_id uuid; ev jsonb:='[]'; r jsonb;
BEGIN
 SELECT * INTO k FROM q;
 INSERT INTO scc.owner_routine_route_draft(vehicle_id,period_id,name,alignment,source_started_at,source_ended_at,estimated_gap_count) VALUES(k.v,k.p,'Guest fixture route','[[15,100],[15.01,100]]',t-interval '1 hour',t-interval '30 minutes',0) RETURNING id INTO route_id;
 INSERT INTO scc.gps_routine_verified_route VALUES(route_id,t);
 IF scc.gps_routine_policy_owner_v1(k.os,k.ose,k.v,k.p,k.g,'PERSONAL',false,jsonb_build_object('action','set','routeId',route_id,'toleranceMeters',200))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner route';END IF;
 IF scc.gps_routine_start_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'archiveConsent',true,'audienceOwnerId',k.d,'routineNoticePolicy','ROUTINE_ROUTE_V1'))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong audience';END IF;
 IF scc.gps_routine_start_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'archiveConsent',true,'audienceOwnerId',k.o,'routineNoticePolicy','ROUTINE_ROUTE_V1'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'guest route consent';END IF;
 UPDATE scc."PersonalLocationShare" SET "startedAt"=t-interval '1 minute',"endsAt"=least("endsAt",t+interval '7 hours') WHERE id=k.sh;
 UPDATE scc.gps_routine_share SET consented_at=t-interval '1 minute' WHERE share_id=k.sh;
 FOR i IN 0..3 LOOP
  ev:=ev||jsonb_build_array(jsonb_build_object('eventId',gen_random_uuid(),'occurredAt',to_char((t-interval '55 seconds'+i*interval '15 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',15.005,'longitude',100.02,'accuracyMeters',5));
 END LOOP;
 r:=scc.gps_routine_batch_v1('personal-guest',k.handset,repeat('b',64),k.sh,k.v,k.p,k.i,jsonb_build_object('events',ev),false,false);
 IF r->>'accepted' IS DISTINCT FROM '4' OR (SELECT count(*) FROM scc.gps_routine_notice WHERE share_id=k.sh)<>1 THEN RAISE EXCEPTION 'guest route batch %',r;END IF;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(k.os,k.ose,NULL)->'events')<>1 OR jsonb_array_length(scc.gps_routine_inbox_v1(k.ds,k.dse,NULL)->'events')<>0 THEN RAISE EXCEPTION 'guest inbox visibility';END IF;
 IF scc.b09_personal_drive_invitation_action(k.os,k.ose,'revoke',k.i,NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'guest revoke';END IF;
 IF jsonb_array_length(scc.gps_routine_inbox_v1(k.os,k.ose,NULL)->'events')<>0 THEN RAISE EXCEPTION 'revoked guest data visible';END IF;
 RAISE NOTICE 'M95 guest consent scope, actual batch, exact recipient, revoke PASS';
END $routine_guest$;
ROLLBACK;