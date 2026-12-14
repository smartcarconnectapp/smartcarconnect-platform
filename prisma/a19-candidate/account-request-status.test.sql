-- Run only after staged A19 SQL on disposable provider-shaped PostgreSQL fixture.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000191'),('00000000-0000-4000-8000-000000000192');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000191','00000000-0000-4000-8000-000000000191'),('10000000-0000-4000-8000-000000000192','00000000-0000-4000-8000-000000000192');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000191'; b uuid:='00000000-0000-4000-8000-000000000192'; sa uuid:='10000000-0000-4000-8000-000000000191'; sb uuid:='10000000-0000-4000-8000-000000000192'; e uuid; d uuid; other uuid; r jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(b,sb)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'admit'; END IF;
 e:=(scc.identity_account_request(a,sa,'export')->>'requestId')::uuid;
 d:=(scc.identity_account_request(a,sa,'delete')->>'requestId')::uuid;
 other:=(scc.identity_account_request(b,sb,'export')->>'requestId')::uuid;
 r:=scc.a19_account_request_status(a,sa);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'exports')<>1 OR r->'exports'->0->>'id' IS DISTINCT FROM e::text OR r->'deletions'->0->>'id' IS DISTINCT FROM d::text THEN RAISE EXCEPTION 'own requests'; END IF;
 IF scc.a19_account_request_status(a,sb)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign session'; END IF;
 IF scc.a19_account_request_cancel(a,sa,'export',other)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign cancellation'; END IF;
 IF scc.a19_account_request_cancel(a,sa,'delete',e)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'wrong request kind'; END IF;
 IF scc.a19_account_request_cancel(a,sa,'delete',d)->>'status' IS DISTINCT FROM 'cancelled' OR scc.a19_account_request_cancel(a,sa,'delete',d)->>'status' IS DISTINCT FROM 'cancelled' THEN RAISE EXCEPTION 'withdraw/retry'; END IF;
 IF scc.a19_account_request_status(a,sa)->'deletions'->0->>'state' IS DISTINCT FROM 'CANCELLED' THEN RAISE EXCEPTION 'status not updated'; END IF;
 IF (scc.identity_account_request(a,sa,'delete')->>'requestId')::uuid=d THEN RAISE EXCEPTION 'new request after withdrawal'; END IF;
 IF scc.a19_account_request_status(b,sb)->'exports'->0->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'foreign effect'; END IF;
 BEGIN PERFORM id FROM scc."DeletionRequest"; RAISE EXCEPTION 'raw request read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
UPDATE scc."ExportRequest" SET state='PROCESSING' WHERE "userId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000191');
SET LOCAL ROLE scc_app_login;
DO $test$ DECLARE a uuid:='00000000-0000-4000-8000-000000000191'; sa uuid:='10000000-0000-4000-8000-000000000191'; e uuid;
BEGIN
 e:=(scc.a19_account_request_status(a,sa)->'exports'->0->>'id')::uuid;
 IF scc.a19_account_request_cancel(a,sa,'export',e)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'processing withdrawn'; END IF;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF (SELECT count(*) FROM scc."AuditEvent" WHERE action='ACCOUNT_REQUEST_CANCEL' AND "actorId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000191'))<>1 THEN RAISE EXCEPTION 'audit replay duplicated'; END IF;
 IF has_function_privilege('anon','scc.a19_account_request_status(uuid,uuid)','EXECUTE') OR has_function_privilege('authenticated','scc.a19_account_request_cancel(uuid,uuid,text,uuid)','EXECUTE') THEN RAISE EXCEPTION 'public execution'; END IF;
END $test$;
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000191';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.a19_account_request_status('00000000-0000-4000-8000-000000000191','10000000-0000-4000-8000-000000000191')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked session'; END IF;
END $test$;
RESET ROLE;
ROLLBACK;
