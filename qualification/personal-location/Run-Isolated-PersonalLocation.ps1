param([switch]$RestrictedUpgrade)


$ErrorActionPreference='Stop'
$root=(Get-Location).Path
if($env:SCC_B01_PG_HOME){$pg=(Resolve-Path -LiteralPath $env:SCC_B01_PG_HOME).Path}else{$pg=Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233\pgsql'}
$base=Join-Path $env:LOCALAPPDATA ('SCC-B02-Native-'+[Guid]::NewGuid().ToString('N'))
New-Item -Path $base -ItemType Directory | Out-Null
$cluster=Join-Path $base 'cluster'; $log=Join-Path $base 'postgres.log'
$pgEnv=@(Get-ChildItem Env: | Where-Object Name -like 'PG*')
$pw=Join-Path $base 'fixture.key'
$started=$false
try {
 foreach($e in $pgEnv){Remove-Item "Env:$($e.Name)"}
 $secret=[Guid]::NewGuid().ToString('N')
 [IO.File]::WriteAllText($pw,$secret)
 & "$pg\bin\initdb.exe" -D $cluster -L "$pg\share" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C "--pwfile=$pw" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'isolated init failed'}
 Remove-Item -LiteralPath $pw
 $socket=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
 $socket.Start();$port=$socket.LocalEndpoint.Port;$socket.Stop()
 $pc=Start-Process -FilePath "$pg\bin\pg_ctl.exe" -ArgumentList @('-D',('"'+$cluster+'"'),'-l',('"'+$log+'"'),'-o',('"-h 127.0.0.1 -p '+$port+'"'),'-w','start') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $base 'ctl.out') -RedirectStandardError (Join-Path $base 'ctl.err') -PassThru
 if(-not $pc.WaitForExit(45000)){throw 'pg_ctl wait timed out'}
 & "$pg\bin\pg_ctl.exe" -D $cluster status | Out-Null
 if($LASTEXITCODE -ne 0){Get-Content -LiteralPath (Join-Path $base 'ctl.err');throw 'isolated start failed'}
 $started=$true
 $env:PGPASSWORD=$secret
 $env:PGSSLMODE='disable'
 $conn=@('-X','-q','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',"$port",'-U','scc')
 & "$pg\bin\psql.exe" @conn -d postgres -c "CREATE DATABASE scc;"
 if($LASTEXITCODE -ne 0){throw 'fixture db failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c "CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;"
 if($LASTEXITCODE -ne 0){throw 'fixture roles failed'}
 foreach($file in 'prisma/tests/identity-provider-fixture.sql','scripts/a01-auth-provider-boundary.sql') {
   & "$pg\bin\psql.exe" @conn -d scc -f $file
   if($LASTEXITCODE -ne 0){throw "fixture failed: $file"}
 }
 $env:MIGRATION_DATABASE_URL="postgresql://scc:${secret}@127.0.0.1:$port/scc?schema=scc_migration"
 $candidateName='20261218_zzzzzzzz_m43_b01_protected_android_writer'
 $m42=Join-Path $root 'prisma/migrations/20261218_zzzzzzz_m42_b00_telemetry_foundation/migration.sql'
 if((Get-FileHash -LiteralPath $m42 -Algorithm SHA256).Hash.ToLowerInvariant() -ne 'a5566ce98988eb04de5f71aa394e72fac447b63fdbcda8773ace0a90fea48160'){throw 'M42 checksum changed'}
 if($RestrictedUpgrade){
   $baseline=Join-Path $base 'baseline'
   New-Item -ItemType Directory $baseline | Out-Null
   Get-ChildItem -LiteralPath 'prisma/migrations' | Where-Object Name -ne $candidateName | Copy-Item -Destination $baseline -Recurse
   $baselineJson=$baseline | ConvertTo-Json -Compress
   $schemaJson=(Join-Path $root 'prisma/schema.prisma') | ConvertTo-Json -Compress
   $cfg=Join-Path $base 'prisma.config.mjs'
   [IO.File]::WriteAllText($cfg,"export default {schema:$schemaJson,migrations:{path:$baselineJson},datasource:{url:process.env.MIGRATION_DATABASE_URL}};")
   & npx.cmd --no-install prisma migrate deploy --config $cfg | Select-Object -Last 5
 }else{
   & npx.cmd --no-install prisma migrate deploy | Select-Object -Last 8
 }
 if($LASTEXITCODE -ne 0){throw 'migration replay failed'}
 $parity=@'
ALTER SCHEMA scc OWNER TO scc_migration_login;
DO $parity$ DECLARE q record; BEGIN
 FOR q IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' LOOP
  EXECUTE format('ALTER TABLE scc.%I OWNER TO scc_migration_login',q.relname);
 END LOOP;
 FOR q IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname='scc' AND t.typtype='e' LOOP
  EXECUTE format('ALTER TYPE scc.%I OWNER TO scc_migration_login',q.typname);
 END LOOP;
 FOR q IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='scc' AND p.prokind='f' LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO scc_migration_login',q.signature);
 END LOOP;
 IF NOT has_function_privilege('scc_app_login','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','scc.a11_saved_products(uuid,uuid,jsonb)','EXECUTE') THEN
  RAISE EXCEPTION 'private RPC privileges changed';
 END IF;
END $parity$;
'@
 & "$pg\bin\psql.exe" @conn -d scc -c $parity
 if($LASTEXITCODE -ne 0){throw 'DEV-like restricted owner setup failed'}
 if($RestrictedUpgrade){
   $count=& "$pg\bin\psql.exe" @conn -At -d scc -c 'SELECT COUNT(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL'
   if($LASTEXITCODE -ne 0 -or $count -ne '49'){throw 'B00 baseline ledger is not 49'}
   $restricted=[Guid]::NewGuid().ToString('N')
   & "$pg\bin\psql.exe" @conn -d scc -c "ALTER SCHEMA scc_migration OWNER TO scc_migration_login; ALTER TABLE scc_migration._prisma_migrations OWNER TO scc_migration_login; ALTER ROLE scc_migration_login WITH LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS PASSWORD '$restricted';"
   if($LASTEXITCODE -ne 0){throw 'isolated restricted setup failed'}
   $env:MIGRATION_DATABASE_URL="postgresql://scc_migration_login:${restricted}@127.0.0.1:$port/scc?schema=scc_migration"
   & npx.cmd --no-install prisma migrate deploy | Select-Object -Last 8
   if($LASTEXITCODE -ne 0){throw 'restricted migration upgrade failed'}
   & "$pg\bin\psql.exe" @conn -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;'
   if($LASTEXITCODE -ne 0){throw 'isolated login closure failed'}
 }
 $audit=@"
SELECT (SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL),
(SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL),
(SELECT count(*) FROM scc_migration._prisma_migrations WHERE migration_name='20261218_zzzzzzzz_m43_b01_protected_android_writer' AND finished_at IS NOT NULL),
(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON p.pronamespace=n.oid WHERE n.nspname='scc' AND p.proname IN ('b01_android_work','b01_android_enrollment') AND p.prosecdef AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='scc_migration_login') AND p.proconfig @> ARRAY['search_path=pg_catalog'] AND has_function_privilege('scc_app_login',p.oid,'EXECUTE') AND NOT has_function_privilege('anon',p.oid,'EXECUTE') AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE') AND NOT has_function_privilege('service_role',p.oid,'EXECUTE')),
(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON c.relnamespace=n.oid WHERE n.nspname='scc' AND c.relkind='r' AND c.relname IN ('TelemetryHardwareApproval','TelemetrySource','TelemetryObservation','TelemetryCredential','TelemetryBinding','MobileTrackingSession','TrackingPolicyRevision','TrackingWorkWindow','HardwareTrackingWindow') AND c.relrowsecurity),
(SELECT NOT rolcanlogin AND NOT rolsuper AND NOT rolcreaterole AND NOT rolcreatedb AND NOT rolbypassrls FROM pg_roles WHERE rolname='scc_migration_login');
"@
 $proof=& "$pg\bin\psql.exe" @conn -At -d scc -c $audit
 if($LASTEXITCODE -ne 0 -or $proof -notmatch '^50\|0\|1\|2\|9\|t$'){throw "B01 migration/ACL readback mismatch: $proof"}
 Write-Output "PASS B01 ledger/ownership/ACL (restrictedUpgrade=$RestrictedUpgrade): $proof"
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login' -f qualification/b02/visibility-candidate.sql
 if($LASTEXITCODE -ne 0){throw 'B02 read function install failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login' -f qualification/b02/owner-vehicle-location-candidate.sql
 if($LASTEXITCODE -ne 0){throw 'Owner snapshot install failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f qualification/b02/owner-vehicle-location-native.test.sql
 if($LASTEXITCODE -ne 0){throw 'B02 native assertions failed'}
 foreach($file in 'vehicle-drive-admission-candidate.sql','durable-gps-admission-candidate.sql','durable-android-enrollment-candidate.sql','durable-android-renewal-candidate.sql','durable-android-enrollment-routes-candidate.sql','durable-android-revoke-candidate.sql','durable-android-list-candidate.sql','personal-location-candidate.sql') {
   & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login' -f "qualification/personal-location/$file"
   if($LASTEXITCODE -ne 0){throw "Personal candidate install failed: $file"}
 }
 & "$pg\bin\psql.exe" @conn -d scc -f qualification/personal-location/personal-location-native.test.sql
 if($LASTEXITCODE -ne 0){throw 'personal native fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f qualification/personal-location/durable-device-main-schema.test.sql
 if($LASTEXITCODE -ne 0){throw 'durable native fixture failed'}
} finally {
 Remove-Item Env:SCC_B01_ISOLATED_URL -ErrorAction SilentlyContinue
 if($started){& "$pg\bin\pg_ctl.exe" -D $cluster -w -m fast stop; if($LASTEXITCODE -ne 0){throw 'isolated cleanup failed'} }
 Remove-Item -LiteralPath $pw -ErrorAction SilentlyContinue
 if((Resolve-Path -LiteralPath $base).Path -eq $base -and $base.StartsWith((Join-Path $env:LOCALAPPDATA 'SCC-B02-Native-'),[StringComparison]::OrdinalIgnoreCase)){Remove-Item -LiteralPath $base -Recurse -Force}
}