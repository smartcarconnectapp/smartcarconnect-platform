#!/usr/bin/env bash
# Existing isolated CI PostgreSQL only; no hosted migration, role grant or secret.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test "${MIGRATION_DATABASE_URL:-}" = 'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public'
test "${SCC_ISOLATED_EXPENSE_URL:-}" = 'postgresql://scc_app_login:isolated-a04-driver@127.0.0.1:5432/scc'
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc "$@"; }
# Mirror actual DEV ownership for the involved existing objects, only in this disposable database.
psql_ci <<'SQL'
DO $fixture$ BEGIN
 IF current_database()<>'scc' OR current_user<>'scc' OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb)) THEN RAISE EXCEPTION 'not disposable restricted-owner fixture'; END IF;
END $fixture$;
ALTER TABLE scc."SupportCase" OWNER TO scc_migration_login;
ALTER TABLE scc."SupportAccessGrant" OWNER TO scc_migration_login;
ALTER TABLE scc."InsuranceCommercePartner" OWNER TO scc_migration_login;
ALTER TABLE scc."PlatformRole" OWNER TO scc_migration_login;
ALTER TABLE scc."PlatformRoleAssignment" OWNER TO scc_migration_login;
ALTER FUNCTION scc.a09_operator_role(uuid) OWNER TO scc_migration_login;
SQL
# M30B functions were installed by the canonical Prisma replay. Mirror their
# actual restricted ownership in this fresh-database fixture; the separate
# populated upgrade rehearsal verifies creation under the restricted owner.
psql_ci <<'SQL'
ALTER FUNCTION scc.platform_partner_overview(uuid,uuid) OWNER TO scc_migration_login;
ALTER FUNCTION scc.platform_support_case(uuid,uuid,boolean,jsonb) OWNER TO scc_migration_login;
SQL
node apps/api/tests/pa03-driver-integration.mjs
echo 'PASS PA03 canonical migration native and actual HTTP/PG qualification (not live migration)'
