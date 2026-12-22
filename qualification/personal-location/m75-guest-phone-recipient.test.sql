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
 IF j IS DISTINCT FROM jsonb_build_object('status','ready','ownerLabel','Fixture Owner','audienceOwnerId',k.o) THEN RAISE EXCEPTION 'named owner changed'; END IF;
 UPDATE scc."AppUser" SET "displayName"=NULL WHERE id=k.o;
 j:=scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'audience',k.sh,k.v,k.p,k.i,'{}');
 IF j IS DISTINCT FROM jsonb_build_object('status','ready','ownerLabel','เจ้าของรถ · บัญชีลงท้าย '||right(k.o::text,8),'audienceOwnerId',k.o)
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'start',k.sh,k.v,k.p,k.i,'{"consent":true,"permission":true}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'start',k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'audienceOwnerId',k.d))->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'start',k.sh,k.v,k.p,k.i,jsonb_build_object('consent',true,'permission',true,'audienceOwnerId',k.o))->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'named recipient consent isolation';END IF;
END $consent$;
DO $receipt$ DECLARE k q%ROWTYPE; body jsonb; BEGIN
 SELECT * INTO k FROM q;
 body:=jsonb_build_object('eventId',k.evt,'occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1.234,'longitude',2.345,'accuracyMeters',12);
 IF scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'ingest',k.sh,k.v,k.p,k.i,body) IS DISTINCT FROM '{"status":"ready","replayed":false}'::jsonb
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'ingest',k.sh,k.v,k.p,k.i,body) IS DISTINCT FROM '{"status":"ready","replayed":true}'::jsonb
 THEN RAISE EXCEPTION 'one scoped accepted receipt';END IF;
END $receipt$;
DO $read$ DECLARE k q%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO k FROM q;
 j:=scc.b09_personal_owner_guest_location(k.os,k.ose,k.v,k.p,k.g);
 IF (j->>'sharingState',j->>'reporterRole',(j#>>'{latest,latitude}')::numeric) IS DISTINCT FROM ('sharing','guest',1.234::numeric)
 OR scc.b09_personal_owner_guest_location(k.ds,k.dse,k.v,k.p,k.g) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_owner_location_guest_compatible(k.ds,k.dse,k.v,k.p,k.g) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR scc.b09_personal_guest_status(k.ds,k.dse,k.v,k.p,k.i) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"sharing"}'::jsonb
 THEN RAISE EXCEPTION 'guest status / exact owner private map';END IF;
 IF scc.b09_personal_drive_invitation_action(k.os,k.ose,'revoke',k.i,NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
 OR scc.b09_personal_drive_invitation_action(k.os,k.ose,'issue',k.replacement,k.v,k.g,k.d,NULL,clock_timestamp()+interval '2 hours',k.p)->>'status' IS DISTINCT FROM 'ready'
 OR scc.b09_personal_drive_invitation_action(k.ds,k.dse,'accept',k.replacement,NULL,NULL,NULL,NULL,NULL,NULL)->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'replacement invitation fixtures';END IF;
END $read$;
DO $closed$ DECLARE k q%ROWTYPE; j jsonb; BEGIN
 SELECT * INTO k FROM q;
 j:=scc.b09_owner_location_guest_compatible(k.os,k.ose,k.v,k.p,k.g);
 IF (j->>'sharingState',j->'latest') IS DISTINCT FROM ('stopped','null'::jsonb)
 OR scc.b09_guest_aware_claim_route(k.stale_att,repeat('d',64),gen_random_uuid(),repeat('e',64)) IS NOT NULL
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'permit',k.sh,k.v,k.p,k.i,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'permit',k.sh,k.v,k.p,k.replacement,'{}')->>'status' IS DISTINCT FROM 'denied'
 OR scc.b09_personal_guest_phone_location(k.handset,repeat('b',64),'stop',k.sh,k.v,k.p,k.i,'{}')->>'sharingState' IS DISTINCT FROM 'stopped'
 OR scc.b09_personal_guest_status(k.ds,k.dse,k.v,k.p,k.i) IS DISTINCT FROM '{"status":"denied"}'::jsonb
 OR has_function_privilege('scc_app_login','scc.b09_guest_aware_claim_route(uuid,text,uuid,text)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','scc.b09_personal_guest_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','EXECUTE')
 OR has_table_privilege('scc_app_login','scc."PersonalGuestAndroidChallenge"','SELECT')
 THEN RAISE EXCEPTION 'old or replacement invite revived sharing/claim, or runtime grant opened';END IF;
END $closed$;
ROLLBACK;
SELECT 'PASS M75 guest fallback: accepted invitation, bound one-use handset claim, exact named consent, private map/status, revoke+replacement fences, Stop, exact runtime grant only' AS proof;
