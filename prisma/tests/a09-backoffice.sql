-- A09 backoffice role boundary in isolated PostgreSQL only.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000091'),('00000000-0000-4000-8000-000000000092');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000091','00000000-0000-4000-8000-000000000091'),('10000000-0000-4000-8000-000000000092','00000000-0000-4000-8000-000000000092');
SET LOCAL ROLE scc_app_login;
SELECT scc.identity_admit('00000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091')->>'status';
SELECT scc.identity_admit('00000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000092')->>'status';
RESET ROLE;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT '93000000-0000-4000-8000-000000000001',id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000004';
SET LOCAL ROLE scc_app_login;
DO $t$
DECLARE os uuid:='00000000-0000-4000-8000-000000000004';ot uuid:='10000000-0000-4000-8000-000000000004';ss uuid:='00000000-0000-4000-8000-000000000091';st uuid:='10000000-0000-4000-8000-000000000091';bs uuid:='00000000-0000-4000-8000-000000000092';bt uuid:='10000000-0000-4000-8000-000000000092';account text;owner_account text;assignment text;grant_req jsonb;revoke_req jsonb;r jsonb;draft jsonb:='{"action":"create","requestId":"93000000-0000-4000-8000-000000000010","title":"Synthetic staff draft","category":"WIPER","listingUrl":"https://example.test/item","listingVariant":"Synthetic","imageUrl":"","fitmentNote":"Unverified","sourceReference":"https://example.test/evidence","rightsNote":"Synthetic only"}';
BEGIN
 account:=scc.identity_admit(ss,st)->>'accountId';owner_account:=scc.identity_admit(os,ot)->>'accountId';
 IF scc.a09_backoffice(os,ot,'{"action":"access"}')->>'role' IS DISTINCT FROM 'OWNER' THEN RAISE EXCEPTION 'owner admission';END IF;
 IF scc.a09_backoffice(ss,st,'{"action":"access"}')->>'status' IS DISTINCT FROM 'denied' OR scc.curated_products(ss,st,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' OR scc.a09_backoffice(os,st,'{"action":"access"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'ordinary/foreign admission';END IF;
 grant_req:=jsonb_build_object('action','grant','requestId','93000000-0000-4000-8000-000000000002','accountId',account,'role','STAFF');
 IF scc.a09_backoffice(os,ot,grant_req||jsonb_build_object('role','OWNER'))->>'status' IS DISTINCT FROM 'invalid' OR scc.a09_backoffice(os,ot,grant_req||jsonb_build_object('accountId',owner_account))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'owner escalation';END IF;
 r:=scc.a09_backoffice(os,ot,grant_req);
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'members')<>1 THEN RAISE EXCEPTION 'staff grant %',r;END IF;
 assignment:=r->'members'->0->>'assignmentId';
 r:=scc.a09_backoffice(os,ot,grant_req);
 IF r->'members'->0->>'assignmentId' IS DISTINCT FROM assignment OR jsonb_array_length(r->'members')<>1 THEN RAISE EXCEPTION 'grant replay';END IF;
 IF scc.a09_backoffice(os,ot,grant_req||'{"role":"ADMIN"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'altered replay';END IF;
 r:=scc.a09_backoffice(ss,st,'{"action":"access"}');
 IF r->>'role' IS DISTINCT FROM 'STAFF' OR jsonb_array_length(r->'members')<>0 THEN RAISE EXCEPTION 'staff access/team leak %',r;END IF;
 IF scc.a09_backoffice(ss,st,grant_req)->>'status' IS DISTINCT FROM 'denied' OR scc.curated_products(ss,st,'{"action":"approve"}')->>'status' IS DISTINCT FROM 'denied' OR scc.curated_products(ss,st,'{"action":"disable"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'staff escalation';END IF;
 r:=scc.curated_products(ss,st,draft);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'status' IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'staff draft %',r;END IF;
 r:=scc.curated_products(ss,st,draft||'{"action":"edit","requestId":"93000000-0000-4000-8000-000000000011","productId":"93000000-0000-4000-8000-000000000010","expectedRevision":1,"title":"Edited draft"}');
 IF r->'items'->0->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'staff edit %',r;END IF;
 revoke_req:=jsonb_build_object('action','revoke','requestId','93000000-0000-4000-8000-000000000003','accountId',account,'assignmentId',assignment);
 r:=scc.a09_backoffice(os,ot,revoke_req);
 IF r->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'revoke %',r;END IF;
 IF scc.a09_backoffice(ss,st,'{"action":"access"}')->>'status' IS DISTINCT FROM 'denied' OR scc.curated_products(ss,st,'{"action":"list"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'revoked staff admitted';END IF;
 r:=scc.a09_backoffice(os,ot,grant_req||'{"requestId":"93000000-0000-4000-8000-000000000004","role":"ADMIN"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR scc.a09_backoffice(ss,st,'{"action":"access"}')->>'role' IS DISTINCT FROM 'ADMIN' THEN RAISE EXCEPTION 'admin grant %',r;END IF;
 IF scc.a09_backoffice(ss,st,grant_req)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'admin team grant allowed';END IF;
 IF scc.a09_backoffice(os,ot,revoke_req||'{"requestId":"93000000-0000-4000-8000-000000000005"}')->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'stale revoke';END IF;
 r:=scc.curated_products(ss,st,'{"action":"reject","requestId":"93000000-0000-4000-8000-000000000012","productId":"93000000-0000-4000-8000-000000000010","expectedRevision":2,"reviewReason":"Synthetic evidence rejection"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items'->0->>'evidenceStatus' IS DISTINCT FROM 'REJECTED' THEN RAISE EXCEPTION 'admin review %',r;END IF;
 IF scc.a09_backoffice(bs,bt,'{"action":"access"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'unrelated user admitted';END IF;
END $t$;
RESET ROLE;
DO $t$ BEGIN
 IF (SELECT count(*) FROM scc."AuditEvent" WHERE action IN ('A09_TEAM_grant','A09_TEAM_revoke'))<>3 THEN RAISE EXCEPTION 'team audit count';END IF;
 IF (SELECT count(*) FROM scc."PlatformOperator" WHERE "authorityKind"='OWNER' AND status='ACTIVE')<>1 THEN RAISE EXCEPTION 'owner changed';END IF;
 IF has_function_privilege('scc_app_login','scc.a09_operator_role(uuid)','EXECUTE') OR has_table_privilege('scc_app_login','scc."PlatformOperator"','INSERT') OR has_table_privilege('scc_app_login','scc."PlatformRoleAssignment"','INSERT') THEN RAISE EXCEPTION 'broadened app grant';END IF;
END $t$;
DELETE FROM auth.sessions WHERE id='10000000-0000-4000-8000-000000000091';
SET LOCAL ROLE scc_app_login;
DO $t$ BEGIN IF scc.a09_backoffice('00000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','{"action":"access"}')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'dead admin session';END IF;END $t$;
RESET ROLE;
ROLLBACK;
