-- M18 is now an actual ordered migration in this candidate. No duplicate proposed DDL.
-- This script checks the closed-by-default actual migration; HTTP integration follows in CI.
BEGIN;
DO $t$
BEGIN
 IF (SELECT count(*) FROM information_schema.columns WHERE table_schema='scc' AND
 ((table_name='SavedProduct' AND column_name IN ('matchMarketplace','matchSellerId','matchItemId','matchVariantId','matchPolicyVersion','matchProofDigest','matchExpiresAt'))
 OR (table_name='AffiliateAccount' AND column_name IN ('channelRef','authorizationPolicyVersion','authorizationEvidenceId','authorizationExpiresAt'))
 OR (table_name='AffiliateLink' AND column_name IN ('channelRef','linkPolicyVersion','linkEvidenceId','linkExpiresAt'))) AND is_nullable='YES')<>15 THEN RAISE EXCEPTION 'M18 field baseline';END IF;
 IF EXISTS(SELECT 1 FROM scc.a11_policy_account()) OR EXISTS(SELECT 1 FROM scc.a11_tasks()) THEN RAISE EXCEPTION 'default gate open';END IF;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
 OR NOT has_function_privilege('scc_app_login','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'missing wrapper grant';END IF;
 IF has_function_privilege('scc_app_login','scc.a11_bind_saved_identity(uuid,uuid,uuid,integer,text,text,text,text,text,text,timestamptz)','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.a11_tasks()','EXECUTE')
 OR has_function_privilege('scc_app_login','scc.a11_effective_saved(uuid)','EXECUTE') THEN RAISE EXCEPTION 'private helper grant';END IF;
END $t$;
ROLLBACK;
