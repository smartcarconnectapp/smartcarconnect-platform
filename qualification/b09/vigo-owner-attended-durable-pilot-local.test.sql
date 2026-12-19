\set ON_ERROR_STOP on
DO $$ BEGIN
 IF inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet OR session_user<>'vigo_fixture' OR to_regnamespace('scc') IS NOT NULL THEN
   RAISE EXCEPTION 'Only an empty disposable loopback PostgreSQL cluster owned by vigo_fixture is permitted';
 END IF;
END $$;
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE scc_app_login;
CREATE SCHEMA scc;
CREATE TABLE scc."AppUser"(id uuid PRIMARY KEY,"authSubject" uuid);
CREATE TABLE scc."DurableAndroidDevice"(id uuid PRIMARY KEY,"userId" uuid,"revokedAt" timestamptz,"expiresAt" timestamptz);
CREATE FUNCTION scc.b09_durable_gps_admission(uuid,uuid,uuid,uuid,uuid) RETURNS TABLE(scope_kind text,access_basis text,may_enroll boolean,may_read_precise boolean) LANGUAGE sql STABLE AS $$
 SELECT 'PERSONAL','VEHICLE_OWNER',true,true WHERE $1='11111111-1111-1111-1111-111111111111' AND $2='22222222-2222-2222-2222-222222222222' AND $3='56e64323-fd12-4e67-b199-11825618b18c' AND $4='48932c9c-9bce-448c-ad1a-5839ab0f8017' AND $5='41226043-0ea4-4b0c-b740-9f8209b70a07'
$$;
CREATE FUNCTION scc.b09_durable_android_can_use(uuid,text,uuid,uuid,uuid,uuid,uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $2=repeat('a',64) AND EXISTS(SELECT 1 FROM scc.b09_durable_gps_admission($3,$4,$5,$6,$7) WHERE may_enroll)
 AND EXISTS(SELECT FROM scc."DurableAndroidDevice" d WHERE d.id=$1 AND d."revokedAt" IS NULL AND d."expiresAt">statement_timestamp())
$$;

\ir vigo-owner-attended-durable-pilot-candidate.sql
\set ON_ERROR_STOP on
DO $$
DECLARE
 u uuid:='11111111-1111-1111-1111-111111111111'; sid uuid:='22222222-2222-2222-2222-222222222222';
 d uuid:='33333333-3333-3333-3333-333333333333'; rid uuid:='44444444-4444-4444-4444-444444444444';
 ev uuid:='55555555-5555-5555-5555-555555555555'; wrong uuid:='66666666-6666-6666-6666-666666666666';
 t timestamptz; key text:=repeat('a',64); n int;
BEGIN
 IF has_schema_privilege('scc_app_login','scc_b09_vigo_gps','USAGE') OR
    has_function_privilege('anon','scc_b09_vigo_gps.owner_latest(uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'gate open'; END IF;
 INSERT INTO scc."AppUser" VALUES(u,u);
 INSERT INTO scc."DurableAndroidDevice" VALUES(d,u,NULL,clock_timestamp()+interval '30 min');
 INSERT INTO scc_b09_vigo_gps.pilot(id,subject_id,browser_session_id,device_id,opens_at,ends_at)
 VALUES(rid,u,sid,d,clock_timestamp()-interval '1 min',clock_timestamp()+interval '14 min');
 IF scc_b09_vigo_gps.owner_latest(u,sid,rid)->>'status'<>'closed' THEN RAISE EXCEPTION 'pre-consent reader'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'ingest',null,ev,clock_timestamp(),13,100,10)->>'status'<>'closed' THEN RAISE EXCEPTION 'pre-consent write'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,wrong,key,'start',true,null,null,null,null,null)->>'status'<>'denied' THEN RAISE EXCEPTION 'wrong device'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,repeat('b',64),'start',true,null,null,null,null,null)->>'status'<>'denied' THEN RAISE EXCEPTION 'wrong proof'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'start',false,null,null,null,null,null)->>'status'<>'consent_required' THEN RAISE EXCEPTION 'missing consent'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'start',true,null,null,null,null,null)->>'status'<>'sharing' THEN RAISE EXCEPTION 'start'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'permit',null,null,null,null,null,null)->>'status'<>'sharing' THEN RAISE EXCEPTION 'no active slot'; END IF;
 t:=clock_timestamp();
 IF scc_b09_vigo_gps.device_action(rid,d,key,'ingest',null,ev,t,13,100,10)->>'status'<>'accepted' THEN RAISE EXCEPTION 'write'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'ingest',null,ev,t,13,100,10)->>'status'<>'duplicate' THEN RAISE EXCEPTION 'duplicate'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'ingest',null,ev,t,13,101,10)->>'status'<>'conflict' THEN RAISE EXCEPTION 'dedupe integrity'; END IF;
 IF scc_b09_vigo_gps.owner_latest(wrong,sid,rid) ? 'latest' OR scc_b09_vigo_gps.owner_latest(u,wrong,rid) ? 'latest' THEN RAISE EXCEPTION 'private read leaked'; END IF;
 -- STABLE snapshots refresh per SQL statement; backdate capture to see the fresh entry in this DO block.
 UPDATE scc_b09_vigo_gps.sample SET occurred_at=statement_timestamp()-interval '1 sec',received_at=statement_timestamp()-interval '1 sec' WHERE event_id=ev;
 IF scc_b09_vigo_gps.owner_latest(u,sid,rid)->>'status'<>'receiving' THEN RAISE EXCEPTION 'owner read'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'stop',null,null,null,null,null,null)->>'status'<>'stopped' THEN RAISE EXCEPTION 'stop'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'ingest',null,wrong,clock_timestamp(),14,100,10)->>'status'<>'closed'
 OR scc_b09_vigo_gps.owner_latest(u,sid,rid) ? 'latest' THEN RAISE EXCEPTION 'post-stop leak'; END IF;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'start',true,null,null,null,null,null)->>'status'<>'closed' OR
    scc_b09_vigo_gps.device_action(rid,d,key,'permit',null,null,null,null,null,null)->>'status'<>'closed'
 THEN RAISE EXCEPTION 'restarted stopped window'; END IF;
 UPDATE scc_b09_vigo_gps.pilot SET opens_at=clock_timestamp()-interval '3 min',ends_at=clock_timestamp()-interval '1 min',started_at=NULL,stopped_at=NULL;
 IF scc_b09_vigo_gps.device_action(rid,d,key,'start',true,null,null,null,null,null)->>'status'<>'denied' THEN RAISE EXCEPTION 'expiry'; END IF;
 SELECT count(*) INTO n FROM scc_b09_vigo_gps.sample;
 IF n<>1 THEN RAISE EXCEPTION 'wrong row count'; END IF;
END $$;
SELECT 'B09_VIGO_DURABLE_PILOT_LOCAL_PASS' AS result;
