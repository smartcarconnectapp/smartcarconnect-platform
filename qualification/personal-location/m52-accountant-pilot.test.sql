-- Isolated exact schema only. All rows are rolled back.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO auth.users(id) VALUES (md5('scc-local-owner-52')::uuid),(md5('scc-local-accountant-52')::uuid);
INSERT INTO auth.sessions(id,user_id) SELECT md5(x||'-s')::uuid,md5(x)::uuid FROM unnest(ARRAY['scc-local-owner-52','scc-local-accountant-52']) x;
SET LOCAL ROLE scc_app_login;
DO $setup$ DECLARE o uuid:=md5('scc-local-owner-52')::uuid; os uuid:=md5('scc-local-owner-52-s')::uuid; BEGIN
 IF scc.identity_admit(o,os)->>'status' IS DISTINCT FROM 'active'
 OR scc.personal_garage(o,os,'create',md5('m52-car-a')::uuid,'{"nickname":"Scoped fixture A"}')->>'status' IS DISTINCT FROM 'ready'
 OR scc.personal_garage(o,os,'create',md5('m52-car-b')::uuid,'{"nickname":"Scoped fixture B"}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'fixture vehicle setup'; END IF;
END $setup$;
DO $test$
DECLARE
 o uuid:=md5('scc-local-owner-52')::uuid; os uuid:=md5('scc-local-owner-52-s')::uuid;
 a uuid:=md5('scc-local-accountant-52')::uuid; ase uuid:=md5('scc-local-accountant-52-s')::uuid;
 v uuid:=md5('m52-car-a')::uuid; w uuid:=md5('m52-car-b')::uuid; vp uuid; wp uuid; tok uuid; r jsonb;
BEGIN
 IF scc.identity_admit(o,os)->>'status' IS DISTINCT FROM 'active' OR scc.identity_admit(a,ase)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture identity failed'; END IF;
 r:=scc.personal_garage(o,os,'list',NULL,NULL);
 SELECT (x->>'periodId')::uuid INTO vp FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=v::text;
 SELECT (x->>'periodId')::uuid INTO wp FROM jsonb_array_elements(r->'vehicles') x WHERE x->>'id'=w::text;
 tok:=(scc.vehicle_accountant_invite(o,os,'issue',v,vp,NULL,NULL)->>'token')::uuid;
 IF tok IS NULL OR vp IS NULL OR wp IS NULL THEN RAISE EXCEPTION 'fixture scope failed'; END IF;
 IF scc.vehicle_accountant_invite(a,ase,'preview',w,wp,tok,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_accountant_invite(a,ase,'request',w,wp,tok,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_accountant_invite(a,ase,'request',v,wp,tok,NULL)->>'status' IS DISTINCT FROM 'denied'
 OR scc.vehicle_accountant_invite(a,ase,'request',v,NULL,tok,NULL)->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'wrong car/period allowed'; END IF;
 IF scc.vehicle_accountant_invite(a,ase,'preview',v,vp,tok,NULL)->>'state' IS DISTINCT FROM 'new'
 OR scc.vehicle_accountant_invite(a,ase,'request',v,vp,tok,NULL)->>'state' IS DISTINCT FROM 'pending'
 OR scc.vehicle_accountant_invite(a,ase,'preview',NULL,NULL,tok,NULL)->>'state' IS DISTINCT FROM 'pending'
 THEN RAISE EXCEPTION 'valid or existing path failed'; END IF;
END $test$;
RESET ROLE;
DO $$BEGIN
 IF (SELECT count(*) FROM scc.vehicle_accountant_link_request)<>1 THEN RAISE EXCEPTION 'unexpected requests'; END IF;
END$$;
ROLLBACK;
SELECT 'M52_ACCOUNTANT_TOKEN_SCOPE_PASS';
