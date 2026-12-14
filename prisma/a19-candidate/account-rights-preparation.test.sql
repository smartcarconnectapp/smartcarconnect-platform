-- Disposable provider-shaped PostgreSQL only, after both staged SQL files.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000193'),('00000000-0000-4000-8000-000000000194');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000193','00000000-0000-4000-8000-000000000193'),('10000000-0000-4000-8000-000000000194','00000000-0000-4000-8000-000000000194');
SET LOCAL ROLE scc_app_login;
DO $test$ BEGIN
 IF scc.identity_admit('00000000-0000-4000-8000-000000000193','10000000-0000-4000-8000-000000000193')->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit('00000000-0000-4000-8000-000000000194','10000000-0000-4000-8000-000000000194')->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture admission'; END IF;
END $test$;
RESET ROLE;
UPDATE scc."AppUser" SET "displayName"=CASE WHEN "authSubject"='00000000-0000-4000-8000-000000000193' THEN 'A19 Own Fixture' ELSE 'A19 Foreign Fixture' END WHERE "authSubject" IN ('00000000-0000-4000-8000-000000000193','00000000-0000-4000-8000-000000000194');
SET LOCAL ROLE scc_app_login;
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000193'; b uuid:='00000000-0000-4000-8000-000000000194'; sa uuid:='10000000-0000-4000-8000-000000000193'; sb uuid:='10000000-0000-4000-8000-000000000194'; e uuid; d uuid; foreign_e uuid; v uuid:='40000000-0000-4000-8000-000000000194'; foreign_period uuid; r jsonb;
BEGIN
 e:=(scc.identity_account_request(a,sa,'export')->>'requestId')::uuid;d:=(scc.identity_account_request(a,sa,'delete')->>'requestId')::uuid;foreign_e:=(scc.identity_account_request(b,sb,'export')->>'requestId')::uuid;
 r:=scc.a19_account_rights_prepare(a,sa,'export',e);
 IF r->>'status' IS DISTINCT FROM 'prepared' OR r->>'completeness' IS DISTINCT FROM 'PARTIAL' OR r->>'completed' IS DISTINCT FROM 'false' OR r->>'released' IS DISTINCT FROM 'false' OR r->'data'->'profile'->>'displayName' IS DISTINCT FROM 'A19 Own Fixture' OR r::text LIKE '%A19 Foreign Fixture%' OR r->'data'->'profile' ? 'authSubject' THEN RAISE EXCEPTION 'partial own projection';END IF;
 IF scc.a19_account_rights_prepare(a,sa,'export',foreign_e)->>'status' IS DISTINCT FROM 'denied' OR scc.a19_account_rights_prepare(a,sb,'export',e)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign request';END IF;
 r:=scc.a19_account_rights_prepare(a,sa,'delete',d);
 IF r->>'status' IS DISTINCT FROM 'prepared' OR r->>'executionAllowed' IS DISTINCT FROM 'false' OR r->>'reviewRequired' IS DISTINCT FROM 'true' OR r->>'completed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'deletion gate';END IF;
 r:=scc.a19_account_vehicle_rights_prepare(a,sa,e,NULL);
 IF r->>'status' IS DISTINCT FROM 'prepared' OR jsonb_array_length(r->'history'->'periods')<>0 THEN RAISE EXCEPTION 'own empty history';END IF;
 IF scc.personal_garage(b,sb,'create',v,jsonb_build_object('nickname','Foreign vehicle'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture vehicle';END IF;
 r:=scc.a19_account_vehicle_rights_prepare(b,sb,foreign_e,NULL);
 IF r->>'status' IS DISTINCT FROM 'prepared' OR jsonb_array_length(r->'history'->'periods')<>1 THEN RAISE EXCEPTION 'foreign own period';END IF;
 foreign_period:=(r->'history'->'periods'->0->>'id')::uuid;
 IF scc.a19_account_vehicle_rights_prepare(a,sa,e,foreign_period)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign period exposed';END IF;
 IF scc.a19_account_request_status(a,sa)->'exports'->0->>'state' IS DISTINCT FROM 'PENDING' OR scc.a19_account_request_status(a,sa)->'deletions'->0->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'preparation modified request';END IF;
END $test$;
RESET ROLE;
DO $test$ BEGIN
 IF has_function_privilege('anon','scc.a19_account_rights_prepare(uuid,uuid,text,uuid)','EXECUTE') OR has_function_privilege('authenticated','scc.a19_account_vehicle_rights_prepare(uuid,uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'public preparation';END IF;
END $test$;
ROLLBACK;
