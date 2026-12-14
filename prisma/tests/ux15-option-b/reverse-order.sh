#!/usr/bin/env bash
# UX15 Option B evaluation ONLY: disposable GitHub Actions PostgreSQL. Never publish or use live credentials.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test -n "${PG_CONTAINER:-}"
db=scc_pa03_m30b_rehearsal
reference_db=scc_ux15_forward_reference
migration=prisma/migrations/20261214_m30b_pa03_partner_support
test ! -e "$migration"
fixture=prisma/tests/ux15-option-b/m30b.fixture.sql
test "$(git hash-object "$fixture")" = e166ae2f0a1328ded6b96a22cadf3eeb63575754
mkdir "$migration"
cp "$fixture" "$migration/migration.sql"
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$db" "$@"; }
cleanup() {
  # Restore the cluster fixture role name even on failure; no live endpoint is used.
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c "DO \$restore\$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_pa03_legacy_fixture') THEN ALTER ROLE scc_pa03_legacy_fixture RENAME TO scc_runtime; END IF; END \$restore\$;" >/dev/null
  if test -d "$tmp/20261214_m30b_pa03_partner_support"; then mv "$tmp/20261214_m30b_pa03_partner_support" "$migration"; fi
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_pa03_m30b_rehearsal WITH (FORCE);' >/dev/null
  docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'DROP DATABASE IF EXISTS scc_ux15_forward_reference WITH (FORCE);' >/dev/null
  rm -f "$migration/migration.sql"
  rmdir "$migration"
  rm -rf "$tmp"
}
trap cleanup EXIT
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_pa03_m30b_rehearsal;'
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
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 33
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_pa03_m30b_rehearsal?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261214_m30b_pa03_partner_support" "$migration"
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
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>33 OR (SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name IN ('20261214_m30a_pa02_automatic_intake','20261214_m31_ux02_activity_recording','20261214_m32_ux04_saved_link_replacement') AND finished_at IS NOT NULL AND rolled_back_at IS NULL)<>3 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'UX15 baseline ledger'; END IF;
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
 IF scc.personal_expenses(u,s,v,'{"action":"record","period":"2025","scope":"vehicle","requestId":"40000000-0000-4000-8000-000000000301","occurredAt":"2025-01-01T00:00:00Z","amount":"125.50","category":"CAR_WASH","odometerKm":"1000"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture expense'; END IF;
 IF scc.a11_saved_products(u,s,'{"action":"save","requestId":"50000000-0000-4000-8000-000000000301","url":"https://shopee.co.th/product/123/456","scope":"UNCLASSIFIED"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture saved product'; END IF;
 IF scc.a11_saved_products(u,s,'{"action":"confirmPurchase","id":"50000000-0000-4000-8000-000000000301","requestId":"60000000-0000-4000-8000-000000000301","privatePurchasePriceThb":"250.50"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture purchase confirmation'; END IF;
END $fixture$;
RESET ROLE;
DO $linked$ BEGIN IF (SELECT count(*) FROM scc."Expense" e JOIN scc."OdometerRecord" o ON o.id=e."odometerRecordId" AND o."vehicleId"=e."vehicleId" AND o."periodId"=e."periodId" WHERE e.id='40000000-0000-4000-8000-000000000301' AND o."valueKm"=1000)<>1 THEN RAISE EXCEPTION 'populated UX activity observation'; END IF; END $linked$;
INSERT INTO scc."PlatformOperator"(id,"userId","authorityKind",status,"activatedAt","updatedAt") SELECT '70000000-0000-4000-8000-000000000301',id,'OWNER','ACTIVE',date_trunc('milliseconds',now()),now() FROM scc."AppUser" WHERE "authSubject"='00000000-0000-4000-8000-000000000301';
SET ROLE scc_app_login;
DO $group$
BEGIN
 IF scc.a11_central_admin('00000000-0000-4000-8000-000000000301','10000000-0000-4000-8000-000000000301','{"action":"comparisonGroupCreate","requestId":"80000000-0000-4000-8000-000000000301","name":"Legacy reviewed grouping","basis":"Fixture specification","variantId":null}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'fixture group'; END IF;
END $group$;
RESET ROLE;
-- The full native suite exercises the legacy-role-present case. Mirror actual DEV here.
ALTER ROLE scc_runtime RENAME TO scc_pa03_legacy_fixture;
DO $absence$ BEGIN IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='scc_runtime') THEN RAISE EXCEPTION 'legacy role must be absent during M30B'; END IF; END $absence$;
ALTER ROLE scc_migration_login LOGIN PASSWORD 'isolated-pa03-rehearsal-only';
SQL
snapshot() {
 psql_local -qAt <<'SQL'
SELECT migration_name||':'||checksum FROM scc_migration._prisma_migrations WHERE migration_name<>'20261214_m30b_pa03_partner_support' ORDER BY migration_name;
SELECT format('SELECT %L || '':'' || count(*) || '':'' || md5(coalesce(string_agg(to_jsonb(t)::text,'','' ORDER BY to_jsonb(t)::text),'''')) FROM scc.%I t;',tablename,tablename)
 FROM pg_tables WHERE schemaname='scc' ORDER BY tablename
\gexec
SQL
}
snapshot > "$tmp/before"
export MIGRATION_DATABASE_URL='postgresql://scc_migration_login:isolated-pa03-rehearsal-only@127.0.0.1:5432/scc_pa03_m30b_rehearsal?schema=scc_migration'
npx --no-install prisma migrate deploy
npx --no-install prisma migrate status
npx --no-install prisma migrate deploy
snapshot > "$tmp/after"
diff -u "$tmp/before" "$tmp/after"
psql_local <<'SQL'
ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;
DO $verify$
DECLARE f record; role_name text;
BEGIN
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>34 OR NOT EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE migration_name='20261214_m30b_pa03_partner_support' AND finished_at IS NOT NULL AND rolled_back_at IS NULL) OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M30B ledger'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>130 THEN RAISE EXCEPTION 'M30B RLS ownership'; END IF;
 FOR f IN SELECT oid,proowner,prosecdef,proconfig,proacl FROM pg_proc WHERE oid IN ('scc.platform_partner_overview(uuid,uuid)'::regprocedure,'scc.platform_support_case(uuid,uuid,boolean,jsonb)'::regprocedure) LOOP
  IF f.proowner<>'scc_migration_login'::regrole OR NOT f.prosecdef OR NOT ('search_path=pg_catalog'=ANY(f.proconfig)) OR NOT has_function_privilege('scc_app_login',f.oid,'EXECUTE') THEN RAISE EXCEPTION 'M30B owner/definer/app ACL'; END IF;
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_function_privilege(role_name,f.oid,'EXECUTE') THEN RAISE EXCEPTION 'M30B unauthorized function ACL'; END IF;
  END LOOP;
  IF EXISTS(SELECT 1 FROM aclexplode(coalesce(f.proacl,acldefault('f',f.proowner))) a WHERE a.grantee=0 AND a.privilege_type='EXECUTE') THEN RAISE EXCEPTION 'M30B public ACL'; END IF;
 END LOOP;
 IF has_table_privilege('scc_app_login','scc."SupportCase"','SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('scc_app_login','scc."SupportAccessGrant"','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'M30B direct table access'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename='scc_migration_login') THEN RAISE EXCEPTION 'M30B isolated role cleanup'; END IF;
END $verify$;
SET ROLE scc_app_login;
DO $verify$
DECLARE u uuid:='00000000-0000-4000-8000-000000000301';s uuid:='10000000-0000-4000-8000-000000000301'; r jsonb;
BEGIN
 r:=scc.a11_saved_products(u,s,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR jsonb_array_length(r->'items')<>1 OR r->'items'->0->>'url' IS DISTINCT FROM 'https://shopee.co.th/product/123/456' OR r->'items'->0->>'purchaseCount' IS DISTINCT FROM '1' OR (r->'items'->0->'privatePurchaseHistory'->0->>'amountThb')::numeric IS DISTINCT FROM 250.50 OR r->'autoIntakeEnabled' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'saved item continuity'; END IF;
 r:=scc.a11_central_admin(u,s,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'activationEnabled' IS DISTINCT FROM 'false'::jsonb OR r->'payoutEnabled' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'safe commerce state'; END IF;
 r:=scc.platform_partner_overview(u,s);
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'membersWithOpenSupport' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'PA03 owner overview'; END IF;
 r:=scc.platform_support_case(u,s,false,'{"action":"list"}');
 IF r->>'status' IS DISTINCT FROM 'ready' OR r->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'PA03 member list'; END IF;
 r:=scc.platform_support_case(u,s,false,'{"action":"create","requestId":"90000000-0000-4000-8000-000000000301","category":"ACCOUNT","subject":"Synthetic rehearsal","consent":false}');
 IF r->>'status' IS DISTINCT FROM 'invalid' THEN RAISE EXCEPTION 'PA03 consent denial'; END IF;
END $verify$;
RESET ROLE;
SQL
git diff --exit-code -- prisma/migrations/
echo 'PASS Option B populated 33-to-34 native Prisma proof; prior checksums, existing rows including UX observation and price, 130 RLS, PA03 ACL and cleanup preserved'
# Compare structural catalog against a fresh canonical-order replay with the same SQL.
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'ALTER ROLE scc_pa03_legacy_fixture RENAME TO scc_runtime;'
docker exec "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc -c 'CREATE DATABASE scc_ux15_forward_reference;'
psql_ref() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d "$reference_db" "$@"; }
psql_ref <<'SQL'
CREATE SCHEMA scc_migration;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY,banned_until timestamptz,deleted_at timestamptz,is_anonymous boolean NOT NULL DEFAULT false);
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),not_after timestamptz);
ALTER TABLE auth.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE auth.sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA auth FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA auth FROM PUBLIC;
SQL
psql_ref < scripts/a01-auth-provider-boundary.sql
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_ux15_forward_reference?schema=scc_migration' npx --no-install prisma migrate deploy
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc_ux15_forward_reference?schema=scc_migration' npx --no-install prisma migrate status
ledger() { "$1" -qAt -c "SELECT migration_name||':'||checksum FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL ORDER BY migration_name COLLATE \"C\";"; }
ledger psql_local > "$tmp/reverse-ledger"
ledger psql_ref > "$tmp/reference-ledger"
test "$(wc -l < "$tmp/reference-ledger")" = 34
diff -u "$tmp/reverse-ledger" "$tmp/reference-ledger"
# Catalog projection is ordered by stable object identities, not OIDs or migration timestamps.
catalog() {
 "$1" -qAt <<'SQL'
SELECT jsonb_build_array('table',c.relname,c.relkind,c.relrowsecurity,c.relforcerowsecurity)::text FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind IN ('r','p','v','m','S')
UNION ALL SELECT jsonb_build_array('column',c.relname,a.attnum,a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid))::text FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace LEFT JOIN pg_attrdef d ON d.adrelid=c.oid AND d.adnum=a.attnum WHERE n.nspname='scc' AND c.relkind IN ('r','p','v','m') AND a.attnum>0 AND NOT a.attisdropped
UNION ALL SELECT jsonb_build_array('constraint',c.relname,k.conname,pg_get_constraintdef(k.oid),k.convalidated)::text FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc'
UNION ALL SELECT jsonb_build_array('index',c.relname,pg_get_indexdef(c.oid))::text FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind IN ('i','I')
UNION ALL SELECT jsonb_build_array('function',p.proname,pg_get_function_identity_arguments(p.oid),pg_get_functiondef(p.oid))::text FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f'
UNION ALL SELECT jsonb_build_array('enum',t.typname,e.enumsortorder,e.enumlabel)::text FROM pg_enum e JOIN pg_type t ON t.oid=e.enumtypid JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc'
UNION ALL SELECT jsonb_build_array('policy',tablename,policyname,permissive,roles,cmd,qual,with_check)::text FROM pg_policies WHERE schemaname='scc'
UNION ALL SELECT jsonb_build_array('trigger',c.relname,t.tgname,pg_get_triggerdef(t.oid))::text FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND NOT t.tgisinternal
ORDER BY 1;
SQL
}
catalog psql_local > "$tmp/reverse-catalog"
catalog psql_ref > "$tmp/reference-catalog"
diff -u "$tmp/reverse-catalog" "$tmp/reference-catalog"
echo 'PASS Option B canonical-order and reverse-order 34 migration checksum vector and structural catalog equivalence'
