#!/usr/bin/env bash
# Isolated PA02 proof only. No hosted endpoint, repository secret, deployment or live role changes.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test -n "${PG_CONTAINER:-}"
db=scc_pa02_rehearsal
migration=prisma/migrations/20261214_m30_pa02_public_queue
test -f "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  # Restore the cluster fixture role name even on failure; no live endpoint is used.
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c "DO \$restore\$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_pa02_legacy_fixture') THEN ALTER ROLE scc_pa02_legacy_fixture RENAME TO scc_runtime; END IF; END \$restore\$;" >/dev/null
  if test -d "$tmp/20261214_m30_pa02_public_queue"; then mv "$tmp/20261214_m30_pa02_public_queue" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_pa02_rehearsal WITH (FORCE);' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_pa02_rehearsal;'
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
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 29
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_pa02_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261214_m30_pa02_public_queue" "$migration"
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
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>126 THEN RAISE EXCEPTION 'baseline RLS ownership'; END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>29 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M29 baseline ledger'; END IF;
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
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") SELECT '70000000-0000-4000-8000-000000000301',id,'OWNER','ACTIVE',now(),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000301';
SET ROLE scc_app_login;
DO $group$
BEGIN
 IF scc.a11_central_admin('00000000-0000-4000-8000-000000000301','10000000-0000-4000-8000-000000000301','{"action":"comparisonGroupCreate","requestId":"80000000-0000-4000-8000-000000000301","name":"Legacy reviewed grouping","basis":"Fixture specification","variantId":null}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture group'; END IF;
END $group$;
RESET ROLE;
-- The full native suite exercises the legacy-role-present case. Mirror actual DEV here.
ALTER ROLE scc_runtime RENAME TO scc_pa02_legacy_fixture;
DO $absence$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN RAISE EXCEPTION 'legacy role must be absent during M30'; END IF; END $absence$;
ALTER ROLE scc_migration_login LOGIN PASSWORD 'isolated-pa02-rehearsal-only';
SQL
snapshot() {
 psql_local -qAt <<'SQL'
SELECT migration_name||':'||checksum FROM scc_migration._prisma_migrations WHERE migration_name<>'20261214_m30_pa02_public_queue' ORDER BY migration_name;
SELECT md5(coalesce(string_agg(to_jsonb(e)::text,',' ORDER BY e.id),'')) FROM scc."Expense" e;
SELECT md5(coalesce(string_agg(to_jsonb(v)::text,',' ORDER BY v.id),'')) FROM scc."Vehicle" v;
SELECT md5(coalesce(string_agg(to_jsonb(p)::text,',' ORDER BY p.id),'')) FROM scc."SavedProduct" p;
SELECT md5(coalesce(string_agg((to_jsonb(e)-'privatePurchasePriceThb')::text,',' ORDER BY e.id),'')) FROM scc."SavedProductEvent" e;
SELECT md5(coalesce(string_agg((to_jsonb(g)-'centralCategoryId')::text,',' ORDER BY g.id),'')) FROM scc."CommerceComparisonGroup" g;
SELECT md5(coalesce(string_agg(to_jsonb(p)::text,',' ORDER BY p.id),'')) FROM scc."Product" p;
SELECT md5(coalesce(string_agg(to_jsonb(o)::text,',' ORDER BY o.id),'')) FROM scc."Offer" o;
SELECT md5(coalesce(string_agg(to_jsonb(l)::text,',' ORDER BY l.id),'')) FROM scc."AffiliateLink" l;
SQL
}
snapshot > "$tmp/before"
export MIGRATION_DATABASE_URL='postgresql://scc_migration_login:isolated-pa02-rehearsal-only@127.0.0.1:5432/scc_pa02_rehearsal?schema=scc_migration'
npx --no-install prisma migrate deploy
npx --no-install prisma migrate status
snapshot > "$tmp/after"
diff -u "$tmp/before" "$tmp/after"
psql_local <<'SQL'
ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>30 OR NOT EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE migration_name='20261214_m30_pa02_public_queue' AND finished_at IS NOT NULL AND rolled_back_at IS NULL) OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M30 ledger'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>130 THEN RAISE EXCEPTION 'M30 RLS ownership'; END IF;
 IF EXISTS(SELECT 1 FROM scc."SavedProductEvent" WHERE "privatePurchasePriceThb" IS NOT NULL) OR EXISTS(SELECT 1 FROM scc."CommerceComparisonGroup" WHERE "centralCategoryId" IS NOT NULL) THEN RAISE EXCEPTION 'legacy data modified'; END IF;
 IF (SELECT count(*) FROM scc."CommerceListingSubmission")<>0 OR (SELECT count(*) FROM scc."CommerceOwnerPushSubscription")<>0 OR (SELECT count(*) FROM scc."CommerceOwnerPushNotice")<>0 OR (SELECT count(*) FROM scc."CommerceCentralCategory")<>0 THEN RAISE EXCEPTION 'unexpected new data'; END IF;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE') OR NOT has_function_privilege('scc_app_login','scc.a11_central_admin(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a11_pa02_owner_push(uuid,uuid,jsonb)','EXECUTE') OR has_function_privilege('scc_app_login','scc.a11_pa02_public_missing(text,text)','EXECUTE') THEN RAISE EXCEPTION 'M30 function ACL'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner<>'scc_migration_login'::regrole) THEN RAISE EXCEPTION 'M30 function owner'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename='scc_migration_login') THEN RAISE EXCEPTION 'M30 isolated role cleanup'; END IF;
END $verify$;
SET ROLE scc_app_login;
DO $verify$
DECLARE u uuid:='00000000-0000-4000-8000-000000000301';s uuid:='10000000-0000-4000-8000-000000000301'; r jsonb;
BEGIN
 r:=scc.a11_saved_products(u,s,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'url' IS DISTINCT FROM 'https://shopee.co.th/product/123/456' OR r->'items'->0->>'purchaseCount' IS DISTINCT FROM '1' OR r->'items'->0->'privatePurchaseHistory' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'legacy saved item continuity'; END IF;
 r:=scc.a11_central_admin(u,s,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'activationEnabled' IS DISTINCT FROM 'false'::jsonb OR r->'payoutEnabled' IS DISTINCT FROM 'false'::jsonb OR r->'centralCategories' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'safe commerce state'; END IF;
END $verify$;
RESET ROLE;
SQL
git diff --exit-code -- prisma/migrations/
echo 'PASS PA02 isolated M29-to-M30 restricted-owner Prisma rehearsal; legacy role absent, prior checksums, synthetic canonical facts, 130 RLS tables, ACL and role cleanup preserved'
