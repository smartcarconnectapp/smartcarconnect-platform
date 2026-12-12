#!/usr/bin/env bash
# Isolated A13 proof only. No hosted endpoint, repository secret, deployment or live role changes.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test -n "${PG_CONTAINER:-}"
db=scc_a13_rehearsal
migration=prisma/migrations/20261213_a13_family_sharing
test -f "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  if test -d "$tmp/20261213_a13_family_sharing"; then mv "$tmp/20261213_a13_family_sharing" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_a13_rehearsal WITH (FORCE);' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_a13_rehearsal;'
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
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 18
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_a13_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261213_a13_family_sharing" "$migration"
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
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>29 THEN RAISE EXCEPTION 'baseline function ownership'; END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>18 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'baseline migration ledger'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'unexpected restricted role privileges'; END IF;
END $parity$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000141');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000141','00000000-0000-4000-8000-000000000141');
SET ROLE scc_app_login;
DO $fixture$
DECLARE u uuid:='00000000-0000-4000-8000-000000000141';s uuid:='10000000-0000-4000-8000-000000000141';v uuid:='20000000-0000-4000-8000-000000000141';
BEGIN
 IF scc.identity_admit(u,s)->>'status' IS DISTINCT FROM 'active' THEN RAISE EXCEPTION 'fixture identity'; END IF;
 IF scc.personal_garage(u,s,'create',v,'{"nickname":"A13 rehearsal car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture garage'; END IF;
 IF scc.personal_expenses(u,s,v,'{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000141","occurredAt":"2025-01-01T00:00:00Z","amount":"125.50","category":"CAR_WASH"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture expense'; END IF;
END $fixture$;
RESET ROLE;
INSERT INTO scc."VehicleMembership"(id,"vehicleId","userId",role,status,"updatedAt") SELECT '30000000-0000-4000-8000-000000000141','20000000-0000-4000-8000-000000000141',id,'OWNER','ACTIVE',now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000141';
-- Only a disposable, localhost-only role login for the native Prisma driver.
ALTER ROLE scc_migration_login LOGIN PASSWORD 'isolated-a13-rehearsal-only';
SQL
snapshot() {
 psql_local -qAt <<'SQL'
SELECT migration_name||':'||checksum FROM scc_migration._prisma_migrations WHERE migration_name<>'20261213_a13_family_sharing' ORDER BY migration_name;
SELECT md5(coalesce(string_agg(to_jsonb(e)::text,',' ORDER BY e.id),'')) FROM scc."Expense" e;
SELECT md5(coalesce(string_agg(to_jsonb(v)::text,',' ORDER BY v.id),'')) FROM scc."Vehicle" v;
SELECT md5(coalesce(string_agg((to_jsonb(m)-ARRAY['sharePeriodId','shareInvitedById','shareInviteId','shareExpiresAt','shareAcceptedAt'])::text,',' ORDER BY m.id),'')) FROM scc."VehicleMembership" m;
SQL
}
snapshot > "$tmp/before"
export MIGRATION_DATABASE_URL='postgresql://scc_migration_login:isolated-a13-rehearsal-only@127.0.0.1:5432/scc_a13_rehearsal?schema=scc_migration'
npx --no-install prisma migrate deploy
npx --no-install prisma migrate status
snapshot > "$tmp/after"
diff -u "$tmp/before" "$tmp/after"
psql_local <<'SQL'
ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>19 OR NOT EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE migration_name='20261213_a13_family_sharing' AND finished_at IS NOT NULL AND rolled_back_at IS NULL) OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'A13 ledger'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>120 THEN RAISE EXCEPTION 'A13 RLS ownership'; END IF;
 IF EXISTS(SELECT 1 FROM scc."VehicleMembership" WHERE "shareInviteId" IS NOT NULL OR "sharePeriodId" IS NOT NULL OR "shareAcceptedAt" IS NOT NULL OR "shareInvitedById" IS NOT NULL OR "shareExpiresAt" IS NOT NULL) THEN RAISE EXCEPTION 'legacy member changed'; END IF;
 IF NOT has_function_privilege('scc_app_login','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a13_shared_scope(uuid,uuid)','EXECUTE') OR has_function_privilege('authenticated','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','scc.a13_family(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'A13 function ACL'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner<>'scc_migration_login'::regrole) THEN RAISE EXCEPTION 'A13 function owner'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename='scc_migration_login') THEN RAISE EXCEPTION 'A13 isolated role cleanup'; END IF;
END $verify$;
SET ROLE scc_app_login;
DO $verify$
BEGIN
 IF scc.personal_expenses('00000000-0000-4000-8000-000000000141','10000000-0000-4000-8000-000000000141','20000000-0000-4000-8000-000000000141','{"action":"list","period":"2025","scope":"vehicle"}')->'totals'->0->>'amount' IS DISTINCT FROM '125.50' THEN RAISE EXCEPTION 'A13 owner ledger continuity'; END IF;
 IF scc.a13_family('00000000-0000-4000-8000-000000000141','10000000-0000-4000-8000-000000000141','{"action":"list"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'A13 family baseline'; END IF;
END $verify$;
RESET ROLE;
SQL
git diff --exit-code -- prisma/migrations/
echo 'PASS A13 isolated M18-to-A13 restricted-owner Prisma rehearsal; prior ledger checksums, synthetic records, RLS, ACL and role cleanup preserved'
