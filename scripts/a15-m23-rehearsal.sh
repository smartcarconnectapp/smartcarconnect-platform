#!/usr/bin/env bash
# Isolated A15 proof only. No hosted endpoint, repository secret, deployment or live role changes.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test -n "${PG_CONTAINER:-}"
db=scc_a15_transfer_rehearsal
migration=prisma/migrations/20261213_a15_personal_history
test -f "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  if test -d "$tmp/20261213_a15_personal_history"; then mv "$tmp/20261213_a15_personal_history" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_a15_transfer_rehearsal WITH (FORCE);' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_a15_transfer_rehearsal;'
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
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 22
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_a15_transfer_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261213_a15_personal_history" "$migration"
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
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>35 THEN RAISE EXCEPTION 'baseline function ownership'; END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>22 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'baseline migration ledger'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected restricted role privileges'; END IF;
END $parity$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000141');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000141','00000000-0000-4000-8000-000000000141');
SET ROLE scc_app_login;
DO $fixture$
DECLARE u uuid:='00000000-0000-4000-8000-000000000141';s uuid:='10000000-0000-4000-8000-000000000141';v uuid:='20000000-0000-4000-8000-000000000141';
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture identity'; END IF;
 IF scc.personal_garage(u,s,'create',v,'{"nickname":"A15 rehearsal car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture garage'; END IF;
 IF scc.personal_expenses(u,s,v,'{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000141","occurredAt":"2025-01-01T00:00:00Z","amount":"125.50","category":"CAR_WASH"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture expense'; END IF;
END $fixture$;
RESET ROLE;
INSERT INTO scc."VehicleMembership"(id,"vehicleId","userId",role,status,"updatedAt") SELECT '30000000-0000-4000-8000-000000000141','20000000-0000-4000-8000-000000000141',id,'OWNER','ACTIVE',now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000141';
ALTER ROLE scc_app_login LOGIN;
SQL
# Compare normalized records across every SCC table and exact prior ledger entries.
snapshot() {
 psql_local -qAt <<'SQL'
SELECT migration_name||':'||checksum FROM scc_migration._prisma_migrations WHERE migration_name<>'20261213_a15_personal_history' ORDER BY migration_name;
SELECT format('SELECT %L||''|''||md5(coalesce(string_agg((to_jsonb(t)-%L)::text,'','' ORDER BY (to_jsonb(t)-%L)::text),'''')) FROM scc.%I t;',tablename,CASE WHEN tablename='VehicleTransfer' THEN 'disclosureSnapshot' ELSE '__no_column__' END,CASE WHEN tablename='VehicleTransfer' THEN 'disclosureSnapshot' ELSE '__no_column__' END,tablename) FROM pg_tables WHERE schemaname='scc' ORDER BY tablename
\gexec
SQL
}
snapshot > "$tmp/before"
# Only disposable local role; no hosted secret or endpoint.
psql_local -c "ALTER ROLE scc_migration_login LOGIN PASSWORD 'isolated-a15-rehearsal-only';"
export MIGRATION_DATABASE_URL='postgresql://scc_migration_login:isolated-a15-rehearsal-only@127.0.0.1:5432/scc_a15_transfer_rehearsal?schema=scc_migration'
npx --no-install prisma migrate deploy
npx --no-install prisma migrate status
snapshot > "$tmp/after"
diff -u "$tmp/before" "$tmp/after"
psql_local <<'SQL'
ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>23 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M23 ledger'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>120 THEN RAISE EXCEPTION 'RLS ownership'; END IF;
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>38 THEN RAISE EXCEPTION 'function owner count'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner<>'scc_migration_login'::regrole) THEN RAISE EXCEPTION 'unexpected function owner'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename='scc_migration_login') THEN RAISE EXCEPTION 'migration cleanup'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND n.nspname IN ('scc','scc_migration') AND c.relkind='r' AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) THEN RAISE EXCEPTION 'direct table access'; END IF;
 IF NOT has_function_privilege('scc_app_login','scc.a15_transfer(uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('scc_app_login','scc.a15_personal_history(uuid,uuid,uuid,boolean)','EXECUTE') THEN RAISE EXCEPTION 'runtime access'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles r CROSS JOIN unnest(ARRAY['scc.a15_transfer(uuid,uuid,jsonb)','scc.a15_personal_history(uuid,uuid,uuid,boolean)','scc.a15_transfer_snapshot(uuid,uuid,jsonb)']) f WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime') AND has_function_privilege(r.oid,f,'EXECUTE')) OR has_function_privilege('scc_app_login','scc.a15_transfer_snapshot(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'function ACL'; END IF;
END $verify$;
SQL
# Execute actual existing exact lifecycle tests under restricted function ownership.
psql_local < prisma/tests/lifecycle-analytics.sql
# Additional narrow pre-effect proof on synthetic records only.
psql_local < ../delivery/scripts/a15-pre-effect.sql
git diff --exit-code -- prisma/migrations/
echo 'PASS A15 isolated M22-to-M23 restricted-owner Prisma rehearsal, prior ledger and all 120 table records preserved; ACL, expiry, identifier fence, rollback and cleanup'
