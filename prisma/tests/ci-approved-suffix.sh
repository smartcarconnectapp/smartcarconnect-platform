# Isolated GitHub service container only. No provider access.
set -euo pipefail
export LC_ALL=C
test "${GITHUB_ACTIONS:-}" = true
test "${MIGRATION_DATABASE_URL:-}" = 'postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=public'
test -n "${PG_CONTAINER:-}"
psql_ci() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc "$@"; }
# M45 is a separate, not activated feature. Preserve its file, not its runtime effects.
test "$(psql_ci -At -c "SELECT count(*) FROM public._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL")" = 49
psql_ci < prisma/migrations/20261218_zzzzzzzz_m43_b01_protected_android_writer/migration.sql
psql_ci < prisma/migrations/20261219_m44_canonical_owner_android_location/migration.sql
test -f prisma/migrations/20261220_m45_a07_in_app_notifications/migration.sql
# Same ownership parity as qualification/personal-location/Run-Isolated-M102.ps1.
psql_ci < prisma/tests/ci-restricted-owner.sql
applied=51
for dir in prisma/migrations/*/; do
  [[ "$dir" > "prisma/migrations/20261220_m45_a07_in_app_notifications/" ]] || continue
  test -f "$dir/migration.sql"
  echo "Restricted replay: $dir"
  psql_ci -c 'SET ROLE scc_migration_login' -f - < "$dir/migration.sql"
  applied=$((applied+1))
done
test "$applied" = 108
test "$(psql_ci -At -c "SELECT count(*) FROM pg_tables WHERE schemaname='scc' AND rowsecurity")" = 214
test "$(psql_ci -At -c "SELECT count(*) FROM pg_tables WHERE schemaname='scc' AND NOT rowsecurity")" = 0
docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -U scc -d scc < qualification/personal-location/m102-account-rights-review.test.sql
git diff --exit-code -- package-lock.json prisma/migrations/
