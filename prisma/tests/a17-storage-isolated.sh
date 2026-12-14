#!/usr/bin/env bash
# CI only: representative provider metadata and operation fixture, actual committed SQL predicate and RLS.
# Never run against hosted storage, never download or delete real files.
set -euo pipefail
: "${PG_CONTAINER:?Disposable CI PostgreSQL container required}"
{
cat <<'SQL'
DO $guard$ BEGIN
 IF current_database()<>'scc' OR current_user<>'scc' OR to_regnamespace('storage') IS NOT NULL OR to_regnamespace('scc_evidence_access') IS NOT NULL OR to_regprocedure('scc_auth_private.a14_object_state(text)') IS NOT NULL THEN
 RAISE EXCEPTION 'not the expected clean disposable storage fixture'; END IF;
END $guard$;
ALTER TABLE auth.users ADD COLUMN raw_app_meta_data jsonb NOT NULL DEFAULT '{}'::jsonb;
CREATE SCHEMA storage;
CREATE TABLE storage.buckets(id text PRIMARY KEY, public boolean NOT NULL,file_size_limit bigint,allowed_mime_types text[],versioning_status text);
CREATE TABLE storage.objects(bucket_id text NOT NULL REFERENCES storage.buckets(id),name text NOT NULL,PRIMARY KEY(bucket_id,name));
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA storage TO authenticated;
GRANT SELECT,INSERT,DELETE ON storage.objects TO authenticated;
CREATE FUNCTION storage.allow_any_operation(p text[]) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$ SELECT coalesce(current_setting('storage.operation',true)=ANY(p),false) $$;
INSERT INTO storage.buckets VALUES('scc-temp-evidence',false,524288,ARRAY['image/jpeg'],'DISABLED');
SQL
# Current A14 bootstrap already includes the object-info read operation; do not replay historical read repair.
cat scripts/a14-storage-boundary.sql scripts/a14-capture-boundary-upgrade.sql scripts/a17-storage-boundary.sql scripts/a29-mixed-storage-boundary.sql
cat <<'SQL'
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000381'),('00000000-0000-4000-8000-000000000382'),('00000000-0000-4000-8000-000000000383'),('00000000-0000-4000-8000-000000000384');
INSERT INTO auth.sessions(id,user_id) SELECT ('10000000-0000-4000-8000-00000000038'||n)::uuid,('00000000-0000-4000-8000-00000000038'||n)::uuid FROM generate_series(1,4) n;
SET LOCAL ROLE scc_app_login;
DO $fixture$
DECLARE
 a uuid:='00000000-0000-4000-8000-000000000381'; b uuid:='00000000-0000-4000-8000-000000000382'; f uuid:='00000000-0000-4000-8000-000000000383'; z uuid:='00000000-0000-4000-8000-000000000384';
 sa uuid:='10000000-0000-4000-8000-000000000381'; sb uuid:='10000000-0000-4000-8000-000000000382'; sf uuid:='10000000-0000-4000-8000-000000000383'; sz uuid:='10000000-0000-4000-8000-000000000384';
 v uuid:='30000000-0000-4000-8000-000000000381'; w uuid:='30000000-0000-4000-8000-000000000382';
 base jsonb:='{"organizationId":"20000000-0000-4000-8000-000000000381"}'; mid uuid; r jsonb; code text;
BEGIN
 PERFORM scc.identity_admit(a,sa); PERFORM scc.identity_admit(z,sz);
 IF scc.a17_fleet(a,sa,base||'{"action":"register","name":"Storage fixture company"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,base||jsonb_build_object('action','addVehicle','vehicleId',v,'make','Fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'storage fleet registration';END IF;
 code:=scc.identity_admit(b,sb)->>'accountId';
 r:=scc.a17_fleet(a,sa,base||jsonb_build_object('action','invite','recipientCode',code,'invitationId','40000000-0000-4000-8000-000000000381','role','DRIVER'));
 mid:=(r->>'id')::uuid;
 IF mid IS NULL OR scc.a17_fleet(b,sb,base||'{"action":"accept","invitationId":"40000000-0000-4000-8000-000000000381"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,base||jsonb_build_object('action','assign','membershipId',mid,'vehicleId',v,'assignmentId','50000000-0000-4000-8000-000000000381'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'storage driver assignment';END IF;
 PERFORM set_config('scc_test.mid',mid::text,true);
 code:=scc.identity_admit(f,sf)->>'accountId';
 IF scc.a17_fleet(a,sa,base||jsonb_build_object('action','invite','recipientCode',code,'invitationId','40000000-0000-4000-8000-000000000383','role','FINANCE'))->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(f,sf,base||'{"action":"accept","invitationId":"40000000-0000-4000-8000-000000000383"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'storage finance membership';END IF;
 IF scc.personal_usage(b,sb,v,jsonb_build_object('action','fuel','requestId','60000000-0000-4000-8000-000000000381','occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','100'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'storage canonical driver fact';END IF;
 r:=scc.a14_pending_capture(b,sb,v,jsonb_build_object('action','reserve','attachmentId','75000000-0000-4000-8000-000000000381','sizeBytes','1024','checksum',repeat('a',64)));
 IF r->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'storage reserve';END IF;
 PERFORM set_config('scc_test.key',r->'capture'->>'objectKey',true);
 IF scc.personal_garage(a,sa,'create',w,'{"nickname":"Separate personal fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'storage personal garage';END IF;
 r:=scc.a14_pending_capture(a,sa,w,jsonb_build_object('action','reserve','attachmentId','75000000-0000-4000-8000-000000000382','sizeBytes','1024','checksum',repeat('b',64)));
 IF r->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'storage personal reserve';END IF;
 PERFORM set_config('scc_test.personal_key',r->'capture'->>'objectKey',true);
END $fixture$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $storage$
DECLARE k text:=current_setting('scc_test.key'); pk text:=current_setting('scc_test.personal_key'); n int;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000382","session_id":"10000000-0000-4000-8000-000000000382"}',true);
 PERFORM set_config('storage.operation','object.upload',true);
 INSERT INTO storage.objects VALUES('scc-temp-evidence',k);
 BEGIN INSERT INTO storage.objects VALUES('scc-temp-evidence',pk); RAISE EXCEPTION 'driver uploaded foreign personal image'; EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('storage.operation','object.get_authenticated_info',true);
 SELECT count(*) INTO n FROM storage.objects WHERE name=k;IF n<>1 THEN RAISE EXCEPTION 'driver cannot read reserved image';END IF;
 PERFORM set_config('storage.operation','object.list',true);
 IF EXISTS(SELECT 1 FROM storage.objects) THEN RAISE EXCEPTION 'storage list leak';END IF;
 PERFORM set_config('storage.operation','object.delete_many',true);
 DELETE FROM storage.objects WHERE name=k;GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'driver can delete evidence';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000381","session_id":"10000000-0000-4000-8000-000000000381"}',true);
 PERFORM set_config('storage.operation','object.upload',true);
 INSERT INTO storage.objects VALUES('scc-temp-evidence',pk);
 PERFORM set_config('storage.operation','object.get_authenticated_info',true);
 IF (SELECT count(*) FROM storage.objects WHERE name IN(k,pk))<>2 THEN RAISE EXCEPTION 'owner fleet/personal scope';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000384","session_id":"10000000-0000-4000-8000-000000000384"}',true);
 IF EXISTS(SELECT 1 FROM storage.objects) THEN RAISE EXCEPTION 'foreign object leak';END IF;
END $storage$;
RESET ROLE;
SET LOCAL ROLE scc_app_login;
DO $review$
DECLARE b uuid:='00000000-0000-4000-8000-000000000382'; sb uuid:='10000000-0000-4000-8000-000000000382'; a uuid:='00000000-0000-4000-8000-000000000381'; sa uuid:='10000000-0000-4000-8000-000000000381'; f uuid:='00000000-0000-4000-8000-000000000383'; sf uuid:='10000000-0000-4000-8000-000000000383'; v uuid:='30000000-0000-4000-8000-000000000381'; cap jsonb:='{"attachmentId":"75000000-0000-4000-8000-000000000381"}'; r jsonb; fact jsonb;
BEGIN
 IF scc.a14_pending_capture(b,sb,v,cap||'{"action":"markReady"}')->'capture'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'actual metadata presence gate';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('organizationId','20000000-0000-4000-8000-000000000381','action','revoke','membershipId',current_setting('scc_test.mid')))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'revoke driver';END IF;
 r:=scc.a14_pending_capture(f,sf,v,cap||'{"action":"targets"}');
 SELECT x INTO fact FROM jsonb_array_elements(r->'targets') x WHERE x->>'kind'='expense' AND x->>'id'='60000000-0000-4000-8000-000000000381';
 IF fact IS NULL THEN RAISE EXCEPTION 'finance target not found';END IF;
 IF scc.a14_pending_capture(f,sf,v,cap||jsonb_build_object('action','confirm','fact',fact::text))->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' OR scc.a14_pending_capture(f,sf,v,cap||'{"action":"markCleared"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'review/presence fence';END IF;
END $review$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $delete$
DECLARE k text:=current_setting('scc_test.key'); pk text:=current_setting('scc_test.personal_key'); n int;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000382","session_id":"10000000-0000-4000-8000-000000000382"}',true);
 PERFORM set_config('storage.operation','object.get_authenticated',true);
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=k) OR scc_evidence_access.allowed(k,'read') THEN RAISE EXCEPTION 'revoked driver access';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000383","session_id":"10000000-0000-4000-8000-000000000383"}',true);
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=k) THEN RAISE EXCEPTION 'read after confirmation';END IF;
 PERFORM set_config('storage.operation','object.delete_many',true);
 DELETE FROM storage.objects WHERE name IN(k,pk);GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'finance exact deletion';END IF;
END $delete$;
RESET ROLE;
SET LOCAL ROLE scc_app_login;
DO $complete$ BEGIN
 IF scc.a14_pending_capture('00000000-0000-4000-8000-000000000383','10000000-0000-4000-8000-000000000383','30000000-0000-4000-8000-000000000381','{"action":"markCleared","attachmentId":"75000000-0000-4000-8000-000000000381"}')->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' THEN RAISE EXCEPTION 'actual fixture absence gate';END IF;
END $complete$;
RESET ROLE;
DO $proof$ BEGIN
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=current_setting('scc_test.key')) OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE name=current_setting('scc_test.personal_key')) OR (SELECT count(*) FROM scc."Expense" WHERE id='60000000-0000-4000-8000-000000000381' AND amount=100)<>1 OR (SELECT count(*) FROM scc."ExpenseAttachment" WHERE "attachmentId"='75000000-0000-4000-8000-000000000381')<>1 THEN RAISE EXCEPTION 'selective cleanup or canonical facts changed';END IF;
 RAISE NOTICE 'PASS A17 exact storage SQL and representative RLS metadata fixture; hosted provider HTTP not tested';
END $proof$;
-- Mixed-use proof on actual committed predicate and representative private storage metadata.
SET LOCAL ROLE scc_app_login;
DO $mixed_setup$
DECLARE a uuid:='00000000-0000-4000-8000-000000000381'; b uuid:='00000000-0000-4000-8000-000000000382'; sa uuid:='10000000-0000-4000-8000-000000000381'; sb uuid:='10000000-0000-4000-8000-000000000382';
 w uuid:='30000000-0000-4000-8000-000000000382'; use_id uuid:='32000000-0000-4000-8000-000000000381'; mid uuid; pid uuid; r jsonb; base jsonb:='{"organizationId":"20000000-0000-4000-8000-000000000381"}';
BEGIN
 SELECT (x->>'periodId')::uuid INTO pid FROM jsonb_array_elements(scc.personal_garage(a,sa,'list',NULL,NULL)->'vehicles') x WHERE x->>'id'=w::text;
 r:=scc.a17_fleet(a,sa,base||jsonb_build_object('action','invite','recipientCode',scc.identity_admit(b,sb)->>'accountId','invitationId','40000000-0000-4000-8000-000000000385','role','DRIVER'));
 mid:=(r->>'id')::uuid;
 IF mid IS NULL OR scc.a17_fleet(b,sb,base||'{"action":"accept","invitationId":"40000000-0000-4000-8000-000000000385"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'mixed storage driver membership';END IF;
 IF scc.a17_mixed_vehicle_use(a,sa,base||jsonb_build_object('action','linkVehicle','vehicleId',w,'periodId',pid,'linkId',use_id,'confirmed',true))->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,base||jsonb_build_object('action','assign','membershipId',mid,'vehicleId',w,'fleetUseId',use_id,'assignmentId','50000000-0000-4000-8000-000000000385'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'mixed storage link/assignment';END IF;
 IF scc.personal_usage(b,sb,w,jsonb_build_object('action','fuel','requestId','60000000-0000-4000-8000-000000000385','occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','50','fleetUseId',use_id))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'mixed storage canonical driver expense';END IF;
 r:=scc.a14_pending_capture(b,sb,w,jsonb_build_object('action','reserve','attachmentId','75000000-0000-4000-8000-000000000385','sizeBytes','1024','checksum',repeat('c',64),'fleetUseId',use_id));
 IF r->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'mixed storage reserve';END IF;
 PERFORM set_config('scc_test.mixed_key',r->'capture'->>'objectKey',true);
END $mixed_setup$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $mixed_upload$
DECLARE k text:=current_setting('scc_test.mixed_key'); pk text:=current_setting('scc_test.personal_key'); n int;
BEGIN
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000382","session_id":"10000000-0000-4000-8000-000000000382"}',true);
 PERFORM set_config('storage.operation','object.upload',true);
 INSERT INTO storage.objects VALUES('scc-temp-evidence',k);
 PERFORM set_config('storage.operation','object.get_authenticated_info',true);
 IF (SELECT count(*) FROM storage.objects WHERE name=k)<>1 OR EXISTS(SELECT 1 FROM storage.objects WHERE name=pk) THEN RAISE EXCEPTION 'mixed driver exact object scope';END IF;
 PERFORM set_config('storage.operation','object.delete_many',true);DELETE FROM storage.objects WHERE name=k;GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'mixed driver delete';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000383","session_id":"10000000-0000-4000-8000-000000000383"}',true);
 PERFORM set_config('storage.operation','object.get_authenticated',true);
 IF (SELECT count(*) FROM storage.objects WHERE name=k)<>1 OR EXISTS(SELECT 1 FROM storage.objects WHERE name=pk) THEN RAISE EXCEPTION 'mixed finance scope';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000384","session_id":"10000000-0000-4000-8000-000000000384"}',true);
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name IN(k,pk)) THEN RAISE EXCEPTION 'mixed foreign leak';END IF;
END $mixed_upload$;
RESET ROLE;
SET LOCAL ROLE scc_app_login;
DO $mixed_review$
DECLARE a uuid:='00000000-0000-4000-8000-000000000381'; b uuid:='00000000-0000-4000-8000-000000000382'; f uuid:='00000000-0000-4000-8000-000000000383'; sa uuid:='10000000-0000-4000-8000-000000000381'; sb uuid:='10000000-0000-4000-8000-000000000382'; sf uuid:='10000000-0000-4000-8000-000000000383';
 w uuid:='30000000-0000-4000-8000-000000000382'; ctx jsonb:='{"attachmentId":"75000000-0000-4000-8000-000000000385","fleetUseId":"32000000-0000-4000-8000-000000000381"}'; owner_ctx jsonb:='{"attachmentId":"75000000-0000-4000-8000-000000000385","ownerReviewUseId":"32000000-0000-4000-8000-000000000381"}'; r jsonb; fact jsonb;
BEGIN
 IF scc.a14_pending_capture(b,sb,w,ctx||'{"action":"markReady"}')->'capture'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'mixed storage presence gate';END IF;
 r:=scc.a14_pending_capture(f,sf,w,ctx||'{"action":"targets"}');
 SELECT x INTO fact FROM jsonb_array_elements(r->'targets') x WHERE x->>'kind'='expense' AND x->>'id'='60000000-0000-4000-8000-000000000385';
 IF fact IS NULL THEN RAISE EXCEPTION 'mixed finance target';END IF;
 IF scc.a17_mixed_vehicle_use(a,sa,'{"action":"unlinkVehicle","organizationId":"20000000-0000-4000-8000-000000000381","linkId":"32000000-0000-4000-8000-000000000381"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'mixed storage revoke';END IF;
 IF scc.a14_pending_capture(f,sf,w,ctx||'{"action":"get"}')->>'status' IS DISTINCT FROM 'denied' OR scc.a14_pending_capture(b,sb,w,ctx||'{"action":"get"}')->>'status' IS DISTINCT FROM 'denied' OR scc.a14_pending_capture(f,sf,w,owner_ctx||'{"action":"get"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'mixed storage revoked app access';END IF;
 PERFORM set_config('scc_test.mixed_fact',fact::text,true);
END $mixed_review$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $mixed_revoked$
DECLARE k text:=current_setting('scc_test.mixed_key');
BEGIN
 PERFORM set_config('storage.operation','object.get_authenticated',true);
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000382","session_id":"10000000-0000-4000-8000-000000000382"}',true);
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=k) THEN RAISE EXCEPTION 'mixed revoked driver storage';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000383","session_id":"10000000-0000-4000-8000-000000000383"}',true);
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=k) THEN RAISE EXCEPTION 'mixed revoked finance storage';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000381","session_id":"10000000-0000-4000-8000-000000000381"}',true);
 IF (SELECT count(*) FROM storage.objects WHERE name=k)<>1 THEN RAISE EXCEPTION 'actual owner retained storage review';END IF;
END $mixed_revoked$;
RESET ROLE;
SET LOCAL ROLE scc_app_login;
DO $mixed_confirm$
DECLARE a uuid:='00000000-0000-4000-8000-000000000381'; sa uuid:='10000000-0000-4000-8000-000000000381'; w uuid:='30000000-0000-4000-8000-000000000382'; owner_ctx jsonb:='{"attachmentId":"75000000-0000-4000-8000-000000000385","ownerReviewUseId":"32000000-0000-4000-8000-000000000381"}';
BEGIN
 IF scc.a14_pending_capture(a,sa,w,owner_ctx||jsonb_build_object('action','confirm','fact',current_setting('scc_test.mixed_fact')))->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' OR scc.a14_pending_capture(a,sa,w,owner_ctx||'{"action":"markCleared"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'mixed owner verification presence gate';END IF;
END $mixed_confirm$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $mixed_delete$
DECLARE k text:=current_setting('scc_test.mixed_key'); n int;
BEGIN
 PERFORM set_config('storage.operation','object.delete_many',true);
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000383","session_id":"10000000-0000-4000-8000-000000000383"}',true);
 DELETE FROM storage.objects WHERE name=k;GET DIAGNOSTICS n=ROW_COUNT;IF n<>0 THEN RAISE EXCEPTION 'revoked finance delete';END IF;
 PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"00000000-0000-4000-8000-000000000381","session_id":"10000000-0000-4000-8000-000000000381"}',true);
 DELETE FROM storage.objects WHERE name=k;GET DIAGNOSTICS n=ROW_COUNT;IF n<>1 THEN RAISE EXCEPTION 'owner exact mixed delete';END IF;
END $mixed_delete$;
RESET ROLE;
SET LOCAL ROLE scc_app_login;
DO $mixed_complete$ BEGIN
 IF scc.a14_pending_capture('00000000-0000-4000-8000-000000000381','10000000-0000-4000-8000-000000000381','30000000-0000-4000-8000-000000000382','{"action":"markCleared","attachmentId":"75000000-0000-4000-8000-000000000385","ownerReviewUseId":"32000000-0000-4000-8000-000000000381"}')->'capture'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' THEN RAISE EXCEPTION 'mixed actual absence gate';END IF;
END $mixed_complete$;
RESET ROLE;
DO $mixed_proof$ BEGIN
 IF EXISTS(SELECT 1 FROM storage.objects WHERE name=current_setting('scc_test.mixed_key')) OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE name=current_setting('scc_test.personal_key')) OR (SELECT count(*) FROM scc."Expense" WHERE id='60000000-0000-4000-8000-000000000385' AND amount=50)<>1 OR (SELECT count(*) FROM scc."ExpenseAttachment" WHERE "attachmentId"='75000000-0000-4000-8000-000000000385')<>1 THEN RAISE EXCEPTION 'mixed selective cleanup or canonical facts changed';END IF;
 RAISE NOTICE 'PASS M29 mixed-use exact storage predicate and representative private RLS metadata; hosted provider HTTP not tested';
END $mixed_proof$;
ROLLBACK;
SQL
} | docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc
