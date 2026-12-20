param([ValidateSet("Clean","Legacy","Drift")][string]$Baseline="Clean",[switch]$CompanyStatusOnly,[switch]$CompanyFlowOnly,[switch]$GuestFlowOnly)
$ErrorActionPreference='Stop'
if(($CompanyStatusOnly -or $CompanyFlowOnly -or $GuestFlowOnly) -and $Baseline -ne 'Clean'){throw 'Company status fixture requires a clean isolated baseline'}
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
 $m42=Join-Path $root 'prisma/migrations/20261218_zzzzzzz_m42_b00_telemetry_foundation/migration.sql'
 if((Get-FileHash -LiteralPath $m42 -Algorithm SHA256).Hash.ToLowerInvariant() -ne 'a5566ce98988eb04de5f71aa394e72fac447b63fdbcda8773ace0a90fea48160'){throw 'M42 checksum changed'}
 & {
   $baseline=Join-Path $base 'baseline'
   New-Item -ItemType Directory $baseline | Out-Null
   Get-ChildItem -LiteralPath 'prisma/migrations' | Where-Object { $_.Name -ne '20261219_m44_canonical_owner_android_location' } | Copy-Item -Destination $baseline -Recurse
   $baselineJson=$baseline | ConvertTo-Json -Compress
   $schemaJson=(Join-Path $root 'prisma/schema.prisma') | ConvertTo-Json -Compress
   $cfg=Join-Path $base 'prisma.config.mjs'
   [IO.File]::WriteAllText($cfg,"export default {schema:$schemaJson,migrations:{path:$baselineJson},datasource:{url:process.env.MIGRATION_DATABASE_URL}};")
   & npx.cmd --no-install prisma migrate deploy --config $cfg | Select-Object -Last 5

   if($LASTEXITCODE -ne 0){throw 'M43 baseline deployment failed'}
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
 Write-Output "PASS B01 ledger/ownership/ACL: $proof"
 if($Baseline -ne 'Clean'){
   foreach($file in @('vehicle-drive-admission-candidate.sql','durable-gps-admission-candidate.sql','durable-android-enrollment-candidate.sql','durable-android-renewal-candidate.sql','durable-android-enrollment-routes-candidate.sql')){
     & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f "qualification/personal-location/$file"
     if($LASTEXITCODE -ne 0){throw 'legacy overlay fixture failed'}
   }
   & "$pg\bin\psql.exe" @conn -d scc -f 'qualification/personal-location/m44-legacy-rows.test.sql'
   if($LASTEXITCODE -ne 0){throw 'legacy synthetic enrollment fixture failed'}
   $legacyRead=@"
SELECT concat(
 (SELECT count(*) FROM scc."DurableAndroidDevice"),':',
 (SELECT count(*) FROM scc."DurableAndroidEnrollmentChallenge"),':',
 (SELECT encode(sha256(convert_to(string_agg(to_jsonb(d)::text,'|' ORDER BY id),'UTF8')),'hex') FROM scc."DurableAndroidDevice" d),':',
 (SELECT encode(sha256(convert_to(string_agg(to_jsonb(c)::text,'|' ORDER BY id),'UTF8')),'hex') FROM scc."DurableAndroidEnrollmentChallenge" c)
);
"@
   $legacyReadFile=Join-Path $base 'legacy-proof.sql'
   [IO.File]::WriteAllText($legacyReadFile,$legacyRead)
   $legacyBefore=& "$pg\bin\psql.exe" @conn -At -d scc -f $legacyReadFile
   if($LASTEXITCODE -ne 0 -or $legacyBefore -notmatch '^1:1:[a-f0-9]{64}:[a-f0-9]{64}$'){throw 'legacy seed fingerprint missing'}
 }
 if($Baseline -eq 'Drift'){
   $driftFile=Join-Path $base 'drift.sql'
   [IO.File]::WriteAllText($driftFile,'ALTER TABLE scc."DurableAndroidDevice" ADD COLUMN unexpected_test_flag boolean;')
   & "$pg\bin\psql.exe" @conn -d scc -f $driftFile
   if($LASTEXITCODE -ne 0){throw 'drift fixture failed'}
   try {
     $ErrorActionPreference='Continue'
     $rejected=& "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f 'prisma/migrations/20261219_m44_canonical_owner_android_location/migration.sql' 2>&1
     $failed=$LASTEXITCODE -ne 0
   } finally { $ErrorActionPreference='Stop' }
   if(-not $failed -or ($rejected -join "`n") -notmatch 'M44 refused: unknown Android registry schema or grants'){throw ('M44 did not reject unknown overlay: '+($rejected -join "`n"))}
   $checkFile=Join-Path $base 'drift-readback.sql'
   [IO.File]::WriteAllText($checkFile,'SELECT to_regclass(''scc."PersonalLocationShare"'') IS NULL;')
   $post=& "$pg\bin\psql.exe" @conn -At -d scc -f $checkFile
   if($LASTEXITCODE -ne 0 -or $post -ne 't'){throw 'rejected overlay left schema changes'}
   Write-Output 'PASS M44 drift refused; no partial schema changes'
   return
 }
 $ledger=@"
SELECT md5(string_agg(row_to_json(m)::text,E'\n' ORDER BY migration_name))
 FROM scc_migration._prisma_migrations m WHERE migration_name<>'20261219_m44_canonical_owner_android_location';
"@
 $oldLedger=& "$pg\bin\psql.exe" @conn -At -d scc -c $ledger
 if($LASTEXITCODE -ne 0 -or $oldLedger -notmatch '^[a-f0-9]{32}$'){throw 'M44 baseline ledger capture failed'}
 $restricted=[Guid]::NewGuid().ToString('N')
 & "$pg\bin\psql.exe" @conn -d scc -c "ALTER SCHEMA scc_migration OWNER TO scc_migration_login; ALTER TABLE scc_migration._prisma_migrations OWNER TO scc_migration_login; ALTER ROLE scc_migration_login WITH LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS PASSWORD '$restricted';"
 if($LASTEXITCODE -ne 0){throw 'M44 isolated restricted setup failed'}
 $env:MIGRATION_DATABASE_URL="postgresql://scc_migration_login:${restricted}@127.0.0.1:$port/scc?schema=scc_migration"
 & npx.cmd --no-install prisma migrate deploy | Select-Object -Last 9
 if($LASTEXITCODE -ne 0){throw 'M44 restricted migration upgrade failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c 'ALTER ROLE scc_migration_login NOLOGIN PASSWORD NULL;'
 if($LASTEXITCODE -ne 0){throw 'M44 restricted login closure failed'}
 $newLedger=& "$pg\bin\psql.exe" @conn -At -d scc -c $ledger
 if($LASTEXITCODE -ne 0 -or $oldLedger -cne $newLedger){throw 'M44 modified historical ledger entries'}
 $count=& "$pg\bin\psql.exe" @conn -At -d scc -c 'SELECT count(*) FROM scc_migration._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL'
 if($LASTEXITCODE -ne 0 -or $count -ne '51'){throw 'M44 expected 51 applied migrations'}
 if($Baseline -eq 'Legacy'){
   $legacyAfter=& "$pg\bin\psql.exe" @conn -At -d scc -f $legacyReadFile
   if($LASTEXITCODE -ne 0 -or $legacyAfter -cne $legacyBefore){throw 'existing Android enrollment changed'}
   Write-Output 'PASS M44 exact legacy overlay adopted; existing device and consumed challenge unchanged'
 }
 Write-Output 'PASS M44 restricted upgrade: 50 -> 51; historical ledger unchanged; restricted login closed'
 if($GuestFlowOnly){
  foreach($path in @('qualification/b09/personal-drive-invitation-candidate.sql','qualification/personal-location/personal-guest-location-candidate.sql','qualification/personal-location/personal-guest-enrollment-candidate.sql','qualification/personal-location/personal-guest-compatible-owner-candidate.sql')){
   & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f $path
   if($LASTEXITCODE -ne 0){throw "isolated guest SQL failed: $path"}
  }
  & "$pg\bin\psql.exe" @conn -d scc -f qualification/personal-location/personal-guest-location-flow.test.sql
  if($LASTEXITCODE -ne 0){throw 'isolated guest location proof failed'}
  return
 }
 if($CompanyStatusOnly -or $CompanyFlowOnly){
  $paths=@('company-phone-location-candidate.sql','company-driver-location-web-candidate.sql')
  if($CompanyFlowOnly){$paths+=@('company-phone-location-route-candidate.sql','company-owner-location-candidate.sql','company-driver-enrollment-candidate.sql')}
  foreach($path in $paths) {
   & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f ("qualification/personal-location/"+$path)
   if($LASTEXITCODE -ne 0){throw "isolated company SQL failed: $path"}
  }
  $test=if($CompanyFlowOnly){'company-location-flow.test.sql'}else{'company-driver-location-web.test.sql'}
  & "$pg\bin\psql.exe" @conn -d scc -f ("qualification/personal-location/"+$test)
  if($LASTEXITCODE -ne 0){throw 'isolated company driver proof failed'}
   return
 }
 & "$pg\bin\psql.exe" @conn -d scc -f qualification/b02/owner-vehicle-location-native.test.sql
 if($LASTEXITCODE -ne 0){throw 'B02 native assertions failed'}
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