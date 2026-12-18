BEGIN;
DO $test$
DECLARE owner_subject uuid:=gen_random_uuid(); owner_session uuid:=gen_random_uuid();
 member_subject uuid:=gen_random_uuid(); member_session uuid:=gen_random_uuid();
 original text:='https://th.shp.ee/scc138_existing?fromSource=copy_link';
 affiliate text:='https://s.shopee.co.th/scc138_fixture';
 saved uuid:=gen_random_uuid(); out jsonb; req jsonb;
BEGIN
 IF current_database()<>'scc' THEN RAISE EXCEPTION 'isolated fixture only'; END IF;
 INSERT INTO auth.users(id) VALUES(owner_subject),(member_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_session,owner_subject),(member_session,member_subject);
 IF scc.identity_admit(owner_subject,owner_session)->>'status'<>'active' OR
 scc.identity_admit(member_subject,member_session)->>'status'<>'active' THEN RAISE EXCEPTION 'identity fixture'; END IF;
 INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT gen_random_uuid(),id,'OWNER','ACTIVE',statement_timestamp()-interval '1 second',statement_timestamp()
 FROM scc."AppUser" WHERE "authSubject"=owner_subject;
 INSERT INTO scc."SavedProduct"(id,"userId","originalUrl",scope,"updatedAt")
 SELECT saved,id,original,'UNCLASSIFIED',now() FROM scc."AppUser" WHERE "authSubject"=member_subject;
 INSERT INTO scc."C01SavedAffiliateLinkDraft"("savedProductId","affiliateUrl","requestId","updatedAt")
 VALUES(saved,affiliate,gen_random_uuid(),now());
 out:=scc.c01_saved_link_binding(owner_subject,owner_session,'{"action":"c01BindingList"}');
 IF (out->>'waiting')::int<>1 OR (out->>'passed')::int<>0 OR out#>>'{rows,0,affiliateUrl}' IS DISTINCT FROM affiliate
 THEN RAISE EXCEPTION 'pre-existing link not reused as untested'; END IF;
 req:=jsonb_build_object('action','c01BindTestPassed','sourceUrl',original,'affiliateUrl',affiliate,'requestId',gen_random_uuid());
 IF scc.c01_saved_link_binding(member_subject,member_session,req)->>'status' IS DISTINCT FROM 'denied'
 OR scc.c01_saved_link_binding(owner_subject,owner_session,req||'{"affiliateUrl":"https://other.invalid/"}')->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'permission or URL gate missing'; END IF;
 IF scc.c01_saved_link_binding(owner_subject,owner_session,req)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'save without test accepted'; END IF;
 IF scc.c01_saved_link_binding(owner_subject,owner_session,req||'{"action":"c01RecordSavedLinkTest"}')->>'status' IS DISTINCT FROM 'ready'
 THEN RAISE EXCEPTION 'test receipt did not persist'; END IF;
 IF (SELECT "testedAt" FROM scc."C01SavedAffiliateLinkDraft" WHERE "savedProductId"=saved) IS NOT NULL
 THEN RAISE EXCEPTION 'test saved binding before Save'; END IF;
 IF scc.c01_saved_link_binding(owner_subject,owner_session,req||jsonb_build_object('affiliateUrl',affiliate||'wrong'))->>'status' IS DISTINCT FROM 'conflict'
 THEN RAISE EXCEPTION 'edited URL reused test'; END IF;
 IF scc.c01_saved_link_binding(owner_subject,owner_session,req)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'binding failed'; END IF;
 out:=scc.c01_saved_link_binding(owner_subject,owner_session,'{"action":"c01BindingList"}');
 IF (out->>'waiting')::int<>0 OR (out->>'passed')::int<>1 OR out#>>'{rows,0,testedAt}' IS NULL
 THEN RAISE EXCEPTION 'binding result did not persist'; END IF;
 IF scc.a11_saved_products(member_subject,member_session,'{"action":"list"}')#>>'{items,0,affiliateBound}' IS DISTINCT FROM 'true'
 OR scc.a11_saved_products(owner_subject,owner_session,'{"action":"list"}')#>>'{items,0,affiliateBound}' IS NOT NULL
 OR scc.a11_effective_saved(saved) IS NOT NULL THEN RAISE EXCEPTION 'binding display, isolation or route'; END IF;
 UPDATE scc."SavedProduct" SET title='Renamed' WHERE id=saved;
 IF scc.a11_saved_products(member_subject,member_session,'{"action":"list"}')#>>'{items,0,affiliateBound}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'rename invalidated verified link'; END IF;
 UPDATE scc."SavedProduct" SET "originalUrl"='https://shopee.co.th/product/12345/123456789' WHERE id=saved;
 IF scc.a11_saved_products(member_subject,member_session,'{"action":"list"}')#>>'{items,0,affiliateBound}' IS NOT NULL
 OR EXISTS(SELECT 1 FROM scc."C01SavedAffiliateLinkDraft" WHERE "savedProductId"=saved AND "testedAt" IS NOT NULL)
 THEN RAISE EXCEPTION 'previous URL still decorated'; END IF;
END $test$;
ROLLBACK;
