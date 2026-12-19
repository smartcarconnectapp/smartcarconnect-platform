-- Run after durable-device-release.test.sql against a disposable PostgreSQL cluster only.
\set ON_ERROR_STOP on
\ir device-lifecycle-recovery.sql
DO $test$
DECLARE
 u uuid := '00000000-0000-4000-8000-000000000001';
 subj uuid := '00000000-0000-4000-8000-000000000003';
 other_subj uuid := '00000000-0000-4000-8000-000000000004';
 sid uuid := '00000000-0000-4000-8000-000000000005';
 car uuid := '00000000-0000-4000-8000-000000000007';
 garage uuid := '00000000-0000-4000-8000-000000000008';
 period uuid := '00000000-0000-4000-8000-000000000009';
 attempt uuid := '00000000-0000-4000-8000-000000000020';
 host uuid := '00000000-0000-4000-8000-000000000021';
 old text := repeat('4',64); next text := repeat('5',64); proof text := repeat('6',64);
 n timestamptz := clock_timestamp();
BEGIN
 INSERT INTO scc."DurableAndroidDevice"(id,"userId","credentialDigest","enrolledAt","expiresAt")
 VALUES(host,u,old,n-interval '40 days',n-interval '10 days');
 IF (scc.b09_durable_android_list(subj,sid) @> jsonb_build_array(jsonb_build_object('id',host))) IS DISTINCT FROM true THEN RAISE EXCEPTION 'expired lease hid connected device'; END IF;
 IF scc.b09_durable_android_credential_route(host,old,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'expired access granted'; END IF;
 IF NOT scc.b09_durable_android_issue_scope(subj,sid,car,'PERSONAL',garage,period,NULL,attempt,proof) THEN RAISE EXCEPTION 'normal session did not issue'; END IF;
 IF scc.b09_durable_android_recover_route(attempt,repeat('8',64),host,old,next) IS NOT NULL OR
    scc.b09_durable_android_recover_route(attempt,proof,host,repeat('9',64),next) IS NOT NULL THEN RAISE EXCEPTION 'recovery without proof of possession'; END IF;
 DELETE FROM scc_auth_private."Active" z WHERE z.subj= '00000000-0000-4000-8000-000000000003'::uuid AND z.sid='00000000-0000-4000-8000-000000000005'::uuid;
 IF scc.b09_durable_android_recover_route(attempt,proof,host,old,next) IS NOT NULL THEN RAISE EXCEPTION 'logged-out recovery accepted'; END IF;
 INSERT INTO scc_auth_private."Active" VALUES(subj,sid);
 IF scc.b09_durable_android_recover_route(attempt,proof,host,old,next) IS DISTINCT FROM host THEN RAISE EXCEPTION 'same device recovery failed'; END IF;
 IF scc.b09_durable_android_recover_route(attempt,proof,host,old,next) IS NOT NULL OR scc.b09_durable_android_credential_route(host,old,'verify',NULL) IS NOT NULL THEN RAISE EXCEPTION 'old credential or request replay accepted'; END IF;
 IF NOT EXISTS(SELECT 1 FROM scc."DurableAndroidDevice" d WHERE d.id=host AND d."enrolledAt"=n-interval '40 days' AND d."renewedAt">=n AND d."expiresAt"=d."renewedAt"+interval '30 days') THEN RAISE EXCEPTION 'device identity was not preserved'; END IF;
 IF scc.b09_durable_android_credential_route(host,next,'verify',NULL) IS NULL THEN RAISE EXCEPTION 'replacement credential not usable'; END IF;
 attempt:='00000000-0000-4000-8000-000000000022';
 IF NOT scc.b09_durable_android_issue_scope(subj,sid,car,'PERSONAL',garage,period,NULL,attempt,proof) THEN RAISE EXCEPTION 'second test issue failed'; END IF;
 IF NOT scc.b09_durable_android_revoke(subj,sid,host) OR scc.b09_durable_android_recover_route(attempt,proof,host,next,old) IS NOT NULL THEN RAISE EXCEPTION 'revoked device recovered'; END IF;
 IF scc.b09_durable_android_list(other_subj,sid) IS NOT NULL OR has_function_privilege('scc_app_login','scc.b09_durable_android_recover_route(uuid,text,uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'scope isolation failed'; END IF;
END
$test$;
SELECT 'PASS: same device recovery after expiry with fresh owner authorization, rotation, isolation, revocation and closed ACL';
