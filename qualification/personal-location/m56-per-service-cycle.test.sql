\set ON_ERROR_STOP on
BEGIN;
INSERT INTO auth.users(id) VALUES (md5('m56-owner')::uuid),(md5('m56-other')::uuid);
INSERT INTO auth.sessions(id,user_id) SELECT md5(k||'-session')::uuid,md5(k)::uuid FROM unnest(ARRAY['m56-owner','m56-other']) k;
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE owner_id uuid:=md5('m56-owner')::uuid; os uuid:=md5('m56-owner-session')::uuid;
 other_id uuid:=md5('m56-other')::uuid; ot uuid:=md5('m56-other-session')::uuid;
 v uuid:=md5('m56-car')::uuid; w uuid:=md5('m56-second')::uuid;
 r jsonb; p jsonb; e jsonb; t text; t2 text; invalid_id uuid:=md5('m56-invalid')::uuid;
BEGIN
 IF scc.identity_admit(owner_id,os)->>'status' IS DISTINCT FROM 'active'
 OR scc.identity_admit(other_id,ot)->>'status' IS DISTINCT FROM 'active'
 OR scc.personal_garage(owner_id,os,'create',v,'{"nickname":"Local M56 car"}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.personal_garage(owner_id,os,'create',w,'{"nickname":"Local M56 second"}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'fixture setup'; END IF;
 t:=to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
 p:=jsonb_build_object('action','record','requestId',md5('m56-first')::uuid,'performedAt',t,'workType','oil and tires',
 'odometerKm','100000','tasks',jsonb_build_array('ENGINE_OIL','TIRE_REPLACEMENT'),'nextIntervalsKm','{"ENGINE_OIL":"10000","TIRE_REPLACEMENT":"40000"}'::jsonb);
 IF scc.personal_services(other_id,ot,v,p)->>'status' IS DISTINCT FROM 'denied'
 OR scc.personal_services(owner_id,os,v,p||jsonb_build_object('requestId',invalid_id,'nextIntervalsKm','{"ENGINE_OIL":"10000"}'::jsonb))->>'status' IS DISTINCT FROM 'invalid'
 OR scc.personal_services(owner_id,os,v,p||jsonb_build_object('requestId',invalid_id,'odometerKm',NULL))->>'status' IS DISTINCT FROM 'invalid'
 OR scc.personal_services(owner_id,os,v,p||jsonb_build_object('requestId',invalid_id,'nextIntervalsKm','{"ENGINE_OIL":"10000","TIRE_REPLACEMENT":"0"}'::jsonb))->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'denied, missing or invalid interval accepted'; END IF;
 r:=scc.personal_services(owner_id,os,v,p);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r#>>'{entries,0,nextIntervals,0,dueKm}' IS DISTINCT FROM '110000'
 OR scc.personal_services(owner_id,os,v,p)->>'replayed' IS DISTINCT FROM 'true'
 OR scc.personal_services(owner_id,os,v,p||'{"nextIntervalsKm":{"ENGINE_OIL":"8000","TIRE_REPLACEMENT":"40000"}}')->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'canonical event or replay %',r; END IF;
 PERFORM pg_sleep(.05);
 t2:=to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
 r:=scc.personal_services(owner_id,os,v,p||jsonb_build_object('requestId',md5('m56-second-service')::uuid,'performedAt',t2,
 'odometerKm','108000','workType','oil changed grade','tasks','["ENGINE_OIL"]'::jsonb,'nextIntervalsKm','{"ENGINE_OIL":"7000"}'::jsonb));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second event %',r;END IF;
 r:=scc.personal_services(owner_id,os,v,p||jsonb_build_object('requestId',md5('m56-other-service')::uuid,'performedAt',t2,
 'odometerKm','108000','workType','Other driveline service','tasks','[]'::jsonb,'nextIntervalsKm','{}'::jsonb,'customIntervalKm','12000'));
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'custom per-car cycle %',r;END IF;
 -- statement_timestamp() is fixed for this DO statement; read in a new command below.
END $test$;
DO $check$
DECLARE a uuid:=md5('m56-owner')::uuid; s uuid:=md5('m56-owner-session')::uuid;
 v uuid:=md5('m56-car')::uuid; w uuid:=md5('m56-second')::uuid; r jsonb; x jsonb;
BEGIN
 r:=scc.personal_maintenance(a,s,v,'{"action":"list"}');
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'code'='ENGINE_OIL';
 IF x->>'dueKm' IS DISTINCT FROM '115000' OR x->>'serviceIntervalKm' IS DISTINCT FROM '7000' OR x->>'reason' IS DISTINCT FROM 'SERVICE_INTERVAL' THEN RAISE EXCEPTION 'latest oil cycle %',x;END IF;
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'code'='TIRE_REPLACEMENT';
 IF x->>'dueKm' IS DISTINCT FROM '140000' THEN RAISE EXCEPTION 'independent tire cycle %',x;END IF;
 SELECT j INTO x FROM jsonb_array_elements(r->'items') j WHERE j->>'name'='Other driveline service';
 IF x->>'dueKm' IS DISTINCT FROM '120000' THEN RAISE EXCEPTION 'custom mileage cycle %',x; END IF;
 r:=scc.personal_maintenance(a,s,w,'{"action":"list"}');
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') j WHERE j->>'dueKm' IS NOT NULL) THEN RAISE EXCEPTION 'shared interval across cars'; END IF;
END $check$;
RESET ROLE;
DO $acl$ BEGIN
 IF EXISTS(SELECT 1 FROM scc."ServiceRecord" WHERE id=md5('m56-invalid')::uuid)
 OR has_function_privilege('anon','scc.service_event_task(text)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.service_event_task(text)','EXECUTE')
 OR has_table_privilege('scc_app_login','scc."ServiceTaskCompletion"','INSERT')
 THEN RAISE EXCEPTION 'invalid mutation or private access'; END IF;
END $acl$;
ROLLBACK;
SELECT 'M56_PER_EVENT_CYCLE_AND_SCOPE_PASS';
