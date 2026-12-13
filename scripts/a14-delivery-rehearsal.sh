#!/usr/bin/env bash
# Isolated A14 proof only. No hosted endpoint, repository secret, deployment or live role changes.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test -n "${PG_CONTAINER:-}"
db=scc_a14_capture_rehearsal
migration=prisma/migrations/20261213_a14_z_capture_first
test -f "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  if test -d "$tmp/20261213_a14_z_capture_first"; then mv "$tmp/20261213_a14_z_capture_first" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_a14_capture_rehearsal WITH (FORCE);' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_a14_capture_rehearsal;'
psql_local <<'SQL'
CREATE SCHEMA scc_migration;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY,banned_until timestamptz,deleted_at timestamptz,is_anonymous boolean NOT NULL DEFAULT false);
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),not_after timestamptz);
ALTER TABLE auth.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE auth.sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA auth FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA auth FROM PUBLIC;
SQL
psql_local < scripts/a01-auth-provider-boundary.sql
mv "$migration" "$tmp/"
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 21
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_a14_capture_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261213_a14_z_capture_first" "$migration"
psql_local <<'SQL'
-- Mirror verified DEV catalog ownership only for the private SCC and migration schemas.
ALTER SCHEMA scc OWNER TO scc_migration_login;
ALTER SCHEMA scc_migration OWNER TO scc_migration_login;
ALTER TABLE scc_migration._prisma_migrations OWNER TO scc_migration_login;
DO $parity$
DECLARE q record;
BEGIN
 FOR q IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',q.relname); END LOOP;
 FOR q IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' LOOP EXECUTE format('ALTER TYPE scc.%I OWNER TO scc_migration_login',q.typname); END LOOP;
 FOR q IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f' LOOP EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',q.signature); END LOOP;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>120 THEN RAISE EXCEPTION 'baseline RLS ownership'; END IF;
 IF (SELECT count(*) FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' AND t.typowner='scc_migration_login'::regrole)<>55 THEN RAISE EXCEPTION 'baseline enum ownership'; END IF;
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>33 THEN RAISE EXCEPTION 'baseline function ownership'; END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>21 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'baseline migration ledger'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected restricted role privileges'; END IF;
END $parity$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000141');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000141','00000000-0000-4000-8000-000000000141');
SET ROLE scc_app_login;
DO $fixture$
DECLARE u uuid:='00000000-0000-4000-8000-000000000141';s uuid:='10000000-0000-4000-8000-000000000141';v uuid:='20000000-0000-4000-8000-000000000141';
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture identity'; END IF;
 IF scc.personal_garage(u,s,'create',v,'{"nickname":"A14 rehearsal car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture garage'; END IF;
 IF scc.personal_expenses(u,s,v,'{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000141","occurredAt":"2025-01-01T00:00:00Z","amount":"125.50","category":"CAR_WASH"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture expense'; END IF;
END $fixture$;
RESET ROLE;
INSERT INTO scc."VehicleMembership"(id,"vehicleId","userId",role,status,"updatedAt") SELECT '30000000-0000-4000-8000-000000000141','20000000-0000-4000-8000-000000000141',id,'OWNER','ACTIVE',now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000141';
ALTER ROLE scc_app_login LOGIN;
SQL
# Fixture only: native object-state contract, no Storage API or provider object effects.
psql_local <<'SQL'
CREATE FUNCTION scc_auth_private.a14_object_state(text) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog AS $$ SELECT current_setting('scc_test.object_state',true) $$;
REVOKE ALL ON FUNCTION scc_auth_private.a14_object_state(text) FROM PUBLIC,anon,authenticated,service_role,scc_app_login;
GRANT EXECUTE ON FUNCTION scc_auth_private.a14_object_state(text) TO scc_migration_login;
SET ROLE scc_app_login;
DO $prior$
DECLARE u uuid:='00000000-0000-4000-8000-000000000141'; s uuid:='10000000-0000-4000-8000-000000000141'; v uuid:='20000000-0000-4000-8000-000000000141'; r uuid:='50000000-0000-4000-8000-000000000141'; a uuid:='60000000-0000-4000-8000-000000000141'; p jsonb;
BEGIN
 IF scc.personal_usage(u,s,v,jsonb_build_object('action','odometer','requestId',r,'occurredAt','2025-01-02T00:00:00Z','odometerKm','435085'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'prior reading'; END IF;
 p:=jsonb_build_object('recordId',r::text,'attachmentId',a::text);
 IF scc.a14_odometer_evidence(u,s,v,p||jsonb_build_object('action','reserve','sizeBytes','1024','checksum',repeat('a',64)))->'evidence'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'prior evidence reserve'; END IF;
 PERFORM set_config('scc_test.object_state','PRESENT',true);
 IF scc.a14_odometer_evidence(u,s,v,p||'{"action":"markReady"}')->'evidence'->>'state' IS DISTINCT FROM 'READY' THEN RAISE EXCEPTION 'prior evidence ready'; END IF;
 IF scc.a14_odometer_evidence(u,s,v,p||'{"action":"confirm","reviewedKm":"435085"}')->'evidence'->>'state' IS DISTINCT FROM 'CONFIRMED_PENDING_DELETE' THEN RAISE EXCEPTION 'prior evidence confirm'; END IF;
 PERFORM set_config('scc_test.object_state','ABSENT',true);
 IF scc.a14_odometer_evidence(u,s,v,p||'{"action":"markCleared"}')->'evidence'->>'state' IS DISTINCT FROM 'CONFIRMED_CLEARED' THEN RAISE EXCEPTION 'prior evidence clear'; END IF;
END $prior$;
RESET ROLE;
DROP FUNCTION scc_auth_private.a14_object_state(text);
SQL
node ../delivery/scripts/a14-deliver-dev.mjs isolated
# Run existing exact native proof now under the actual restricted function owner.
psql_local < prisma/tests/a14-temporary-evidence.sql
