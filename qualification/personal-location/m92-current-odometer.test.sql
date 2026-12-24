\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database()<>'scc' OR inet_server_addr()<>'127.0.0.1'::inet THEN RAISE EXCEPTION 'isolated loopback only'; END IF; END $guard$;
CREATE TEMP TABLE m92_fixture AS SELECT gen_random_uuid() subj,gen_random_uuid() sess,gen_random_uuid() usr,gen_random_uuid() g,gen_random_uuid() v,gen_random_uuid() p,gen_random_uuid() d,gen_random_uuid() share,gen_random_uuid() b,gen_random_uuid() low,gen_random_uuid() high,gen_random_uuid() correction,gen_random_uuid() reset_id;
GRANT SELECT ON m92_fixture TO scc_app_login;
DO $seed$
DECLARE i m92_fixture%ROWTYPE; t timestamptz:=statement_timestamp(); j jsonb;
BEGIN
 SELECT * INTO i FROM m92_fixture;
 INSERT INTO auth.users(id) VALUES(i.subj);
 INSERT INTO auth.sessions(id,user_id) VALUES(i.sess,i.subj);
 INSERT INTO scc."AppUser"(id,"authSubject","updatedAt") VALUES(i.usr,i.subj,t);
 INSERT INTO scc."Garage"(id,kind,name,"createdById","updatedAt") VALUES(i.g,'PERSONAL','isolated current mileage',i.usr,t);
 INSERT INTO scc."GarageMembership"(id,"garageId","userId",role,"updatedAt") VALUES(gen_random_uuid(),i.g,i.usr,'OWNER',t);
 INSERT INTO scc."Vehicle"(id,"garageId","updatedAt") VALUES(i.v,i.g,t);
 INSERT INTO scc."VehicleOwnershipPeriod"(id,"vehicleId","garageId","startedAt","updatedAt") VALUES(i.p,i.v,i.g,t-interval '2 days',t);
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt") VALUES(i.d,i.usr,repeat('a',64),t-interval '1 day',t+interval '1 day');
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','odometer','requestId',i.b,'occurredAt',to_char((t-interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'initial anchor %',j; END IF;
 INSERT INTO scc."PersonalLocationShare"(id,"vehicleId","periodId","garageId","userId","deviceId","startedAt","endsAt","stoppedAt")
 VALUES(i.share,i.v,i.p,i.g,i.usr,i.d,t-interval '40 minutes',t-interval '30 minutes',t-interval '35 minutes');
 INSERT INTO scc.gps_edge_share_consent VALUES(i.share,t-interval '40 minutes',1);
 FOR k IN 0..3 LOOP
  INSERT INTO scc."PersonalLocationPoint"("shareId","eventId","occurredAt","receivedAt","expiresAt",latitude,longitude,"accuracyMeters")
  VALUES(i.share,gen_random_uuid(),t-interval '39 minutes'+k*interval '15 seconds',t-interval '38 minutes',t+interval '6 days',15.0+k*.002,100.0,5);
 END LOOP;
END $seed$;
DO $test$
DECLARE i m92_fixture%ROWTYPE; j jsonb; t timestamptz:=statement_timestamp(); actual_id uuid;
BEGIN
 SELECT * INTO i FROM m92_fixture;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.b);
 IF j->>'estimatedKm' IS DISTINCT FROM '100001' OR j->>'approximate' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'initial distance %',j; END IF;
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','odometer','requestId',i.low,'occurredAt',to_char((t-interval '1 minute') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100000'));
 IF j->>'status'<>'ready' OR j#>>'{latestActual,id}'<>i.low::text THEN RAISE EXCEPTION 'historical actual not preserved %',j;END IF;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.low);
 IF j->>'estimatedKm' IS DISTINCT FROM '100001' OR j->>'baselineRecordId' IS DISTINCT FROM i.b::text THEN RAISE EXCEPTION 'lower activity reduced latest %',j;END IF;
 -- Higher even if its stated event time predates the most recent historical entry.
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','odometer','requestId',i.high,'occurredAt',to_char((t-interval '10 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','100010'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'higher historical event %',j;END IF;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.low);
 IF j->>'estimatedKm' IS DISTINCT FROM '100010' OR j->>'baselineRecordId' IS DISTINCT FROM i.high::text OR j->>'approximate' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'higher event ignored / double count %',j;END IF;
 IF scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.high)->>'status'<>'unknown' THEN RAISE EXCEPTION 'stale request accepted';END IF;
 IF scc.gps_current_mileage_v2(gen_random_uuid(),i.sess,i.v,i.p,i.low)->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign scope allowed';END IF;
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','correction','requestId',i.correction,'correctionOfId',i.high,'odometerKm','100005'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'explicit correction %',j;END IF;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.low);
 IF j->>'estimatedKm' IS DISTINCT FROM '100005' OR j->>'baselineRecordId' IS DISTINCT FROM i.correction::text THEN RAISE EXCEPTION 'explicit correction not reflected %',j;END IF;
 -- All actual history remains untouched.
 IF (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"=i.v AND "periodId"=i.p)<>4 THEN RAISE EXCEPTION 'actual history count';END IF;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r
 WHERE has_function_privilege(r,'scc.gps_current_anchor_v2(uuid,uuid,uuid)','EXECUTE') OR has_function_privilege(r,'scc.gps_current_distance_v2(uuid,uuid,timestamptz)','EXECUTE') OR has_function_privilege(r,'scc.gps_current_promote_v2()','EXECUTE') OR has_table_privilege(r,'scc.gps_current_odometer_v2','SELECT')) THEN RAISE EXCEPTION 'private state ACL leak'; END IF;
