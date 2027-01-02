-- Disposable fixture only. No provider traffic; all actor and listing IDs are synthetic.
BEGIN;
DO $test$
DECLARE
 owner_subject uuid:=gen_random_uuid(); owner_session uuid:=gen_random_uuid();
 member_subject uuid:=gen_random_uuid(); member_session uuid:=gen_random_uuid();
 other_subject uuid:=gen_random_uuid(); other_session uuid:=gen_random_uuid();
 owner_op uuid; second_account uuid; account_evidence uuid:=gen_random_uuid(); link_evidence uuid:=gen_random_uuid();
 member_user uuid; saved_id uuid:=gen_random_uuid(); account_id uuid:=gen_random_uuid();
 original text:='https://shopee.co.th/product/10000001/20000002';
 draft text:='https://s.shopee.co.th/scc138_fixture';
 req jsonb; result jsonb; prior_count bigint;
BEGIN
 IF current_database()<>'scc' THEN RAISE EXCEPTION 'requires isolated SCC fixture'; END IF;
 INSERT INTO auth.users(id) VALUES(owner_subject),(member_subject),(other_subject);
 INSERT INTO auth.sessions(id,user_id) VALUES(owner_session,owner_subject),(member_session,member_subject),(other_session,other_subject);
 IF scc.identity_admit(owner_subject,owner_session)->>'status'<>'active'
 OR scc.identity_admit(member_subject,member_session)->>'status'<>'active'
 OR scc.identity_admit(other_subject,other_session)->>'status'<>'active' THEN RAISE EXCEPTION 'identity fixture failed'; END IF;
 INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt")
 SELECT gen_random_uuid(),u.id,'OWNER','ACTIVE',statement_timestamp()-interval '1 second',statement_timestamp()
 FROM scc."AppUser" u WHERE u."authSubject"=owner_subject;
 SELECT o.id INTO owner_op FROM scc."PlatformOperator" o JOIN scc."AppUser" u ON u.id=o."userId" WHERE u."authSubject"=owner_subject;
 SELECT id INTO member_user FROM scc."AppUser" WHERE "authSubject"=member_subject;
 INSERT INTO scc."Consent"(id,"userId",purpose,"policyVersion","grantedAt","updatedAt")
 VALUES(gen_random_uuid(),member_user,'COMMERCE_AUTO_PUBLIC_HISTORY','PA02_AUTO_INTAKE_V1',statement_timestamp()-interval '1 second',statement_timestamp());
 SELECT count(*) INTO prior_count FROM scc."CommerceListingSubmission";
 result:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','save','requestId',saved_id,'url',original,'scope','UNCLASSIFIED'));
 IF result->>'status' IS DISTINCT FROM 'ready' OR result->'legacyAutoIntakeConsent' IS DISTINCT FROM 'true'::jsonb
 OR result->'autoIntakeEnabled' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'save or legacy consent projection failed: %',result; END IF;
 IF scc.a11_saved_products(member_subject,member_session,'{"action":"list"}')->>'status' IS DISTINCT FROM 'ready'
 OR (SELECT count(*) FROM scc."CommerceListingSubmission")<>prior_count THEN RAISE EXCEPTION 'save/list auto-published'; END IF;
 IF scc.a11_saved_products(member_subject,member_session,'{"action":"submitPublicListing"}')->>'status' IS DISTINCT FROM 'invalid'
 OR scc.a11_saved_products(member_subject,member_session,'{"action":"autoIntakeGrant"}')->>'status' IS DISTINCT FROM 'invalid'
 OR scc.a11_central_admin(owner_subject,owner_session,'{"action":"publicListing"}')->>'status' IS DISTINCT FROM 'invalid'
 OR scc.a11_central_admin(owner_subject,owner_session,'{"action":"taskDraft"}')->>'status' IS DISTINCT FROM 'invalid'
 OR scc.a10_catalog_offers(owner_subject,owner_session,'{"action":"review"}')->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'legacy writer not blocked'; END IF;
 IF has_function_privilege('scc_app_login','scc.scc138_saved_products_legacy(uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.scc138_central_admin_legacy(uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.scc138_catalog_offers_legacy(uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected native privilege'; END IF;
 result:=scc.a11_central_admin(owner_subject,owner_session,jsonb_build_object('action','draftAccount','requestId',account_id,'externalAccountRef','scc138-fixture'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'draft account failed: %',result; END IF;
 SELECT a.id INTO account_id FROM scc."AffiliateAccount" a WHERE a."externalAccountRef"='scc138-fixture';
 req:=jsonb_build_object('action','c01SavedListingDraft','requestId',gen_random_uuid(),'accountId',account_id,'sourceUrl',original,'affiliateUrl',draft,'confirmed',true);
 IF scc.a11_central_admin(other_subject,other_session,req)->>'status' IS DISTINCT FROM 'denied'
 OR scc.a11_central_admin(owner_subject,owner_session,req||'{"sourceUrl":"https://shopee.co.th/product/10000001/20000003"}')->>'status' IS DISTINCT FROM 'conflict'
 OR scc.a11_central_admin(owner_subject,owner_session,req||'{"sellerName":"arbitrary store"}')->>'status' IS DISTINCT FROM 'invalid'
 THEN RAISE EXCEPTION 'draft provenance failed'; END IF;
 result:=scc.a11_central_admin(owner_subject,owner_session,req);
 IF result->>'status' IS DISTINCT FROM 'ready'
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(result->'links') AS l
               WHERE l->>'shortUrl'=draft AND l->>'savedBindingState'='LINKED_PENDING')
 THEN RAISE EXCEPTION 'saved listing draft/pending status failed: %',result; END IF;
 result:=scc.a11_central_admin(owner_subject,owner_session,'{"action":"list"}');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(result->'links') AS l
               WHERE l->>'shortUrl'=draft AND l->>'savedBindingState'='LINKED_PENDING')
 THEN RAISE EXCEPTION 'linked status did not survive reload'; END IF;
 IF scc.a11_central_admin(owner_subject,owner_session,req)->>'status' IS DISTINCT FROM 'ready'
 OR (SELECT count(*) FROM scc."AffiliateLink" WHERE "shortUrl"=draft AND status='DRAFT')<>1 THEN RAISE EXCEPTION 'draft replay failed'; END IF;
 result:=scc.a11_central_admin(owner_subject,owner_session,jsonb_build_object(
  'action','draftAccount','requestId',gen_random_uuid(),'externalAccountRef','scc138-fixture-2'));
 IF result->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second draft account fixture failed';END IF;
 SELECT id INTO second_account FROM scc."AffiliateAccount" WHERE "externalAccountRef"='scc138-fixture-2';
 result:=scc.a11_central_admin(owner_subject,owner_session,req||jsonb_build_object(
  'requestId',gen_random_uuid(),'accountId',second_account,'affiliateUrl','https://s.shopee.co.th/scc138_conflict'));
 IF result->>'status' IS DISTINCT FROM 'conflict'
 OR EXISTS(SELECT 1 FROM scc."AffiliateLink" WHERE "shortUrl"='https://s.shopee.co.th/scc138_conflict')
 THEN RAISE EXCEPTION 'ambiguous draft falsely succeeded or remained after rollback: %',result;END IF;
 result:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','click','id',saved_id,'requestId',gen_random_uuid()));
 IF result#>>'{reorder,effectiveUrl}' IS DISTINCT FROM original OR result#>>'{reorder,source}' IS DISTINCT FROM 'ORIGINAL'
 OR (SELECT "originalUrl" FROM scc."SavedProduct" WHERE id=saved_id) IS DISTINCT FROM original
 THEN RAISE EXCEPTION 'original fallback was not preserved: %',result; END IF;
 IF scc.a11_saved_products(other_subject,other_session,jsonb_build_object('action','click','id',saved_id,'requestId',gen_random_uuid()))->>'status' IS DISTINCT FROM 'denied'
 THEN RAISE EXCEPTION 'cross-account read was permitted'; END IF;
 -- EvidenceSource.observedAt is timestamptz(3). Rounding now() up can put newly
 -- created evidence after this DO statement's eligibility cutoff. Truncate only
 -- fixture observation times; preserve both the ambiguity and the positive checks.
 -- Positive route qualification is disposable-only. Both activation flags stay unchanged outside the fixture.
 INSERT INTO scc."EvidenceSource"(id,title,reference,"observedAt","reviewStatus","updatedAt")
 VALUES(account_evidence,'Synthetic authorization','https://example.test/scc138',date_trunc('milliseconds',statement_timestamp()),'VERIFIED',now()),
       (link_evidence,'Synthetic exact link',draft,date_trunc('milliseconds',statement_timestamp()),'VERIFIED',now());
 UPDATE scc."AffiliateAccount" SET status='ACTIVE',"channelAuthorizationStatus"='VERIFIED',
  "channelRef"='scc138-fixture',"authorizationPolicyVersion"='scc138-v1',"authorizationEvidenceId"=account_evidence,
  "authorizationExpiresAt"=now()+interval '1 day' WHERE id=account_id;
 UPDATE scc."AffiliateLink" SET status='ACTIVE',"channelRef"='scc138-fixture',
  "linkPolicyVersion"='scc138-v1',"linkEvidenceId"=link_evidence,"linkExpiresAt"=now()+interval '1 day'
 WHERE "shortUrl"=draft;
 INSERT INTO scc."FeatureRelease"(id,"featureKey",environment,version,state,"rolloutPercent","startsAt","endsAt","changedById","updatedAt")
 SELECT gen_random_uuid(),key,'DEV',1,'ACTIVE',100,now()-interval '1 minute',now()+interval '1 day',owner_op,now()
 FROM unnest(ARRAY['A11_PRIVATE_MATCHING','A11_AFFILIATE_HANDOFF']) AS fixture(key)
 -- The preceding A11 driver can leave identical, live synthetic flags.
 -- Reuse only a fully matching fixture; do not overwrite a different policy.
 WHERE NOT EXISTS (
  SELECT 1 FROM scc."FeatureRelease" f
  WHERE f."featureKey"=fixture.key AND f.environment='DEV' AND f.version=1
   AND f.state='ACTIVE' AND f."rolloutPercent"=100
   AND f."startsAt"<=now() AND f."endsAt">now()
 );
 IF (SELECT count(*) FROM scc."FeatureRelease" f
     WHERE f."featureKey" IN ('A11_PRIVATE_MATCHING','A11_AFFILIATE_HANDOFF')
       AND f.environment='DEV' AND f.version=1 AND f.state='ACTIVE' AND f."rolloutPercent"=100
       AND f."startsAt"<=now() AND f."endsAt">now())<>2
 THEN RAISE EXCEPTION 'incomplete A11 synthetic feature fixture'; END IF;
 -- Integrated CI retains the A11 driver's verified synthetic account. Prove
 -- ambiguous handoff fails closed, then isolate the single-account positive
 -- control inside this rollback-only test. Never alter unrelated accounts.
 IF EXISTS(SELECT 1 FROM scc."AffiliateAccount" a JOIN scc."EvidenceSource" e ON e.id=a."authorizationEvidenceId"
   WHERE a."externalAccountRef"='a11-ci-fixture' AND a."channelRef"='fixture-channel'
   AND a."authorizationPolicyVersion"='fixture-v1' AND a.status='ACTIVE' AND a."channelAuthorizationStatus"='VERIFIED'
   AND e.reference='https://example.test/fixture' AND e."reviewStatus"='VERIFIED') THEN
  IF EXISTS(SELECT 1 FROM scc.a11_policy_account()) OR scc.a11_effective_saved(saved_id) IS NOT NULL
  THEN RAISE EXCEPTION 'ambiguous A11 accounts must not qualify a link'; END IF;
  UPDATE scc."AffiliateAccount" a SET "channelAuthorizationStatus"='UNVERIFIED'
   FROM scc."EvidenceSource" e WHERE e.id=a."authorizationEvidenceId"
   AND a."externalAccountRef"='a11-ci-fixture' AND a."channelRef"='fixture-channel'
   AND a."authorizationPolicyVersion"='fixture-v1' AND a.status='ACTIVE' AND a."channelAuthorizationStatus"='VERIFIED'
   AND e.reference='https://example.test/fixture' AND e."reviewStatus"='VERIFIED';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM scc.a11_policy_account() a WHERE a.id=account_id)
 THEN RAISE EXCEPTION 'expected the single SCC138 test account'; END IF;
 result:=scc.a11_central_admin(owner_subject,owner_session,'{"action":"list"}');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(result->'links') AS l
               WHERE l->>'shortUrl'=draft AND l->>'savedBindingState'='LINKED_READY')
 THEN RAISE EXCEPTION 'eligible linked status was not reflected'; END IF;
 result:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','click','id',saved_id,'requestId',gen_random_uuid()));
 IF result#>>'{reorder,effectiveUrl}' IS DISTINCT FROM draft OR result#>>'{reorder,source}' IS DISTINCT FROM 'AFFILIATE'
    OR result#>>'{reorder,originalUrl}' IS DISTINCT FROM original THEN RAISE EXCEPTION 'eligible affiliate route failed: %',result; END IF;
 result:=scc.a11_saved_products(member_subject,member_session,jsonb_build_object('action','click','id',saved_id,'requestId',gen_random_uuid(),'preferOriginal',true));
 IF result#>>'{reorder,effectiveUrl}' IS DISTINCT FROM original OR result#>>'{reorder,source}' IS DISTINCT FROM 'ORIGINAL'
 THEN RAISE EXCEPTION 'explicit original choice failed'; END IF;
 result:=scc.a11_saved_products(member_subject,member_session,'{"action":"autoIntakeRevoke","policyVersion":"PA02_AUTO_INTAKE_V1"}');
 IF result->>'status' IS DISTINCT FROM 'ready' OR result->'legacyAutoIntakeConsent' IS DISTINCT FROM 'false'::jsonb
 OR NOT EXISTS(SELECT 1 FROM scc."SavedProduct" WHERE id=saved_id) THEN RAISE EXCEPTION 'retained withdrawal or bookmark failed'; END IF;
END $test$;
ROLLBACK;
