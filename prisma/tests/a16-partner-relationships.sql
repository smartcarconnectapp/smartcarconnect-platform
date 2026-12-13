-- Disposable PostgreSQL only; no hosted customer data.
BEGIN;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000261'),('00000000-0000-4000-8000-000000000262'),('00000000-0000-4000-8000-000000000263');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000261','00000000-0000-4000-8000-000000000261'),('10000000-0000-4000-8000-000000000262','00000000-0000-4000-8000-000000000262'),('10000000-0000-4000-8000-000000000263','00000000-0000-4000-8000-000000000263');
SET LOCAL ROLE scc_app_login;
DO $a16$
DECLARE a uuid:='00000000-0000-4000-8000-000000000261'; b uuid:='00000000-0000-4000-8000-000000000262'; c uuid:='00000000-0000-4000-8000-000000000263'; sa uuid:='10000000-0000-4000-8000-000000000261'; sb uuid:='10000000-0000-4000-8000-000000000262'; sc uuid:='10000000-0000-4000-8000-000000000263'; v uuid:='20000000-0000-4000-8000-000000000261'; pr uuid:='30000000-0000-4000-8000-000000000261'; qr uuid:='30000000-0000-4000-8000-000000000262'; l uuid:='40000000-0000-4000-8000-000000000261'; m uuid:='40000000-0000-4000-8000-000000000262'; od uuid:='50000000-0000-4000-8000-000000000261'; r jsonb; inv jsonb; port jsonb;
BEGIN
 IF scc.identity_admit(a,sa)->>'status'<>'active' OR scc.identity_admit(b,sb)->>'status'<>'active' OR scc.identity_admit(c,sc)->>'status'<>'active' THEN RAISE EXCEPTION 'identity'; END IF;
 IF scc.personal_garage(a,sa,'create',v,'{"make":"Fixture","model":"A16 car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'vehicle'; END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','odometer','requestId',od,'occurredAt','2025-01-01T00:00:00Z','odometerKm','1234'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'odometer'; END IF;
 inv:=jsonb_build_object('action','register','providerId',pr,'name','Engine fixture');
 IF scc.a16_partner_workspace(b,sb,inv)->>'status' IS DISTINCT FROM 'ready' OR scc.a16_partner_workspace(b,sb,inv)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'register/replay'; END IF;
 IF scc.a16_partner_workspace(c,sc,jsonb_build_object('action','register','providerId',qr,'name','Insurance fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'second partner'; END IF;
 IF scc.a16_partner_workspace(c,sc,inv)->>'status' IS DISTINCT FROM 'conflict' THEN RAISE EXCEPTION 'foreign registration replay'; END IF;
 port:=jsonb_build_object('action','portfolio','providerId',pr);
 IF scc.a16_partner_workspace(c,sc,port)->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign portfolio'; END IF;
 inv:=jsonb_build_object('action','invite','providerId',pr,'vehicleId',v,'linkId',l);
 IF scc.a16_provider_link(a,sa,inv)->>'state' IS DISTINCT FROM 'PENDING' OR scc.a16_provider_link(a,sa,inv)->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'owner invite replay'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'state' IS DISTINCT FROM 'PENDING' OR r->'links'->0->>'vehicleId' IS NOT NULL OR r->'links'->0->>'basic' IS NOT NULL OR r->'links'->0->>'odometer' IS NOT NULL THEN RAISE EXCEPTION 'pending data leak %',r; END IF;
 IF scc.a16_provider_link(c,sc,jsonb_build_object('action','accept','linkId',l))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'foreign acceptance'; END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' OR scc.a16_provider_link(b,sb,jsonb_build_object('action','accept','linkId',l))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'provider acceptance/replay'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'odometer' IS DISTINCT FROM '1234' OR r->'links'->0->'basic'->>'model' IS DISTINCT FROM 'A16 car' THEN RAISE EXCEPTION 'default scope %',r; END IF;
 IF scc.a16_provider_link(c,sc,jsonb_build_object('action','invite','providerId',qr,'vehicleId',v,'linkId',m))->>'state' IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'provider invite'; END IF;
 r:=scc.a16_provider_link(a,sa,jsonb_build_object('action','list','vehicleId',v));
 IF jsonb_array_length(r->'links')<>2 THEN RAISE EXCEPTION 'owner complete provider list'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','accept','linkId',m))->>'state' IS DISTINCT FROM 'ACTIVE' THEN RAISE EXCEPTION 'owner acceptance'; END IF;
 IF scc.a16_provider_link(b,sb,jsonb_build_object('action','policy','linkId',l,'categories','[]'::jsonb))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'provider policy escalation'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','policy','linkId',l,'categories','["COMPLIANCE"]'::jsonb))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'owner policy'; END IF;
 r:=scc.a16_partner_workspace(b,sb,port);
 IF r->'links'->0->>'odometer' IS NOT NULL OR r->'links'->0->>'basic' IS NOT NULL OR r->'links'->0->'categories' IS DISTINCT FROM '["COMPLIANCE"]'::jsonb THEN RAISE EXCEPTION 'restricted scope %',r; END IF;
 r:=scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr));
 IF r->'links'->0->>'odometer' IS DISTINCT FROM '1234' THEN RAISE EXCEPTION 'independent scope'; END IF;
 IF scc.a16_provider_link(a,sa,jsonb_build_object('action','revoke','linkId',l))->>'state' IS DISTINCT FROM 'REVOKED' THEN RAISE EXCEPTION 'revoke'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(b,sb,port)->'links')<>0 THEN RAISE EXCEPTION 'revoked access'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr))->'links')<>1 THEN RAISE EXCEPTION 'independent provider lost'; END IF;
 IF scc.personal_garage(a,sa,'archive',v,NULL)->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'archive'; END IF;
 IF jsonb_array_length(scc.a16_partner_workspace(c,sc,jsonb_build_object('action','portfolio','providerId',qr))->'links')<>0 THEN RAISE EXCEPTION 'archived grant'; END IF;
END $a16$;
RESET ROLE;
DO $a16_native$
BEGIN
 IF (SELECT count(*) FROM scc."Vehicle" WHERE id='20000000-0000-4000-8000-000000000261')<>1 THEN RAISE EXCEPTION 'duplicate canonical vehicle'; END IF;
 IF (SELECT count(*) FROM scc."ProviderVehicleLink" WHERE "vehicleId"='20000000-0000-4000-8000-000000000261' AND status='REVOKED')<>2 THEN RAISE EXCEPTION 'revocation persistence'; END IF;
 IF has_table_privilege('scc_app_login','scc."ProviderVehicleLink"','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('authenticated','scc.a16_provider_link(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','scc.a16_partner_workspace(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'ACL'; END IF;
 RAISE NOTICE 'PASS A16 isolated two-way invitation, multi-provider, owner policy, independent revocation, scope and archive fence';
END $a16_native$;
ROLLBACK;
