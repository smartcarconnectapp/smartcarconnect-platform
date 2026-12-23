BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000851'),('00000000-0000-4000-8000-000000000852'),('00000000-0000-4000-8000-000000000853');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000851','00000000-0000-4000-8000-000000000851'),('10000000-0000-4000-8000-000000000852','00000000-0000-4000-8000-000000000852'),('10000000-0000-4000-8000-000000000853','00000000-0000-4000-8000-000000000853');
DO $test$
DECLARE a uuid:='00000000-0000-4000-8000-000000000851'; b uuid:='00000000-0000-4000-8000-000000000852'; z uuid:='00000000-0000-4000-8000-000000000853'; sa uuid:='10000000-0000-4000-8000-000000000851'; sb uuid:='10000000-0000-4000-8000-000000000852'; sz uuid:='10000000-0000-4000-8000-000000000853'; org1 uuid:='20000000-0000-4000-8000-000000000851'; org2 uuid:='20000000-0000-4000-8000-000000000852'; v1 uuid:='30000000-0000-4000-8000-000000000851'; v2 uuid:='30000000-0000-4000-8000-000000000852'; pr uuid:='40000000-0000-4000-8000-000000000851'; g1 uuid:='50000000-0000-4000-8000-000000000851'; g2 uuid:='50000000-0000-4000-8000-000000000852'; q jsonb; d jsonb; r jsonb;
BEGIN
 PERFORM scc.identity_admit(a,sa);PERFORM scc.identity_admit(b,sb);PERFORM scc.identity_admit(z,sz);
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','register','organizationId',org1,'name','Org A'))->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(b,sb,jsonb_build_object('action','register','organizationId',org2,'name','Org B'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'orgs';END IF;
 IF scc.a17_fleet(a,sa,jsonb_build_object('action','addVehicle','organizationId',org1,'vehicleId',v1,'make','Fixture','nickname','A'))->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(b,sb,jsonb_build_object('action','addVehicle','organizationId',org2,'vehicleId',v2,'make','Fixture','nickname','B'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicles';END IF;
 IF scc.a16_partner_workspace(z,sz,jsonb_build_object('action','register','providerId',pr,'name','Provider'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'provider';END IF;
 q:=jsonb_build_object('action','inviteOrg','organizationId',org1,'providerId',pr,'grantId',g1,'readCategories','["BASIC","COMPLIANCE"]'::jsonb,'writeCategories','["COMPLIANCE"]'::jsonb);
 IF scc.provider_org_action(a,sa,q)->>'state' IS DISTINCT FROM 'PENDING' OR scc.provider_org_action(z,sz,jsonb_build_object('action','acceptOrg','grantId',g1))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'grant A';END IF;
 q:=q||jsonb_build_object('organizationId',org2,'grantId',g2,'writeCategories','[]'::jsonb);
 IF scc.provider_org_action(b,sb,q)->>'state' IS DISTINCT FROM 'PENDING' OR scc.provider_org_action(z,sz,jsonb_build_object('action','acceptOrg','grantId',g2))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'grant B';END IF;
 q:=jsonb_build_object('action','customerRows','providerId',pr,'due','ALL');
 IF jsonb_array_length(scc.provider_customer_rows(z,sz,q)->'rows')<>2 OR scc.provider_customer_rows(a,sa,q)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'org rows or tenant scope';END IF;
 d:=jsonb_build_object('action','orgCompliance','grantId',g1,'vehicleId',v2,'details',jsonb_build_object('action','record','requestId',gen_random_uuid(),'type','ROAD_TAX','expiresOn',(now() AT TIME ZONE 'Asia/Bangkok')::date+365));
 IF scc.provider_org_vehicle(z,sz,d)->>'status' IS DISTINCT FROM 'denied' OR scc.provider_org_vehicle(z,sz,d||jsonb_build_object('grantId',g2))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'cross grant or readonly writes'; END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','revokeOrg','grantId',g2))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign owner revoke';END IF;
 UPDATE scc."Vehicle" SET status='ARCHIVED' WHERE id=v1;
 IF scc.provider_org_vehicle(z,sz,d||jsonb_build_object('vehicleId',v1))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'archived access';END IF;
 r:=scc.provider_customer_rows(z,sz,q);
 IF jsonb_array_length(r->'rows')<>1 OR r->'rows'->0->>'id' IS DISTINCT FROM v2::text THEN RAISE EXCEPTION 'archive projection';END IF;
 IF scc.provider_org_action(a,sa,jsonb_build_object('action','revokeOrg','grantId',g1))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke own';END IF;
 IF jsonb_array_length(scc.provider_customer_rows(z,sz,q)->'rows')<>1 THEN RAISE EXCEPTION 'other company grant lost';END IF;
 RAISE NOTICE 'PASS multi-organization separate grants, read-only and cross-grant denial, archived vehicle removed, other grant preserved';
END $test$;
ROLLBACK;