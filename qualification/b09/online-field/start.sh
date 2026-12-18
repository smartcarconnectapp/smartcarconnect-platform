#!/bin/bash
set -Eeuo pipefail
umask 077
# No inherited URL, external database, data disk or long-lived test records.
unset DATABASE_URL DIRECT_URL MIGRATION_DATABASE_URL SCC_B09_ISOLATED_URL SCC_B01_ISOLATED_URL PGSERVICE PGSERVICEFILE PGPORT PGUSER PGHOST PGHOSTADDR PGPASSFILE PGDATABASE PGPASSWORD
work=$(mktemp -d /tmp/scc-online-field.XXXXXX)
cluster="$work/cluster"
cleanup() {
  if [[ -n ${gateway_pid:-} ]]; then kill "$gateway_pid" 2>/dev/null || true; fi
  pg_ctl -D "$cluster" -w -m fast stop >/dev/null 2>&1 || true
  if [[ "$work" =~ ^/tmp/scc-online-field\.[[:alnum:]]+$ ]]; then rm -rf -- "$work"; fi
}
trap cleanup EXIT
trap 'exit 0' TERM INT
secret=$(node --input-type=module -e "import{randomBytes}from'node:crypto';process.stdout.write(randomBytes(32).toString('hex'))")
printf '%s\n' "$secret" > "$work/password"
initdb -D "$cluster" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C --pwfile="$work/password" >/dev/null
rm -- "$work/password"
pg_ctl -D "$cluster" -w -l "$work/postgres.log" -o '-h 127.0.0.1 -p 5434 -c max_connections=20 -c shared_buffers=24MB -c log_statement=none -c log_min_error_statement=panic -c log_parameter_max_length_on_error=0' start >/dev/null
export PGHOST=127.0.0.1 PGPORT=5434 PGUSER=scc PGPASSWORD="$secret" PGSSLMODE=disable
export SCC_B09_ISOLATED_URL="postgresql://scc:${secret}@127.0.0.1:5434/scc"
export MIGRATION_DATABASE_URL="$SCC_B09_ISOLATED_URL?schema=scc_migration"
export SCC_B09_ONLINE_END="$work/field.stop"
createdb scc
psql -Xqw -v ON_ERROR_STOP=1 -d scc -c 'CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;'
psql -Xqw -v ON_ERROR_STOP=1 -d scc -f prisma/tests/identity-provider-fixture.sql -f scripts/a01-auth-provider-boundary.sql
test "$(sha256sum prisma/migrations/20261218_zzzzzzz_m42_b00_telemetry_foundation/migration.sql | cut -d ' ' -f1)" = a5566ce98988eb04de5f71aa394e72fac447b63fdbcda8773ace0a90fea48160
node node_modules/prisma/build/index.js migrate deploy >/dev/null
psql -Xqw -v ON_ERROR_STOP=1 -d scc -f qualification/b09/online-field/parity.sql
ledger=$(psql -XAtqw -v ON_ERROR_STOP=1 -d scc -c 'SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL;')
test "$ledger" = 50
psql -Xqw -v ON_ERROR_STOP=1 -d scc -c 'SET ROLE scc_migration_login' -f qualification/b02/visibility-candidate.sql -f qualification/b03/history-candidate.sql
node qualification/b09/usb-phone-fixture.mjs --self-test
# Synthetic records are purged before the only public process is started.
psql -Xqw -v ON_ERROR_STOP=1 -d scc -f qualification/b09/online-field/purge.sql
node qualification/b09/online-field/gateway.mjs &
gateway_pid=$!
wait "$gateway_pid"