END $test$;
SET LOCAL ROLE scc_app_login;
DO $acl$ DECLARE i m92_fixture%ROWTYPE; j jsonb;BEGIN
 SELECT * INTO i FROM m92_fixture;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.low);
 IF j->>'estimatedKm' IS DISTINCT FROM '100005' THEN RAISE EXCEPTION 'scoped runtime read failed %',j;END IF;
END $acl$;
RESET ROLE;
DO $activities$
DECLARE i m92_fixture%ROWTYPE; j jsonb; t timestamptz:=clock_timestamp(); fuel_id uuid:=gen_random_uuid(); service_id uuid:=gen_random_uuid(); expense_id uuid:=gen_random_uuid(); x jsonb; observed uuid;
BEGIN
 SELECT * INTO i FROM m92_fixture;
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','fuel','requestId',fuel_id,'occurredAt',to_char((t-interval '5 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','300','odometerKm','100004'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'fuel write %',j;END IF;
 observed:=(j#>>'{latestActual,id}')::uuid;
 IF scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,observed)->>'estimatedKm'<>'100005' THEN RAISE EXCEPTION 'lower fuel reduced current'; END IF;
 j:=scc.personal_services(i.subj,i.sess,i.v,jsonb_build_object('action','record','requestId',service_id,'performedAt',to_char((t-interval '4 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'workType','engine oil','odometerKm','100020','tasks','["ENGINE_OIL"]'::jsonb,'nextIntervalsKm','{"ENGINE_OIL":"10000"}'::jsonb));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'higher service write %',j;END IF;
 SELECT id INTO observed FROM scc.gps_mileage_actual_v1(i.v,i.p);
 IF scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,observed)->>'estimatedKm'<>'100020' THEN RAISE EXCEPTION 'higher service not promoted'; END IF;
 j:=scc.personal_expenses(i.subj,i.sess,i.v,jsonb_build_object('action','record','requestId',expense_id,'occurredAt',to_char((t-interval '3 seconds') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','50','category','TOLL','odometerKm','100002','scope','vehicle','period',to_char(t AT TIME ZONE 'Asia/Bangkok','YYYY-MM')));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'expense write %',j;END IF;
 SELECT id INTO observed FROM scc.gps_mileage_actual_v1(i.v,i.p);
 IF scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,observed)->>'estimatedKm'<>'100020' THEN RAISE EXCEPTION 'lower expense reduced current'; END IF;
 j:=scc.personal_maintenance(i.subj,i.sess,i.v,'{"action":"list"}');
 SELECT z INTO x FROM jsonb_array_elements(j->'items') z WHERE z->>'code'='ENGINE_OIL';
 IF x->>'dueKm' IS DISTINCT FROM '110020' THEN RAISE EXCEPTION 'historical activity disrupted service target %',x;END IF;
 j:=scc.personal_usage(i.subj,i.sess,i.v,jsonb_build_object('action','reset','requestId',i.reset_id,'occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'odometerKm','200','resetReason','fixture explicit meter replacement'));
 IF j->>'status'<>'ready' THEN RAISE EXCEPTION 'reset %',j;END IF;
END $activities$;
DO $reset$ DECLARE i m92_fixture%ROWTYPE; j jsonb;BEGIN
 SELECT * INTO i FROM m92_fixture;
 j:=scc.gps_current_mileage_v2(i.subj,i.sess,i.v,i.p,i.reset_id);
 IF j->>'estimatedKm' IS DISTINCT FROM '200' THEN RAISE EXCEPTION 'explicit reset not reflected %',j;END IF;
END $reset$;
ROLLBACK;
SELECT 'M92_CURRENT_ODOMETER_POLICY_PASS';
