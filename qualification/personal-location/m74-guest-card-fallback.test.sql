\set ON_ERROR_STOP on
\ir home-share-handoff-fixture.sql
\ir ../../prisma/migrations/20261222_m69_home_share_handoff/migration.sql
\ir home-share-handoff-checks.sql
\ir ../../prisma/migrations/20261222_m74_guest_home_share_recipient/migration.sql
-- Strong synthetic guest admission, scoped to one active invite and one account.
CREATE TABLE scc.fixture_active_guest(invitation uuid PRIMARY KEY, subject uuid, vehicle uuid, period uuid);
CREATE OR REPLACE FUNCTION scc.b09_personal_guest_status(uuid,uuid,uuid,uuid,uuid)
RETURNS jsonb LANGUAGE sql AS $$ SELECT CASE WHEN EXISTS(SELECT 1 FROM scc.fixture_active_guest g
 WHERE g.invitation=$5 AND g.subject=$1 AND g.vehicle=$3 AND g.period=$4) THEN '{"status":"ready"}'::jsonb ELSE '{"status":"denied"}'::jsonb END $$;
DO $$ DECLARE own uuid:=gen_random_uuid(); owner_sub uuid:=gen_random_uuid(); guest uuid:=gen_random_uuid(); guest_sub uuid:=gen_random_uuid();
 outsider uuid:=gen_random_uuid(); outsider_sub uuid:=gen_random_uuid(); sid uuid:=gen_random_uuid(); car uuid:=gen_random_uuid(); per uuid:=gen_random_uuid(); invite uuid:=gen_random_uuid();
 phone uuid:=gen_random_uuid(); c jsonb; rid uuid; BEGIN
 INSERT INTO scc."AppUser" VALUES(own,owner_sub,'ACTIVE',NULL),(guest,guest_sub,'ACTIVE',NULL),(outsider,outsider_sub,'ACTIVE','Other');
 INSERT INTO scc.fixture_session VALUES(sid);
 INSERT INTO scc.b09_personal_drive_invitation VALUES(invite,car,per,own);
 INSERT INTO scc.fixture_active_guest VALUES(invite,guest_sub,car,per);
 c:=scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,per,invite);
 IF c->>'status' IS DISTINCT FROM 'ready' OR c->>'audienceOwnerId' IS DISTINCT FROM own::text
 OR c->>'recipient' NOT LIKE '%'||right(own::text,8) OR c->'deviceId' IS DISTINCT FROM 'null'::jsonb OR c->>'sharingState' IS DISTINCT FROM 'unavailable' THEN RAISE EXCEPTION 'missing-owner name card denied: %',c; END IF;
 IF scc.home_share_context(outsider_sub,sid,'PERSONAL_GUEST',car,per,invite) IS NOT NULL
 OR scc.home_share_context(guest_sub,gen_random_uuid(),'PERSONAL_GUEST',car,per,invite) IS NOT NULL
 OR scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',gen_random_uuid(),per,invite) IS NOT NULL
 OR scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,gen_random_uuid(),invite) IS NOT NULL THEN RAISE EXCEPTION 'scope/session bypass'; END IF;
 UPDATE scc."AppUser" SET "displayName"='Known owner' WHERE id=own;
 IF scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,per,invite)->>'recipient' IS DISTINCT FROM 'Known owner' THEN RAISE EXCEPTION 'valid owner name lost'; END IF;
 UPDATE scc."AppUser" SET "displayName"=chr(10)||'Bad name' WHERE id=own;
 IF scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,per,invite)->>'recipient' NOT LIKE '%'||right(own::text,8) THEN RAISE EXCEPTION 'unsafe name shown'; END IF;
 INSERT INTO scc."DurableAndroidDevice" VALUES(phone,guest,repeat('c',64),NULL,now()+interval '1 day');
 IF scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,per,invite)->>'sharingState' IS DISTINCT FROM 'stopped' THEN RAISE EXCEPTION 'paired status incorrect'; END IF;
 IF scc.home_share_issue(guest_sub,sid,phone,'PERSONAL_GUEST',car,per,invite,'start',own,false) IS NOT NULL THEN RAISE EXCEPTION 'started without explicit consent'; END IF;
 rid:=scc.home_share_issue(guest_sub,sid,phone,'PERSONAL_GUEST',car,per,invite,'start',own,true);
 IF rid IS NULL THEN RAISE EXCEPTION 'authorized explicit sharing request unavailable'; END IF;
 DELETE FROM scc.fixture_active_guest WHERE invitation=invite;
 IF scc.home_share_context(guest_sub,sid,'PERSONAL_GUEST',car,per,invite) IS NOT NULL
 OR scc.home_share_claim(rid,phone,repeat('c',64)) IS NOT NULL THEN RAISE EXCEPTION 'revoked grant retained access'; END IF;
 IF NOT has_function_privilege('scc_app_login','scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('anon','scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','scc.home_share_context(uuid,uuid,text,uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'ACL drift'; END IF;
END$$;
SELECT 'SCC_M74_GUEST_CARD_FALLBACK_PASS';
