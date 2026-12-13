-- Native isolated lifecycle: the markReady/markCleared calls below are trusted adapter fixtures,
-- not proof that a provider file was uploaded or removed.
BEGIN;
-- Isolated-only metadata adapter fixture. Never installed in hosted DB.
CREATE FUNCTION scc_auth_private.a14_object_state(text) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog AS $$ SELECT current_setting('scc_test.object_state',true) $$;
REVOKE ALL ON FUNCTION scc_auth_private.a14_object_state(text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc_auth_private.a14_object_state(text) TO scc_migration_login;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000241'),('00000000-0000-4000-8000-000000000242');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000241','00000000-0000-4000-8000-000000000241'),('10000000-0000-4000-8000-000000000242','00000000-0000-4000-8000-000000000242');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000241'; b uuid:='00000000-0000-4000-8000-000000000242'; sa uuid:='10000000-0000-4000-8000-000000000241'; sb uuid:='10000000-0000-4000-8000-000000000242'; v uuid:='20000000-0000-4000-8000-000000000241'; w uuid:='20000000-0000-4000-8000-000000000242'; o uuid:='30000000-0000-4000-8000-000000000241'; c uuid:='30000000-0000-4000-8000-000000000242'; e uuid:='40000000-0000-4000-8000-000000000241'; f uuid:='40000000-0000-4000-8000-000000000242'; p jsonb; r jsonb; reserve jsonb; op jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(b,sb)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'admission'; END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"A14 evidence"}')->>'status' IS DISTINCT FROM 'ready' OR scc.personal_garage(a,sa,'create',w,'{"nickname":"A14 other"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'garage'; END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','odometer','requestId',o,'occurredAt','2025-01-01T00:00:00Z','odometerKm','1234'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical reading'; END IF;
 p:=jsonb_build_object('recordId',o::text,'attachmentId',e::text);
 reserve:=p||jsonb_build_object('action','reserve','sizeBytes','1024','checksum',repeat('a',64));
 IF scc.a14_odometer_evidence(b,sb,v,reserve)->>'status' IS DISTINCT FROM 'denied' OR scc.a14_odometer_evidence(a,sb,v,reserve)->>'status' IS DISTINCT FROM 'denied' OR scc.a14_odometer_evidence(a,sa,w,reserve)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign scope'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,reserve||'{"sizeBytes":"524289"}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'size bound'; END IF;
 r:=scc.a14_odometer_evidence(a,sa,v,reserve); IF r->'evidence'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'reserve %',r; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,reserve)->'evidence'->>'id' IS DISTINCT FROM e::text OR scc.a14_odometer_evidence(a,sa,v,reserve||'{"sizeBytes":"1025"}')->>'status' IS DISTINCT FROM 'conflict' OR scc.a14_odometer_evidence(a,sa,v,reserve||jsonb_build_object('attachmentId',f::text))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'replay and substitution'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"confirm","reviewedKm":"1234"}')->>'status' IS DISTINCT FROM 'conflict' OR scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markCleared"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'premature confirmation or clearing'; END IF;
 PERFORM set_config('scc_test.object_state','ABSENT',true);
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markReady"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'missing object ready'; END IF;
 PERFORM set_config('scc_test.object_state','PRESENT',true);
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markReady"}')->'evidence'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'ready fixture'; END IF;
END $test$;
RESET ROLE;
-- Real native clock-age fixture, no provider object or personal data.
UPDATE scc."Attachment" SET "updatedAt"=now()-interval '8 days' WHERE id='40000000-0000-4000-8000-000000000241' AND "evidenceState"='READY';
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000241'; b uuid:='00000000-0000-4000-8000-000000000242'; sa uuid:='10000000-0000-4000-8000-000000000241'; sb uuid:='10000000-0000-4000-8000-000000000242'; v uuid:='20000000-0000-4000-8000-000000000241'; w uuid:='20000000-0000-4000-8000-000000000242'; o uuid:='30000000-0000-4000-8000-000000000241'; c uuid:='30000000-0000-4000-8000-000000000242'; e uuid:='40000000-0000-4000-8000-000000000241'; f uuid:='40000000-0000-4000-8000-000000000242'; p jsonb; r jsonb; reserve jsonb; op jsonb;
BEGIN
 p:=jsonb_build_object('recordId',o::text,'attachmentId',e::text);
 IF scc.a14_odometer_evidence(a,sa,v,jsonb_build_object('action','list','recordId',o::text))->'evidence'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'submitted evidence expired before review'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"confirm","reviewedKm":"1235"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'wrong reading'; END IF;
 r:=scc.a14_odometer_evidence(a,sa,v,p||'{"action":"confirm","reviewedKm":"1234"}');
 IF r->'evidence'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' OR r->'evidence'->>'clearedAt' IS NOT NULL THEN RAISE EXCEPTION 'confirm before cleanup'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"confirm","reviewedKm":"1234"}')->'evidence'->>'reviewedAt' IS DISTINCT FROM r->'evidence'->>'reviewedAt' THEN RAISE EXCEPTION 'confirmation replay'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"remove"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'confirmed evidence cannot be replaced'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markCleared"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'object still present'; END IF;
 PERFORM set_config('scc_test.object_state','ABSENT',true);
 r:=scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markCleared"}'); IF r->'evidence'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' OR r->'evidence'->>'clearedAt' IS NULL THEN RAISE EXCEPTION 'cleanup fixture'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markCleared"}')->'evidence'->>'clearedAt' IS DISTINCT FROM r->'evidence'->>'clearedAt' THEN RAISE EXCEPTION 'cleanup replay'; END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','correction','requestId',c,'correctionOfId',o,'odometerKm','1235'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical correction'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,jsonb_build_object('action','list','recordId',c))->'evidence' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'correction inherited evidence'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"confirm","reviewedKm":"1234"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'superseded confirmation'; END IF;
 p:=jsonb_build_object('recordId',c::text,'attachmentId',f::text);
 IF scc.a14_odometer_evidence(a,sa,v,p||jsonb_build_object('action','reserve','sizeBytes','1000','checksum',repeat('b',64)))->'evidence'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'new evidence'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"remove"}')->'evidence'->>'state' IS DISTINCT FROM 'REMOVAL_PENDING_DELETE' OR scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markReady"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'cancel transition'; END IF;
 IF scc.a14_odometer_evidence(a,sa,v,p||'{"action":"markCleared"}')->'evidence'->>'state' IS DISTINCT FROM 'REMOVED' THEN RAISE EXCEPTION 'remove fixture'; END IF;
 BEGIN PERFORM id FROM scc."Attachment"; RAISE EXCEPTION 'raw attachment grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
