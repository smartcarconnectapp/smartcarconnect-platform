BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000791'),('00000000-0000-4000-8000-000000000792'),('00000000-0000-4000-8000-000000000793');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000791','00000000-0000-4000-8000-000000000791'),('10000000-0000-4000-8000-000000000792','00000000-0000-4000-8000-000000000792'),('10000000-0000-4000-8000-000000000793','00000000-0000-4000-8000-000000000793');
DO $org$
DECLARE a uuid:='00000000-0000-4000-8000-000000000791'; b uuid:='00000000-0000-4000-8000-000000000792'; z uuid:='00000000-0000-4000-8000-000000000793'; sa uuid:='10000000-0000-4000-8000-000000000791'; sb uuid:='10000000-0000-4000-8000-000000000792'; sz uuid:='10000000-0000-4000-8000-000000000793'; org uuid:='20000000-0000-4000-8000-000000000791'; pr uuid:='30000000-0000-4000-8000-000000000791'; gid uuid:='40000000-0000-4000-8000-000000000791'; v uuid:='50000000-0000-4000-8000-000000000791'; v2 uuid:='50000000-0000-4000-8000-000000000792'; personal uuid:='50000000-0000-4000-8000-000000000793'; link uuid:='60000000-0000-4000-8000-000000000791'; q jsonb; r jsonb;
BEGIN
 PERFORM scc.identity_admit(a,sa);PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',org,'name','Fleet Demo'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fleet register';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v,'make','Fixture','nickname','Company 1'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'first vehicle';END IF;
 IF scc.personal_garage(a,sa,'create',personal,'{"nickname":"Private vehicle"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'private';END IF;
 IF scc.a16_partner_workspace(b,sb,jsonb_build_object('action','register','providerId',pr,'name','Provider Demo','providerKind','INSPECTION_STATION'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider register'; END IF;
 q:=jsonb_build_object('action','inviteOrg','organizationId',org,'providerId',pr,'grantId',gid,'readCategories','["BASIC","COMPLIANCE"]'::jsonb,'writeCategories','["COMPLIANCE"]'::jsonb);
 IF scc.provider_org_action(z,sz,q)->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_action(a,sa,q||'{"readCategories":["BASIC","FUEL"]}')->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'scope deny';END IF;
 IF scc.provider_org_action(a,sa,q)->>'state' IS DISTINCT FROM 'PENDING' OR scc.provider_org_action(a,sa,q)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'invite replay';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','ALL');
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>0 THEN RAISE EXCEPTION 'pending leak';END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','acceptOrg','grantId',gid))->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_action(z,sz,jsonb_build_object('action','acceptOrg','grantId',gid))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'recipient bind';END IF;
 IF scc.provider_org_action(b,sb,jsonb_build_object('action','acceptOrg','grantId',gid))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'accept';END IF;
 r:=scc.provider_customer_rows(b,sb,q);IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'ownerName' IS DISTINCT FROM 'Fleet Demo' OR r->'rows'->0->>'grantId' IS DISTINCT FROM gid::text THEN RAISE EXCEPTION 'org row %',r; END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org,'vehicleId',v2,'make','Fixture','nickname','Company 2'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'future vehicle';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>2 THEN RAISE EXCEPTION 'future row';END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',link))->>'state' IS DISTINCT FROM 'PENDING' OR scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',link))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'independent per-car';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(b,sb,q)->'rows')<>2 THEN RAISE EXCEPTION 'duplicate';END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','revokeOrg','grantId',gid))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke';END IF;
 r:=scc.provider_customer_rows(b,sb,q);IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'kind' IS DISTINCT FROM 'LINK' OR r->'rows'->0->>'id' IS DISTINCT FROM link::text THEN RAISE EXCEPTION 'independent link preserved %',r;END IF;
 IF has_table_privilege('scc_app_login','scc."ProviderOrganizationGrant"','SELECT') OR has_function_privilege('anon','scc.provider_org_action(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
 RAISE NOTICE 'PASS M79/M80 pending recipient, least scope, future owned vehicles, duplicate avoidance, independent per-car grant after revoke';
END $org$;
ROLLBACK;