-- A01 provider-owned auth boundary. Run only through an authorized, exact DEV admin delivery
-- or on the isolated PostgreSQL fixture. Never run as the application role.
BEGIN;
DO $guard$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname=current_user AND (rolsuper OR rolbypassrls))
 OR to_regclass('auth.users') IS NULL OR to_regclass('auth.sessions') IS NULL
 OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login')
 OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_app_login' AND NOT rolsuper AND NOT rolbypassrls)
 THEN RAISE EXCEPTION 'A01 provider boundary prerequisites absent'; END IF;
 IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname='scc_auth_private' AND nspowner<>(SELECT oid FROM pg_roles WHERE rolname=current_user))
 THEN RAISE EXCEPTION 'Unexpected provider boundary owner'; END IF;
END $guard$;
CREATE SCHEMA IF NOT EXISTS scc_auth_private AUTHORIZATION CURRENT_USER;
REVOKE ALL ON SCHEMA scc_auth_private FROM PUBLIC, anon, authenticated, service_role, scc_app_login;
-- Narrow boolean-only provider-state check, not a general privileged query interface.
-- Its caller is the private identity function owner, never a browser/Data API role.
CREATE OR REPLACE FUNCTION scc_auth_private.is_live_session(p_subject uuid,p_session uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
  WHERE s.id=p_session AND s.user_id=p_subject
    AND (s.not_after IS NULL OR s.not_after>statement_timestamp())
    AND u.deleted_at IS NULL AND NOT u.is_anonymous
    AND (u.banned_until IS NULL OR u.banned_until<=statement_timestamp())
 );
$fn$;
REVOKE ALL ON FUNCTION scc_auth_private.is_live_session(uuid,uuid)
 FROM PUBLIC, anon, authenticated, service_role, scc_app_login;
GRANT USAGE ON SCHEMA scc_auth_private TO scc_migration_login;
GRANT EXECUTE ON FUNCTION scc_auth_private.is_live_session(uuid,uuid) TO scc_migration_login;
COMMIT;