DO $test$
BEGIN
 IF (SELECT count(*) FROM scc."AuditEvent" WHERE action='A14_PERSONAL_EVIDENCE_CONFIRMED' AND "entityRef"='30000000-0000-4000-8000-000000000241')<>1 THEN RAISE EXCEPTION 'duplicate review'; END IF;
 IF (SELECT count(*) FROM scc."OdometerRecord" WHERE "vehicleId"='20000000-0000-4000-8000-000000000241' AND "verificationStatus"='UNVERIFIED')<>2 THEN RAISE EXCEPTION 'changed canonical verification'; END IF;
 IF (SELECT count(*) FROM scc."Expense" WHERE "vehicleId"='20000000-0000-4000-8000-000000000241')<>0 THEN RAISE EXCEPTION 'unrelated expense'; END IF;
 IF has_function_privilege('anon','scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','scc.a14_odometer_evidence(uuid,uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'broad execute grant'; END IF;
END $test$;
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000241';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.a14_odometer_evidence('00000000-0000-4000-8000-000000000241','10000000-0000-4000-8000-000000000241','20000000-0000-4000-8000-000000000241','{"action":"list","recordId":"30000000-0000-4000-8000-000000000241"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked session'; END IF;
END $test$;
RESET ROLE;
ROLLBACK;
