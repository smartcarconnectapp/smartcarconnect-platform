#!/usr/bin/env bash
# Isolated PA02 proof only. No hosted endpoint, repository secret, deployment or live role changes.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test "${GITHUB_REF:-}" = refs/heads/pa02/m30a-dev-delivery
test "$(git rev-parse HEAD)" = '7f28be84d8e4de3d9b548933835e1e48f49d8651'
test -n "${PG_CONTAINER:-}"
db=scc_pa02_m30a_rehearsal
migration=prisma/migrations/20261214_m30a_pa02_automatic_intake
test -f "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  # Restore the cluster fixture role name even on failure; no live endpoint is used.
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c "DO \$restore\$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_pa02_legacy_fixture') THEN ALTER ROLE scc_pa02_legacy_fixture RENAME TO scc_runtime; END IF; END \$restore\$;" >/dev/null
  if test -d "$tmp/20261214_m30a_pa02_automatic_intake"; then mv "$tmp/20261214_m30a_pa02_automatic_intake" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_pa02_m30a_rehearsal WITH (FORCE);' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_pa02_m30a_rehearsal;'
psql_local <<'SQL'
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
CREATE ROLE scc_runtime NOLOGIN NOBYPASSRLS;
CREATE ROLE scc_app_login NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE scc_migration_login NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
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
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 30
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_pa02_m30a_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261214_m30a_pa02_automatic_intake" "$migration"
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
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>130 THEN RAISE EXCEPTION 'baseline RLS ownership'; END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>30 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M30 baseline ledger'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected restricted role privileges'; END IF;
END $parity$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000301');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000301');
SET ROLE scc_app_login;
DO $fixture$
DECLARE u uuid:='00000000-0000-4000-8000-000000000301';s uuid:='10000000-0000-4000-8000-000000000301';v uuid:='20000000-0000-4000-8000-000000000301';
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture identity'; END IF;
 IF scc.personal_garage(u,s,'create',v,'{"nickname":"PA02 rehearsal car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture garage'; END IF;
 IF scc.personal_expenses(u,s,v,'{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000301","occurredAt":"2025-01-01T00:00:00Z","amount":"125.50","category":"CAR_WASH"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture expense'; END IF;
 IF scc.a11_saved_products(u,s,'{"action":"save","requestId":"50000000-0000-4000-8000-000000000301","url":"https://shopee.co.th/product/123/456","scope":"UNCLASSIFIED"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture saved product'; END IF;
 IF scc.a11_saved_products(u,s,'{"action":"confirmPurchase","id":"50000000-0000-4000-8000-000000000301","requestId":"60000000-0000-4000-8000-000000000301"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture purchase confirmation'; END IF;
END $fixture$;
RESET ROLE;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") SELECT '70000000-0000-4000-8000-000000000301',id,'OWNER','ACTIVE',date_trunc('milliseconds',now()),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000301';
SET ROLE scc_app_login;
DO $group$
BEGIN
 IF scc.a11_central_admin('00000000-0000-4000-8000-000000000301','10000000-0000-4000-8000-000000000301','{"action":"comparisonGroupCreate","requestId":"80000000-0000-4000-8000-000000000301","name":"Legacy reviewed grouping","basis":"Fixture specification","variantId":null}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture group'; END IF;
END $group$;
RESET ROLE;
-- The full native suite exercises the legacy-role-present case. Mirror actual DEV here.
ALTER ROLE scc_runtime RENAME TO scc_pa02_legacy_fixture;
DO $absence$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN RAISE EXCEPTION 'legacy role must be absent during M30A'; END IF; END $absence$;
ALTER ROLE scc_app_login LOGIN;

SQL
node ../proof/scripts/m30a-deliver-dev.mjs isolated
git diff --exit-code -- prisma/migrations/
echo 'PASS PA02 exact M30A delivery driver on disposable PostgreSQL'
