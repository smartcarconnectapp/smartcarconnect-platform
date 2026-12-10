-- Actual PostgreSQL execution over isolated provider-shaped fixtures and canonical migrations.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000001'),('00000000-0000-4000-8000-000000000002');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000002');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a jsonb; b jsonb; r jsonb;
BEGIN
 a:=scc.identity_admit('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
 b:=scc.identity_admit('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
 IF a->>'status'<>'active' OR a->>'accountId'<>b->>'accountId' THEN RAISE EXCEPTION 'identity projection/idempotency'; END IF;
 IF scc.identity_admit('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002')->>'status'<>'denied' THEN RAISE EXCEPTION 'foreign session accepted'; END IF;
 r:=scc.identity_account_request('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','export');
 b:=scc.identity_account_request('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','export');
 IF r->>'status'<>'queued' OR r->>'requestId'<>b->>'requestId' THEN RAISE EXCEPTION 'request dedupe'; END IF;
 IF scc.identity_account_request('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','invalid')->>'status'<>'denied' THEN RAISE EXCEPTION 'invalid operation accepted'; END IF;
 r:=scc.identity_account_request('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','delete');
 IF r->>'status'<>'queued' THEN RAISE EXCEPTION 'deletion request not queued'; END IF;
 BEGIN PERFORM id FROM scc."AppUser"; RAISE EXCEPTION 'raw account read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM id FROM scc."Expense"; RAISE EXCEPTION 'raw business read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM scc_auth_private.is_live_session('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'raw provider check allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF (SELECT count(*) FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'duplicate app user'; END IF;
 IF (SELECT count(*) FROM scc."UserPreference" WHERE "userId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000001'))<>1 THEN RAISE EXCEPTION 'duplicate preference'; END IF;
 IF (SELECT count(*) FROM scc."ExportRequest" WHERE "userId"=(SELECT id FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000001'))<>1 THEN RAISE EXCEPTION 'duplicate request'; END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND has_table_privilege('scc_app_login',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) THEN RAISE EXCEPTION 'app raw table grant'; END IF;
 IF has_function_privilege('anon','scc.identity_admit(uuid,uuid)','EXECUTE') OR has_function_privilege('authenticated','scc.identity_admit(uuid,uuid)','EXECUTE') OR has_function_privilege('service_role','scc.identity_account_request(uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'public identity function grant'; END IF;
END $test$;
UPDATE scc."AppUser" SET status='DISABLED' WHERE "authSubject"='00000000-0000-4000-8000-000000000001';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN IF scc.identity_admit('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')->>'status'<>'denied' THEN RAISE EXCEPTION 'disabled account admitted'; END IF; END $test$;
RESET ROLE;
UPDATE scc."AppUser" SET status='ACTIVE' WHERE "authSubject"='00000000-0000-4000-8000-000000000001';
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000001';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.identity_admit('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked session admitted'; END IF;
 IF scc.identity_account_request('00000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','delete')->>'status'<>'denied' THEN RAISE EXCEPTION 'revoked request admitted'; END IF;
END $test$;
RESET ROLE;
UPDATE auth.sessions SET not_after=statement_timestamp()-interval '1 second' WHERE id='10000000-0000-4000-8000-000000000002';
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN IF scc.identity_admit('00000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002')->>'status'<>'denied' THEN RAISE EXCEPTION 'expired session admitted'; END IF; END $test$;
RESET ROLE;
ROLLBACK;
SELECT 'A01 isolated identity boundary PASS' AS evidence;
