CREATE FUNCTION scc.gw(a text,p jsonb,g int DEFAULT 80) RETURNS text LANGUAGE sql AS $$ SELECT scc.b09_company_grant_phone_location(scc.f(7),repeat('a',64),a,scc.f(8),scc.f(3),scc.f(4),scc.f(2),scc.f(g),p)->>'status' $$;
DO $$ BEGIN
 IF scc.gw('start','{}') IS DISTINCT FROM 'denied' OR scc.gw('start','{"consent":true,"permission":true}',99) IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'scope/consent'; END IF;
 IF scc.gw('start','{"consent":true,"permission":true}') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'grant start'; END IF;
 IF NOT EXISTS(SELECT FROM scc."PersonalLocationShare" WHERE id=scc.f(8) AND "companyVehicleDriverGrantId"=scc.f(80)) THEN RAISE EXCEPTION 'canonical grant binding'; END IF;
END $$;
INSERT INTO scc."FleetMembership" VALUES(scc.f(55),scc.f(2),scc.f(1),'DRIVER','ACTIVE',NULL);
DO $$ BEGIN IF scc.gw('permit','{}') IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'ambiguous authority'; END IF; END $$;
DELETE FROM scc."FleetMembership" WHERE id=scc.f(55);
UPDATE scc.company_vehicle_driver_grant SET closed_at=now() WHERE id=scc.f(80);
DO $$ BEGIN
 IF scc.gw('permit','{}') IS DISTINCT FROM 'denied' OR scc.gw('ingest','{}') IS DISTINCT FROM 'denied' OR scc.gw('stop','{}') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'revoke boundary'; END IF;
 IF has_function_privilege('scc_app_login','scc.b09_company_grant_phone_location(uuid,text,text,uuid,uuid,uuid,uuid,uuid,jsonb)','execute') THEN RAISE EXCEPTION 'writer activated'; END IF;
END $$;
SELECT 'SCC_M71_COMPANY_GRANT_WRITER_TARGETED_PG_PASS';