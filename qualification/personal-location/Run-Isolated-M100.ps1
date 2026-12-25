param([string]$Repo=(Get-Location).Path)
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Repo).Path
$pg=Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233\pgsql'
$base=Join-Path $env:LOCALAPPDATA ('SCC-GPS-M100-Synthetic-'+[guid]::NewGuid().ToString('N'))
$cluster=Join-Path $base 'cluster';$pw=Join-Path $base 'fixture.key';$log=Join-Path $base 'server.log'
New-Item -ItemType Directory -Path $base|Out-Null
$started=$false
$savedPg=@(Get-ChildItem Env: | Where-Object Name -like 'PG*')
try{
 Get-ChildItem Env: | Where-Object Name -like 'PG*' | ForEach-Object {Remove-Item -LiteralPath "Env:$($_.Name)"}
 $secret=[Guid]::NewGuid().ToString('N');[IO.File]::WriteAllText($pw,$secret)
 & "$pg\bin\initdb.exe" -D $cluster -L "$pg\share" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C "--pwfile=$pw" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'isolated init failed'}
 Remove-Item -LiteralPath $pw
 $tcp=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$tcp.Start();$port=$tcp.LocalEndpoint.Port;$tcp.Stop()
 $proc=Start-Process -FilePath "$pg\bin\pg_ctl.exe" -ArgumentList @('-D',('"' + $cluster + '"'),'-l',('"' + $log + '"'),'-o',('"-h 127.0.0.1 -p '+$port+'"'),'-w','start') -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $base 'ctl.out') -RedirectStandardError (Join-Path $base 'ctl.err')
 if(-not $proc.WaitForExit(45000)){throw 'isolated start timeout'}; & "$pg\bin\pg_isready.exe" -h 127.0.0.1 -p $port -q; if($LASTEXITCODE -ne 0){throw 'isolated start failed'}; $started=$true
 $env:PGPASSWORD=$secret;$env:PGSSLMODE='disable';$env:PGCLIENTENCODING='UTF8'
 $conn=@('-X','-q','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',"$port",'-U','scc')
 & "$pg\bin\psql.exe" @conn -d postgres -c 'CREATE DATABASE scc;';if($LASTEXITCODE -ne 0){throw 'fixture db failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c 'CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;';if($LASTEXITCODE -ne 0){throw 'fixture roles failed'}
 foreach($file in @('prisma/tests/identity-provider-fixture.sql','scripts/a01-auth-provider-boundary.sql')){
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r $file) *> (Join-Path $base 'fixture.log')
 if($LASTEXITCODE -ne 0){Get-Content (Join-Path $base 'fixture.log')|Select-Object -Last 12;throw "fixture failed: $file"}}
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
END $parity$;
'@
 $dirs=Get-ChildItem -LiteralPath (Join-Path $r 'prisma/migrations') -Directory | Where-Object Name -NotMatch '_m45_' | Sort-Object Name
 $n=0;$restricted=$false
 foreach($dir in $dirs){
 $sql=Join-Path $dir.FullName 'migration.sql';if(-not(Test-Path -LiteralPath $sql)){continue}
 if($dir.Name -match '_m46_'){
 & "$pg\bin\psql.exe" @conn -d scc -c $parity *> (Join-Path $base 'parity.log')
 if($LASTEXITCODE -ne 0){Get-Content (Join-Path $base 'parity.log')|Select-Object -Last 12;throw 'role parity failed'}
 $restricted=$true
 }
 $role=if($restricted){@('-c','SET ROLE scc_migration_login;')}else{@()}
 if($dir.Name -match '_m100_'){
 $metadataSql="SELECT oid::text||'|'||proowner::text||'|'||coalesce(proacl::text,'NULL')||'|'||prosecdef::text||'|'||coalesce(proconfig::text,'NULL')||'|'||provolatile::text||'|'||prorettype::text FROM pg_proc WHERE oid='scc.b09_expire_personal_location_points()'::regprocedure;"
 $preMeta=& "$pg\bin\psql.exe" @conn -At -d scc -c $metadataSql
 if($LASTEXITCODE -ne 0 -or -not $preMeta){throw 'M100 pre ACL metadata'}
 $oldBody=& "$pg\bin\psql.exe" @conn -At -d scc -c "SELECT md5(prosrc) FROM pg_proc WHERE oid='scc.b09_expire_personal_location_points()'::regprocedure;"
 if($LASTEXITCODE -ne 0 -or $oldBody -cne '241ebcc3fe889b40146e5269445f816c'){throw 'M100 pre body mismatch'}
 }
 & "$pg\bin\psql.exe" @conn -d scc @role -f $sql *> (Join-Path $base 'migration.log');if($LASTEXITCODE -ne 0){Get-Content (Join-Path $base 'migration.log')|Select-Object -Last 12;throw "migration failed: $($dir.Name)"};$n++
 if($dir.Name -match '_m100_'){
 $postMeta=& "$pg\bin\psql.exe" @conn -At -d scc -c $metadataSql
 if($LASTEXITCODE -ne 0 -or $preMeta -cne $postMeta){throw 'M100 catalog metadata changed'}
 $newBody=& "$pg\bin\psql.exe" @conn -At -d scc -c "SELECT md5(prosrc) FROM pg_proc WHERE oid='scc.b09_expire_personal_location_points()'::regprocedure;"
 if($LASTEXITCODE -ne 0 -or $newBody -cne 'd59c98e99d1df84514d90fe61cd1ae77'){throw 'M100 post body mismatch'}
 'M100 EXACT BODY OLD/NEW MATCH'
 'M100 CATALOG OWNER ACL OID SECURITY CONFIG SIGNATURE UNCHANGED'
 }
 }
 if($dirs[-1].Name -ne '20261225_zz_m100_gps_cleanup_batch_capacity'){throw 'M100 not the last migration'}
 if($n -ne 106){throw "M100 migration count $n"}
 "SYNTHETIC_MIGRATIONS_APPLIED=$n"
 foreach($file in @('m90-edge-batch.test.sql','m90-edge-batch-scopes.test.sql','m90-edge-history.test.sql','m91-gps-mileage-estimate.test.sql','m97-gps-gap-distance.test.sql','m97-cross-gap-floor.test.sql','m98-endpoint-continuity.test.sql')) {
  & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r "qualification/personal-location/$file");if($LASTEXITCODE -ne 0){throw "closed gate regression failed: $file"}
 }
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m99-gps-capture-day-retention.test.sql');if($LASTEXITCODE -ne 0){throw 'M99 fixture failed'}
 "SCC_M99_ISOLATED_RAW_CAPTURE_DAYS_PASS"
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m100-gps-cleanup-capacity.test.sql');if($LASTEXITCODE -ne 0){throw 'M100 fixture failed'}
 "SCC_M100_ISOLATED_CLEANUP_CAPACITY_PASS"
}finally{
 if($started){& "$pg\bin\pg_ctl.exe" -D $cluster -m fast -w stop | Out-Null}
 Get-ChildItem Env: | Where-Object Name -like 'PG*' | ForEach-Object {Remove-Item -LiteralPath "Env:$($_.Name)"}
 foreach($item in $savedPg){Set-Item -Path "Env:$($item.Name)" -Value $item.Value}
}