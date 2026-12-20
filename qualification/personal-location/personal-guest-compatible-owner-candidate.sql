-- The old HTTP owner map must not bypass guest revoke when the guest overlay is enabled.
BEGIN;
CREATE FUNCTION scc.b09_owner_location_guest_compatible(subj uuid,sid uuid,vehicle uuid,period uuid,scope uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $m$
DECLARE r jsonb;
BEGIN
 r:=scc.b09_personal_owner_guest_location(subj,sid,vehicle,period,scope);
 IF r->>'status'='ready' THEN RETURN r;END IF;
 -- Non-personal clients of the original URL retain only the exact company-owned reader contract.
 r:=scc.b02_owner_vehicle_location(subj,sid,vehicle,period,scope);
 IF r->>'status'='ready' AND r#>>'{scope,kind}'='COMPANY' THEN RETURN r;END IF;
 RETURN '{"status":"denied"}';
END $m$;
ALTER FUNCTION scc.b09_owner_location_guest_compatible(uuid,uuid,uuid,uuid,uuid) OWNER TO scc_migration_login;
REVOKE ALL ON FUNCTION scc.b09_owner_location_guest_compatible(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
COMMIT;
