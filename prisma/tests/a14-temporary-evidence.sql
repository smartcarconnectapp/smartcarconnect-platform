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

-- Capture before a canonical record exists; exact target is selected only at review.
SET LOCAL ROLE scc_app_login;
DO $capture$
DECLARE a uuid:='00000000-0000-4000-8000-000000000241'; b uuid:='00000000-0000-4000-8000-000000000242'; sa uuid:='10000000-0000-4000-8000-000000000241'; sb uuid:='10000000-0000-4000-8000-000000000242'; v uuid:='20000000-0000-4000-8000-000000000241'; w uuid:='20000000-0000-4000-8000-000000000242'; id uuid:='40000000-0000-4000-8000-000000000243'; exp uuid:='50000000-0000-4000-8000-000000000243'; p jsonb; r jsonb; fact jsonb;
BEGIN
 p:=jsonb_build_object('attachmentId',id::text);
 IF scc.a14_pending_capture(b,sb,v,p||jsonb_build_object('action','reserve','sizeBytes','1000','checksum',repeat('c',64)))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign capture'; END IF;
 r:=scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','reserve','sizeBytes','1000','checksum',repeat('c',64),'captureActivity','expense'));
 IF r->'capture'->>'captureActivity' IS DISTINCT FROM 'expense' THEN RAISE EXCEPTION 'durable activity %',r;END IF;
 IF scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','reserve','sizeBytes','1000','checksum',repeat('c',64),'captureActivity','service'))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'changed activity replay';END IF;
 IF scc.a14_pending_capture(a,sa,v,p||'{"action":"get"}')->'capture'->>'captureActivity' IS DISTINCT FROM 'expense' THEN RAISE EXCEPTION 'intent recovery';END IF;
 IF r->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'capture first %',r; END IF;
 IF scc.a14_pending_capture(a,sa,w,p||'{"action":"get"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign vehicle capture'; END IF;
 PERFORM set_config('scc_test.object_state','ABSENT',true);
 IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markReady"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'missing object accepted'; END IF;
 PERFORM set_config('scc_test.object_state','PRESENT',true);
 IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markReady"}')->'capture'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'capture ready'; END IF;
 IF scc.personal_expenses(a,sa,v,jsonb_build_object('action','record','period','2025','scope','vehicle','requestId',exp,'occurredAt','2025-04-01T00:00:00Z','amount','150.25','category','CAR_WASH'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'canonical expense'; END IF;
 SELECT x INTO fact FROM jsonb_array_elements(scc.a14_pending_capture(a,sa,v,'{"action":"targets"}')->'targets') x WHERE x->>'id'=exp::text AND x->>'kind'='expense';
 IF fact IS NULL THEN RAISE EXCEPTION 'canonical target absent'; END IF;
 IF scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','confirm','fact',(fact||'{"value":"999"}')::text))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'incorrect snapshot accepted'; END IF;
 IF scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','confirm','fact',(SELECT x::text FROM jsonb_array_elements(scc.a14_pending_capture(a,sa,v,'{"action":"targets"}')->'targets') x WHERE x->>'kind'='odometer' LIMIT 1)))->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'wrong activity confirmation';END IF;
 r:=scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','confirm','fact',fact::text));
 IF r->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' THEN RAISE EXCEPTION 'confirmation %',r; END IF;
 IF scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','confirm','fact',fact::text))->'capture'->>'reviewedAt' IS DISTINCT FROM r->'capture'->>'reviewedAt' THEN RAISE EXCEPTION 'capture replay'; END IF;
 IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markCleared"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'present object cleared'; END IF;
 PERFORM set_config('scc_test.object_state','ABSENT',true);
 IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markCleared"}')->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' THEN RAISE EXCEPTION 'verified absence fixture'; END IF;
 -- Qualify the other typed targets without an extra ledger write in the capture function.
 IF scc.personal_services(a,sa,v,'{"action":"record","requestId":"50000000-0000-4000-8000-000000000244","performedAt":"2025-04-01T00:00:00Z","workType":"fixture service","noPayment":"true","lines":[],"payments":[],"warranties":[],"tasks":[]}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'service fixture'; END IF;
 IF scc.personal_maintenance(a,sa,v,'{"action":"record","requestId":"50000000-0000-4000-8000-000000000245","type":"ROAD_TAX","expiresOn":"2026-12-31"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'compliance fixture'; END IF;
 FOR fact IN SELECT x FROM jsonb_array_elements(scc.a14_pending_capture(a,sa,v,'{"action":"targets"}')->'targets') x WHERE x->>'id' IN ('30000000-0000-4000-8000-000000000242','50000000-0000-4000-8000-000000000244','50000000-0000-4000-8000-000000000245') LOOP
  p:=jsonb_build_object('attachmentId',gen_random_uuid()::text);
  IF scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','reserve','sizeBytes','1000','checksum',repeat('d',64)))->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'typed reserve'; END IF;
  PERFORM set_config('scc_test.object_state','PRESENT',true);
  IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markReady"}')->'capture'->>'state' IS DISTINCT FROM 'READY' OR scc.a14_pending_capture(a,sa,v,p||jsonb_build_object('action','confirm','fact',fact::text))->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' THEN RAISE EXCEPTION 'typed completion %',fact->>'kind'; END IF;
  PERFORM set_config('scc_test.object_state','ABSENT',true);
  IF scc.a14_pending_capture(a,sa,v,p||'{"action":"markCleared"}')->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' THEN RAISE EXCEPTION 'typed cleanup'; END IF;
 END LOOP;
END $capture$;
RESET ROLE;
DO $capture$ BEGIN
 IF (SELECT count(*) FROM scc."Expense" WHERE "vehicleId"='20000000-0000-4000-8000-000000000241')<>1 OR (SELECT count(*) FROM scc."ExpenseAttachment" WHERE "attachmentId"='40000000-0000-4000-8000-000000000243' AND "expenseId"='50000000-0000-4000-8000-000000000243')<>1 THEN RAISE EXCEPTION 'capture altered canonical ledger or duplicated link'; END IF;
 IF (SELECT count(*) FROM scc."Attachment" WHERE "vehicleId"='20000000-0000-4000-8000-000000000241' AND "retentionClass"='CAPTURE_VERIFICATION_TEMP' AND "evidenceState"='CONFIRMED_CLEARED')<>4 OR (SELECT count(*) FROM scc."ServiceAttachment" WHERE "serviceRecordId"='50000000-0000-4000-8000-000000000244')<>1 OR (SELECT count(*) FROM scc."VehicleComplianceAttachment" WHERE "expiryId"='50000000-0000-4000-8000-000000000245')<>1 THEN RAISE EXCEPTION 'typed capture associations'; END IF;
 IF has_function_privilege('authenticated','scc.a14_pending_capture(uuid,uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a14_capture_targets(uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'capture ACL'; END IF;
END $capture$;
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000241';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.a14_odometer_evidence('00000000-0000-4000-8000-000000000241','10000000-0000-4000-8000-000000000241','20000000-0000-4000-8000-000000000241','{"action":"list","recordId":"30000000-0000-4000-8000-000000000241"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked session'; END IF;
 IF scc.a14_pending_capture('00000000-0000-4000-8000-000000000241','10000000-0000-4000-8000-000000000241','20000000-0000-4000-8000-000000000241','{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked capture'; END IF;
END $test$;
RESET ROLE;
ROLLBACK;
