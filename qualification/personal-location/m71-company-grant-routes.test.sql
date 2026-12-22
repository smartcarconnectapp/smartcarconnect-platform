CREATE FUNCTION scc.wire(p_action text,payload jsonb) RETURNS text LANGUAGE sql AS $$
 SELECT scc.b09_company_phone_location_grant_compatible(scc.f(7),repeat('a',64),p_action,scc.f(8),scc.f(3),scc.f(4),scc.f(30),payload)->>'status'
$$;
DO $$ BEGIN
 IF scc.wire('start','{"consent":true,"permission":true}') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'wire start'; END IF;
END $$;
DO $$ BEGIN
 IF scc.wire('ingest',jsonb_build_object('eventId',scc.f(9),'occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'latitude',1,'longitude',2,'accuracyMeters',3)) IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'wire ingest'; END IF;
END $$;
DO $$ DECLARE r jsonb; BEGIN
 r:=scc.b09_company_owner_location_grant_compatible(scc.f(32),scc.f(32),scc.f(3),scc.f(4),scc.f(30));
 IF (r#>>'{latest,latitude}')::numeric IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'owner point'; END IF;
 IF scc.b09_company_owner_location_grant_compatible(scc.f(20),scc.f(20),scc.f(3),scc.f(4),scc.f(30))->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver read'; END IF;
 IF scc.b09_company_driver_status_grant_compatible(scc.f(20),scc.f(20),scc.f(3),scc.f(4),scc.f(30)) IS DISTINCT FROM '{"status":"ready","view":"driver","sharingState":"sharing"}' THEN RAISE EXCEPTION 'point-free status'; END IF;
 IF jsonb_array_length(scc.owner_position_history_grant_compatible(scc.f(32),scc.f(32),scc.f(3),scc.f(4),scc.f(30),'COMPANY')->'points') IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'owner history'; END IF;
END $$;
UPDATE scc.company_vehicle_driver_grant SET closed_at=clock_timestamp() WHERE id=scc.f(80);
INSERT INTO scc."PersonalLocationPoint" VALUES(scc.f(8),scc.f(10),clock_timestamp(),clock_timestamp(),clock_timestamp()+interval '1 day',9,9,9);
DO $$ BEGIN
 IF scc.wire('permit','{}') IS DISTINCT FROM 'denied' OR scc.wire('stop','{}') IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'revocation native'; END IF;
 IF scc.b09_company_owner_location_grant_compatible(scc.f(32),scc.f(32),scc.f(3),scc.f(4),scc.f(30))->>'latest' IS NOT NULL THEN RAISE EXCEPTION 'revocation map'; END IF;
 IF jsonb_array_length(scc.owner_position_history_grant_compatible(scc.f(32),scc.f(32),scc.f(3),scc.f(4),scc.f(30),'COMPANY')->'points') IS DISTINCT FROM 1
 OR (scc.owner_position_history_grant_compatible(scc.f(32),scc.f(32),scc.f(3),scc.f(4),scc.f(30),'COMPANY')#>>'{points,0,latitude}')::numeric IS DISTINCT FROM 1
 THEN RAISE EXCEPTION 'revocation history preservation or invalid post-revoke point leak'; END IF;
 IF scc.owner_position_history_grant_compatible(scc.f(20),scc.f(20),scc.f(3),scc.f(4),scc.f(30),'COMPANY')->>'status' IS DISTINCT FROM 'denied' THEN RAISE EXCEPTION 'driver history'; END IF;
 IF has_function_privilege('scc_app_login','scc.b09_company_phone_location_grant_compatible(uuid,text,text,uuid,uuid,uuid,uuid,jsonb)','execute') THEN RAISE EXCEPTION 'runtime grant'; END IF;
END $$;
SELECT 'SCC_M71_COMPANY_GRANT_HISTORY_CUTOFF_PG_PASS';