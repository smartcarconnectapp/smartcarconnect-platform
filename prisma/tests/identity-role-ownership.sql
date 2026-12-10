-- Disposable CI only: exercise the actual non-BYPASSRLS ownership boundary.
ALTER SCHEMA scc OWNER TO scc_migration_login;
ALTER TABLE scc."AppUser" OWNER TO scc_migration_login;
ALTER TABLE scc."UserPreference" OWNER TO scc_migration_login;
ALTER TABLE scc."ExportRequest" OWNER TO scc_migration_login;
ALTER TABLE scc."DeletionRequest" OWNER TO scc_migration_login;
ALTER FUNCTION scc.identity_admit(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.identity_account_request(uuid,uuid,text) OWNER TO scc_migration_login;
DO $owner$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected fixture owner privilege'; END IF;
END $owner$;

ALTER TABLE scc."Garage" OWNER TO scc_migration_login;
ALTER TABLE scc."GarageMembership" OWNER TO scc_migration_login;
ALTER TABLE scc."Vehicle" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleOwnershipPeriod" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_garage(uuid,uuid,text,uuid,jsonb) OWNER TO scc_migration_login;

ALTER TABLE scc."VehiclePrivateIdentifier" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleMake" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleModel" OWNER TO scc_migration_login;
ALTER TABLE scc."VehicleVariant" OWNER TO scc_migration_login;
ALTER TABLE scc."Engine" OWNER TO scc_migration_login;
ALTER TABLE scc."EvidenceSource" OWNER TO scc_migration_login;
ALTER FUNCTION scc.personal_vehicle_identifiers(uuid,uuid,uuid,text,jsonb) OWNER TO scc_migration_login;
