#!/usr/bin/env bash
# Disposable CI proof only. No hosted URL, secret, external database, deployment, or business effect.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test "${GITHUB_REF:-}" = refs/heads/a17/m29-isolated-rehearsal
test "$(git rev-parse HEAD)" = '5c3d4afc252328cfa1f4bd46448030d78fdd6108'
: "${PG_CONTAINER:?Disposable PostgreSQL container required}"
migration=prisma/migrations/20261214_m29_a17_mixed_use
tmp="$(mktemp -d)"
psql_local() { docker exec -i "$PG_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U scc -d scc "$@"; }
cleanup() {
  if test -d "$tmp/20261214_m29_a17_mixed_use"; then mv "$tmp/20261214_m29_a17_mixed_use" "$migration"; fi
  psql_local -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;' >/dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT
psql_local -c 'CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS; CREATE ROLE scc_runtime NOLOGIN NOBYPASSRLS;'
psql_local < prisma/tests/identity-provider-fixture.sql
psql_local < scripts/a01-auth-provider-boundary.sql
mv "$migration" "$tmp/"
test "$(find prisma/migrations -mindepth 1 -maxdepth 1 -type d | wc -l)" = 28
MIGRATION_DATABASE_URL='postgresql://scc:isolated-ci-only@127.0.0.1:5432/scc?schema=scc_migration' npx --no-install prisma migrate deploy
mv "$tmp/20261214_m29_a17_mixed_use" "$migration"
psql_local <<'SQL'
ALTER SCHEMA scc OWNER TO scc_migration_login;
ALTER SCHEMA scc_migration OWNER TO scc_migration_login;
ALTER TABLE scc_migration._prisma_migrations OWNER TO scc_migration_login;
DO $parity$
DECLARE q record;
BEGIN
 FOR q IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',q.relname); END LOOP;
 FOR q IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' LOOP EXECUTE format('ALTER TYPE scc.%I OWNER TO scc_migration_login',q.typname); END LOOP;
 FOR q IN SELECT p.oid::regprocedure signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f' LOOP EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',q.signature); END LOOP;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>125 OR (SELECT count(*) FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' AND t.typowner='scc_migration_login'::regrole)<>57 THEN RAISE EXCEPTION 'M28 ownership parity'; END IF;
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>59 THEN RAISE EXCEPTION 'M28 function ownership parity';END IF;
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>28 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M28 migration ledger'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication)) THEN RAISE EXCEPTION 'unexpected restricted owner privileges';END IF;
END $parity$;
INSERT INTO auth.users(id) VALUES('00000000-0000-4000-8000-000000000391'),('00000000-0000-4000-8000-000000000392');
INSERT INTO auth.sessions(id,user_id) VALUES('10000000-0000-4000-8000-000000000391','00000000-0000-4000-8000-000000000391'),('10000000-0000-4000-8000-000000000392','00000000-0000-4000-8000-000000000392');
SET ROLE scc_app_login;
DO $seed$
DECLARE a uuid:='00000000-0000-4000-8000-000000000391'; sa uuid:='10000000-0000-4000-8000-000000000391'; v uuid:='30000000-0000-4000-8000-000000000391'; at_text text:=to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
BEGIN
 IF scc.identity_admit(a,sa)->>'status' IS DISTINCT FROM 'active' OR scc.personal_garage(a,sa,'create',v,'{"nickname":"M29 private continuity fixture"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 identity/vehicle seed';END IF;
 IF scc.personal_usage(a,sa,v,jsonb_build_object('action','fuel','requestId','60000000-0000-4000-8000-000000000391','occurredAt',at_text,'odometerKm','1234','amount','100'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 fuel seed';END IF;
 IF scc.personal_services(a,sa,v,jsonb_build_object('action','record','requestId','70000000-0000-4000-8000-000000000391','performedAt',at_text,'workType','Existing service fixture','payments',jsonb_build_array(jsonb_build_object('id','71000000-0000-4000-8000-000000000391','mode','new','amount','25.50','category','MAINTENANCE','paidAt',at_text))))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 service seed';END IF;
 IF scc.a14_pending_capture(a,sa,v,jsonb_build_object('action','reserve','attachmentId','75000000-0000-4000-8000-000000000391','sizeBytes','1024','checksum',repeat('a',64)))->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'M28 evidence reservation seed';END IF;
 -- Preserve a real pre-M29 company-owned assignment and its canonical driver fact.
 DECLARE org uuid:='20000000-0000-4000-8000-000000000391'; car uuid:='30000000-0000-4000-8000-000000000392'; b uuid:='00000000-0000-4000-8000-000000000392'; sb uuid:='10000000-0000-4000-8000-000000000392'; base jsonb; r jsonb; mid uuid;
 BEGIN
 base:=jsonb_build_object('organizationId',org);
 IF scc.a17_fleet(a,sa,base||'{"action":"register","name":"Existing fleet fixture"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,base||jsonb_build_object('action','addVehicle','vehicleId',car,'make','Fixture'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 fleet seed';END IF;
 r:=scc.a17_fleet(a,sa,base||jsonb_build_object('action','invite','recipientCode',scc.identity_admit(b,sb)->>'accountId','invitationId','40000000-0000-4000-8000-000000000391','role','DRIVER'));
 mid:=(r->>'id')::uuid;
 IF mid IS NULL OR scc.a17_fleet(b,sb,base||'{"action":"accept","invitationId":"40000000-0000-4000-8000-000000000391"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a17_fleet(a,sa,base||jsonb_build_object('action','assign','membershipId',mid,'vehicleId',car,'assignmentId','50000000-0000-4000-8000-000000000391'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 assignment seed';END IF;
 IF scc.personal_usage(b,sb,car,jsonb_build_object('action','fuel','requestId','60000000-0000-4000-8000-000000000392','occurredAt',to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'amount','50'))->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 driver fact seed';END IF;
 END;
 IF scc.a11_saved_products(a,sa,'{"action":"categoryCreate","requestId":"c5500000-0000-4000-8000-000000000391","name":"Fixture oil","iconKey":"car"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 category seed'; END IF;
 IF scc.a11_saved_products(a,sa,'{"action":"save","requestId":"c5500000-0000-4000-8000-000000000392","url":"https://shopee.co.th/product/123/456","scope":"UNCLASSIFIED"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 saved-product seed'; END IF;
 IF scc.a11_saved_products(a,sa,'{"action":"edit","id":"c5500000-0000-4000-8000-000000000392","expectedRevision":1,"title":"Fixture oil","category":"Fixture oil","scope":"UNCLASSIFIED"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 category link seed';END IF;
 IF scc.a11_saved_products(a,sa,'{"action":"click","id":"c5500000-0000-4000-8000-000000000392","requestId":"c5500000-0000-4000-8000-000000000393"}')->>'status' IS DISTINCT FROM 'ready' THEN RAISE EXCEPTION 'M28 original-link event seed';END IF;
END $seed$;
RESET ROLE;
SQL
snapshot() {
 psql_local -qAt <<'SQL'
SELECT migration_name||'|'||checksum FROM scc_migration._prisma_migrations WHERE migration_name<>'20261214_m29_a17_mixed_use' AND finished_at IS NOT NULL AND rolled_back_at IS NULL ORDER BY migration_name;
SELECT format('SELECT %L || ''|'' || count(*) || ''|'' || md5(coalesce(string_agg((to_jsonb(t)-%L::text[])::text,'','' ORDER BY (to_jsonb(t)-%L::text[])::text),'''')) FROM scc.%I t;', tablename, omit, omit, tablename)
FROM (SELECT tablename,CASE tablename WHEN 'FleetDriverAssignment' THEN '{fleetUseId,ownedPeriodGarageId}' ELSE '{}' END AS omit FROM pg_tables WHERE schemaname='scc' AND tablename<>'FleetVehicleUse') q ORDER BY tablename
\gexec
SELECT 'auth-users|'||count(*) FROM auth.users;
SELECT 'auth-sessions|'||count(*) FROM auth.sessions;
SQL
}
snapshot > "$tmp/before"
# The only temporary login is inside the disposable localhost service, with a fixture-only password.
psql_local -c "ALTER ROLE scc_migration_login LOGIN PASSWORD 'isolated-m29-rehearsal-only';"
export MIGRATION_DATABASE_URL='postgresql://scc_migration_login:isolated-m29-rehearsal-only@127.0.0.1:5432/scc?schema=scc_migration'
npx --no-install prisma migrate deploy
npx --no-install prisma migrate status
psql_local -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;'
snapshot > "$tmp/after"
diff -u "$tmp/before" "$tmp/after"
psql_local <<'SQL'
DO $verify$
BEGIN
 IF (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL)<>29 OR (SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='20261214_m29_a17_mixed_use' AND finished_at IS NOT NULL AND rolled_back_at IS NULL)<>1 OR EXISTS(SELECT 1 FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL) THEN RAISE EXCEPTION 'M29 ledger';END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relrowsecurity AND c.relowner='scc_migration_login'::regrole)<>126 OR (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner='scc_migration_login'::regrole)<>63 OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.proowner<>'scc_migration_login'::regrole) THEN RAISE EXCEPTION 'M29 restricted ownership';END IF;
 IF EXISTS(SELECT 1 FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE r.rolname IN ('anon','authenticated','service_role','scc_runtime','scc_app_login') AND n.nspname IN ('scc','scc_migration') AND c.relkind='r' AND has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) THEN RAISE EXCEPTION 'unexpected direct application table grants';END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='scc_migration_login' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication)) OR EXISTS(SELECT 1 FROM pg_stat_activity WHERE usename='scc_migration_login') THEN RAISE EXCEPTION 'migration login closure';END IF;
 IF EXISTS(SELECT 1 FROM scc."FleetVehicleUse") OR EXISTS(SELECT 1 FROM scc."FleetDriverAssignment" WHERE "fleetUseId" IS NOT NULL OR "ownedPeriodGarageId" IS DISTINCT FROM "garageId") THEN RAISE EXCEPTION 'M29 existing assignment provenance';END IF;
 IF EXISTS(SELECT 1 FROM scc."ServiceRecord" WHERE id='70000000-0000-4000-8000-000000000391' AND "driverAssignmentId" IS NOT NULL) OR EXISTS(SELECT 1 FROM scc."Attachment" WHERE id='75000000-0000-4000-8000-000000000391' AND "driverAssignmentId" IS NOT NULL) THEN RAISE EXCEPTION 'legacy provenance mutated';END IF;
END $verify$;
SET ROLE scc_app_login;
DO $verify$
DECLARE a uuid:='00000000-0000-4000-8000-000000000391'; sa uuid:='10000000-0000-4000-8000-000000000391'; v uuid:='30000000-0000-4000-8000-000000000391';
BEGIN
 IF scc.personal_expenses(a,sa,v,jsonb_build_object('action','list','period',to_char(clock_timestamp() AT TIME ZONE 'Asia/Bangkok','YYYY-MM'),'scope','vehicle'))->'totals'->0->>'amount' IS DISTINCT FROM '125.50' OR scc.personal_services(a,sa,v,'{"action":"list"}')->>'status' IS DISTINCT FROM 'ready' OR scc.a14_pending_capture(a,sa,v,'{"action":"get","attachmentId":"75000000-0000-4000-8000-000000000391"}')->'capture'->>'state' IS DISTINCT FROM 'RESERVED' THEN RAISE EXCEPTION 'canonical legacy continuity';END IF;
 IF scc.a11_saved_products(a,sa,'{"action":"list"}')->'items'->0->>'categoryId' IS DISTINCT FROM 'c5500000-0000-4000-8000-000000000391' OR scc.a11_saved_products(a,sa,'{"action":"list"}')->'items'->0->>'clickCount' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Commerce category/event continuity'; END IF;
END $verify$;
RESET ROLE;
SQL
psql_local < prisma/tests/commerce-saved-categories.sql
psql_local < prisma/tests/a17-fleet-workspace.sql
bash prisma/tests/a17-storage-isolated.sh
git diff --exit-code -- prisma/migrations/
echo 'PASS A17 exact M28-to-M29 restricted-owner Prisma upgrade, prior ledger and 125 normalized table snapshots, native and representative storage authorization, closed isolated role'
