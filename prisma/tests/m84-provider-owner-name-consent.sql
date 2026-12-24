BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000841'),('00000000-0000-4000-8000-000000000842');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000841','00000000-0000-4000-8000-000000000841'),('10000000-0000-4000-8000-000000000842','00000000-0000-4000-8000-000000000842');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000841'; b uuid:='00000000-0000-4000-8000-000000000842'; sa uuid:='10000000-0000-4000-8000-000000000841'; sb uuid:='10000000-0000-4000-8000-000000000842'; pr uuid:='20000000-0000-4000-8000-000000000841'; v uuid:='30000000-0000-4000-8000-000000000841'; l uuid:='40000000-0000-4000-8000-000000000841'; au uuid; q jsonb; r jsonb;
BEGIN
 au:=(scc.identity_admit(a,sa)->>'accountId')::uuid;PERFORM scc.identity_admit(b,sb);
 UPDATE scc."AppUser" SET "displayName"='Fixture Private Owner' WHERE id=au;
 IF scc.personal_garage(a,sa,'create',v,'{"nickname":"Fixture car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle';END IF;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Provider'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',l))->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'legacy invite';END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l,'ownerNameConsent',true))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'provider name consent escalation';END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'legacy accept';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','ALL');
 r:=scc.provider_customer_rows(b,sb,q);IF r->'rows'->0->>'ownerName' IS NOT NULL OR jsonb_array_length(scc.provider_customer_rows(b,sb,q||'{"query":"Private Owner"}')->'rows')<>0 THEN RAISE EXCEPTION 'legacy exposure';END IF;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','portfolio','providerId',pr))->'links'->0->'basic'->>'ownerName' IS NOT NULL THEN RAISE EXCEPTION 'legacy detail exposure';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["BASIC"]'::jsonb,'ownerNameConsent',true))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'consent';END IF;
 IF scc.provider_customer_rows(b,sb,q)->'rows'->0->>'ownerName' IS DISTINCT FROM 'Fixture Private Owner' THEN RAISE EXCEPTION 'consent read';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["COMPLIANCE"]'::jsonb,'ownerNameConsent',true))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'restrict';END IF;
 IF scc.provider_customer_rows(b,sb,q)->'rows'->0->>'ownerName' IS NOT NULL THEN RAISE EXCEPTION 'removed basic leak'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["BASIC"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' OR scc.provider_customer_rows(b,sb,q)->'rows'->0->>'ownerName' IS NOT NULL THEN RAISE EXCEPTION 'legacy policy auto consent';END IF;
 RAISE NOTICE 'PASS M84 legacy name not disclosed, provider cannot self-consent, explicit owner scope, revocation of BASIC';
END $test$;
ROLLBACK;