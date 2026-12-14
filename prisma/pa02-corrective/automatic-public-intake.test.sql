-- Disposable M30 + staged correction; synthetic identity fixtures only. Never apply to DEV.
BEGIN;
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE r jsonb; s uuid:='00000000-0000-4000-8000-000000000004'; sess uuid:='10000000-0000-4000-8000-000000000004'; p jsonb:='{"action":"save","requestId":"9a020000-0000-4000-8000-000000000001","url":"https://shopee.co.th/product/987650001/987650002?tracking=private-fixture","scope":"UNCLASSIFIED"}';
BEGIN
 r:=scc.a11_saved_products(s,sess,p);
 IF r->>'status'<>'ready' OR r->'autoIntakeEnabled' IS DISTINCT FROM 'false'::jsonb OR r->'autoListingNoticeIds' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'save must not imply consent';END IF;
 r:=scc.a11_saved_products(s,sess,'{"action":"autoIntakeGrant","policyVersion":"PA02_AUTO_INTAKE_V1","confirmed":false,"includeExisting":true}');
 IF r->>'status'<>'invalid' THEN RAISE EXCEPTION 'unconfirmed grant';END IF;
 r:=scc.a11_saved_products(s,sess,'{"action":"autoIntakeGrant","policyVersion":"PA02_AUTO_INTAKE_V1","confirmed":true,"includeExisting":false}');
 IF r->>'status'<>'ready' OR r->'autoIntakeEnabled' IS DISTINCT FROM 'true'::jsonb OR r->'autoListingNoticeIds' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'grant must not backfill without permission';END IF;
 p:=p||'{"requestId":"9a020000-0000-4000-8000-000000000002","url":"https://shopee.co.th/product/987650001/987650003?tracking=private-fixture"}';
 r:=scc.a11_saved_products(s,sess,p);
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'autoListingNoticeIds')<>1 OR r->>'autoIntakeDeferred'<>'false' THEN RAISE EXCEPTION 'automatic new-save intake';END IF;
 r:=scc.a11_saved_products(s,sess,p);
 IF r->>'status'<>'ready' OR r->'autoListingNoticeIds' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'save retry duplicated intake';END IF;
 p:=p||'{"requestId":"9a020000-0000-4000-8000-000000000003","url":"https://s.shopee.co.th/unknown"}';
 r:=scc.a11_saved_products(s,sess,p);
 IF r->>'status'<>'ready' OR r->'autoListingNoticeIds' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'unknown short link must stay private';END IF;
 r:=scc.a11_saved_products(s,sess,'{"action":"autoIntakeGrant","policyVersion":"PA02_AUTO_INTAKE_V1","confirmed":true,"includeExisting":true}');
 IF r->>'status'<>'ready' OR jsonb_array_length(r->'autoListingNoticeIds')<>1 THEN RAISE EXCEPTION 'explicit historical intake';END IF;
 IF has_function_privilege(current_user,'scc.pa02_auto_capture(uuid,text,timestamptz,boolean)','EXECUTE') THEN RAISE EXCEPTION 'direct helper grant';END IF;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF (SELECT count(*) FROM scc."CommerceListingSubmission" WHERE "sellerId"='987650001' AND "itemId" IN ('987650002','987650003'))<>2 THEN RAISE EXCEPTION 'canonical identity dedup';END IF;
END $test$;
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE r jsonb; s uuid:='00000000-0000-4000-8000-000000000004'; sess uuid:='10000000-0000-4000-8000-000000000004';
BEGIN
 r:=scc.a11_saved_products(s,sess,'{"action":"autoIntakeRevoke","policyVersion":"PA02_AUTO_INTAKE_V1"}');
 IF r->>'status'<>'ready' OR r->'autoIntakeEnabled' IS DISTINCT FROM 'false'::jsonb OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') x WHERE x->>'url'='https://shopee.co.th/product/987650001/987650003?tracking=private-fixture') THEN RAISE EXCEPTION 'revoke must retain bookmark';END IF;
END $test$;
RESET ROLE;
DO $test$ BEGIN IF EXISTS(SELECT 1 FROM scc."CommerceListingSubmission" WHERE "sellerId"='987650001') THEN RAISE EXCEPTION 'revoked auto submissions retained';END IF;END $test$;
ROLLBACK;
