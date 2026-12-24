param([string]$Repo=(Get-Location).Path)
$ErrorActionPreference='Stop'
$r=(Resolve-Path -LiteralPath $Repo).Path
$pg=Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233\pgsql'
$base=Join-Path $env:LOCALAPPDATA ('SCC-GPS-M96-Synthetic-'+[guid]::NewGuid().ToString('N'))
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
 & "$pg\bin\psql.exe" @conn -d scc @role -f $sql *> (Join-Path $base 'migration.log');if($LASTEXITCODE -ne 0){Get-Content (Join-Path $base 'migration.log')|Select-Object -Last 12;throw "migration failed: $($dir.Name)"};$n++
 }
 "SYNTHETIC_MIGRATIONS_APPLIED=$n"
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m90-edge-batch.test.sql');if($LASTEXITCODE -ne 0){throw 'M90 fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m90-edge-batch-scopes.test.sql');if($LASTEXITCODE -ne 0){throw 'M90 scope fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m90-edge-history.test.sql');if($LASTEXITCODE -ne 0){throw 'M90 history fixture failed'}
 foreach($f in 'm90-edge-runtime-grants.sql','m90-edge-runtime-revoke.sql'){
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f (Join-Path $r "qualification/personal-location/$f");if($LASTEXITCODE -ne 0){throw "isolated runtime ACL rehearsal failed: $f"}
 }
 "SCC_M90_ISOLATED_ALL_SCOPES_HISTORY_ACL_PASS"
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m56-per-service-cycle.test.sql');if($LASTEXITCODE -ne 0){throw 'M56 fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m91-gps-mileage-estimate.test.sql');if($LASTEXITCODE -ne 0){throw 'M91 fixture failed'}
 foreach($f in 'm91-gps-mileage-runtime-grants.sql','m91-gps-mileage-company.test.sql','m91-gps-mileage-runtime-revoke.sql'){
 $role=if($f -like '*runtime*'){@('-c','SET ROLE scc_migration_login;')}else{@()}
 & "$pg\bin\psql.exe" @conn -d scc @role -f (Join-Path $r "qualification/personal-location/$f");if($LASTEXITCODE -ne 0){throw "isolated M91 runtime rehearsal failed: $f"}
 }
 "SCC_M91_ISOLATED_MILEAGE_AND_SERVICE_PASS"
 foreach($f in 'm92-current-odometer-runtime-grants.sql','m92-current-odometer.test.sql','m92-current-odometer-company.test.sql'){
 $role=if($f -like '*runtime*'){@('-c','SET ROLE scc_migration_login;')}else{@()}
 & "$pg\bin\psql.exe" @conn -d scc @role -f (Join-Path $r "qualification/personal-location/$f");if($LASTEXITCODE -ne 0){throw "isolated M92 failed: $f"}
 }
 "SCC_M92_ISOLATED_CURRENT_POLICY_PASS"
 foreach($f in 'm93-speed-runtime-grants.sql','m93-speed-alerts.test.sql','m93-speed-company.test.sql'){
 $role=if($f -like '*runtime*'){@('-c','SET ROLE scc_migration_login;')}else{@()}
 & "$pg\bin\psql.exe" @conn -d scc @role -f (Join-Path $r "qualification/personal-location/$f");if($LASTEXITCODE -ne 0){throw "isolated M93 failed: $f"}
 }
 "SCC_M93_ISOLATED_SPEED_ALERTS_PASS"
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f (Join-Path $r 'qualification/personal-location/m94-mission-runtime-grants.sql');if($LASTEXITCODE -ne 0){throw 'M94 grant failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m94-mission-stops.test.sql');if($LASTEXITCODE -ne 0){throw 'M94 fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m94-mission-company.test.sql');if($LASTEXITCODE -ne 0){throw 'M94 company fixture failed'}
 "SCC_M94_ISOLATED_MISSION_STOPS_PASS"
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m95-routine-route.test.sql');if($LASTEXITCODE -ne 0){throw 'M95 route fixture failed'}

 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m95-routine-company.test.sql');if($LASTEXITCODE -ne 0){throw 'M95 company fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m95-routine-guest.test.sql');if($LASTEXITCODE -ne 0){throw 'M95 guest fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f (Join-Path $r 'qualification/personal-location/m95-routine-runtime-grants.sql');if($LASTEXITCODE -ne 0){throw 'M95 runtime grants failed'}
 "SCC_M95_RUNTIME_GRANTS_REHEARSAL_PASS"
 & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $r 'qualification/personal-location/m96-company-route-copy.test.sql');if($LASTEXITCODE -ne 0){throw 'M96 copy fixture failed'}
 & "$pg\bin\psql.exe" @conn -d scc -c 'SET ROLE scc_migration_login;' -f (Join-Path $r 'qualification/personal-location/m96-company-route-runtime-grants.sql');if($LASTEXITCODE -ne 0){throw 'M96 grants failed'}
 $aclSql="SELECT has_function_privilege('scc_app_login','scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb)','EXECUTE') AND NOT EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role']) role_name WHERE has_function_privilege(role_name,'scc.gps_routine_company_copy_v1(uuid,uuid,uuid,uuid,uuid,text,jsonb)','EXECUTE'));"
 $m96Acl=& "$pg\bin\psql.exe" @conn -d scc -At -c $aclSql
 if($LASTEXITCODE -ne 0 -or $m96Acl -ne 't'){throw 'M96 runtime ACL readback failed'}
 "SCC_M96_RUNTIME_GRANTS_REHEARSAL_PASS"
}finally{
 if($started){& "$pg\bin\pg_ctl.exe" -D $cluster -m fast -w stop | Out-Null}
 Get-ChildItem Env: | Where-Object Name -like 'PG*' | ForEach-Object {Remove-Item -LiteralPath "Env:$($_.Name)"}
 foreach($item in $savedPg){Set-Item -Path "Env:$($item.Name)" -Value $item.Value}
}
