param([switch]$ScopedPilot,[switch]$CompanyAccess,[switch]$PerServiceCycle,[switch]$RouteWatch,[switch]$RouteWatchPilot,[switch]$RouteWatchPilotGpsCap,[switch]$RouteIncidentEvidence,[switch]$PositionOnlyPilot)
# Run from the repository root. Local loopback only; no hosted access.
# Replays 56 migrations up to M50, intentionally excluding M45.
$ErrorActionPreference='Stop'
if($PositionOnlyPilot){$RouteIncidentEvidence=$true}
if($RouteIncidentEvidence){$RouteWatchPilotGpsCap=$true}
if($RouteWatchPilotGpsCap){$RouteWatchPilot=$true}
if($RouteWatchPilot){$RouteWatch=$true}
$pg=Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233\pgsql'
$base=Join-Path $env:TEMP ('SCC-M51-ExactSchema-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $base | Out-Null
$cluster=Join-Path $base 'cluster'
$pw=Join-Path $base 'test.key'
$previousPg=@(Get-ChildItem Env: | Where-Object Name -like 'PG*')
try{
 foreach($e in $previousPg){Remove-Item -LiteralPath ('Env:'+$e.Name)}
 $secret=[Guid]::NewGuid().ToString('N')
 [IO.File]::WriteAllText($pw,$secret)
 & "$pg\bin\initdb.exe" -D $cluster -L "$pg\share" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C "--pwfile=$pw" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'init failed'}
 Remove-Item -LiteralPath $pw
 $sock=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
 $sock.Start();$port=$sock.LocalEndpoint.Port;$sock.Stop()
 $pc=Start-Process -FilePath "$pg\bin\pg_ctl.exe" -ArgumentList @('-D',('"'+$cluster+'"'),'-l',('"'+(Join-Path $base 'server.log')+'"'),'-o',('"-h 127.0.0.1 -p '+$port+'"'),'-w','start') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $base 'ctl.out') -RedirectStandardError (Join-Path $base 'ctl.err') -PassThru
 if(-not $pc.WaitForExit(45000)){throw 'isolated start timed out'}
 & "$pg\bin\pg_ctl.exe" -D $cluster status | Out-Null
 if($LASTEXITCODE -ne 0){
  foreach($entry in @('ctl.err','server.log')) { $log=Join-Path $base $entry; if(Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 12 } }
  throw 'isolated start failed'
 }
 $env:PGPASSWORD=$secret; $env:PGSSLMODE='disable'; $env:PGCLIENTENCODING='UTF8'
 $conn=@('-X','-q','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',"$port",'-U','scc')
 function Query { & "$pg\bin\psql.exe" @conn -d scc @args; if($LASTEXITCODE -ne 0){throw "SQL failed: $($args[0])"} }
 & "$pg\bin\psql.exe" @conn -d postgres -c 'CREATE DATABASE scc;'
 if($LASTEXITCODE -ne 0){throw 'database creation failed'}
 Query -c 'CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;'
 Query -f 'prisma/tests/identity-provider-fixture.sql'
 Query -f 'scripts/a01-auth-provider-boundary.sql'
 $all=@(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory | Where-Object Name -NotMatch 'm(45|52|53|54|55|56|57|58|59|60|61|62)_' | Sort-Object Name)
 if($all.Count -ne 57){throw 'unexpected exact candidate migration count'}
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
 foreach($m in $all | Where-Object Name -NotMatch '_m(44|46|47|48|49|50|51)_'){
  & "$pg\bin\psql.exe" @conn -d scc -f (Join-Path $m.FullName 'migration.sql') | Out-Null
  if($LASTEXITCODE -ne 0){throw ('baseline failed: '+$m.Name)}
 }
 Query -c $parity
 foreach($m in $all | Where-Object Name -Match '_m(44|46|47|48|49|50)_'){
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m.FullName 'migration.sql')
  Write-Output ('REPLAYED '+$m.Name)
 }
 $beforeFn=@'
CREATE TEMP VIEW stable_shape AS
SELECT 'table|'||c.oid||'|'||to_jsonb(c)::text AS item FROM pg_class c WHERE c.relnamespace='scc'::regnamespace AND c.relkind='r'
UNION ALL SELECT 'constraints|'||c.oid||'|'||pg_get_constraintdef(c.oid) FROM pg_constraint c WHERE c.connamespace='scc'::regnamespace
UNION ALL SELECT 'function|'||p.oid||'|'||coalesce(p.proacl::text,'')||'|'||pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace='scc'::regnamespace AND p.prokind='f';
CREATE TEMP TABLE before_shape AS TABLE stable_shape;
'@
 $afterFn=@'
RESET ROLE;
DO $$ BEGIN
 IF EXISTS (TABLE before_shape EXCEPT TABLE stable_shape) THEN RAISE EXCEPTION 'existing tables, constraints or database routines changed'; END IF;
 IF (SELECT count(*) FROM pg_class c WHERE c.relnamespace='scc'::regnamespace AND relkind='r' AND oid NOT IN (SELECT split_part(item,'|',2)::oid FROM before_shape WHERE item LIKE 'table|%'))<>7 THEN
  RAISE EXCEPTION 'unexpected number of new tables';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_class c CROSS JOIN unnest(ARRAY['anon','authenticated','service_role','scc_app_login']) r
  WHERE c.relnamespace='scc'::regnamespace AND c.relkind='r' AND c.oid NOT IN (SELECT split_part(item,'|',2)::oid FROM before_shape WHERE item LIKE 'table|%')
  AND (NOT c.relrowsecurity OR has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) THEN
  RAISE EXCEPTION 'new private table grants incorrect';
 END IF;
 IF (SELECT array_agg(p.proname::text ORDER BY p.proname::text) FROM pg_proc p WHERE p.pronamespace='scc'::regnamespace
  AND p.oid NOT IN (SELECT split_part(item,'|',2)::oid FROM before_shape WHERE item LIKE 'function|%')
  AND has_function_privilege('scc_app_login',p.oid,'EXECUTE'))
  IS DISTINCT FROM ARRAY['vehicle_accountant_invite','vehicle_handoff_confirm','vehicle_handoff_owner_action','vehicle_handoff_photo_action','vehicle_handoff_queue'] THEN
  RAISE EXCEPTION 'unexpected callable functions';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_proc p CROSS JOIN unnest(ARRAY['anon','authenticated','service_role']) r WHERE p.pronamespace='scc'::regnamespace
  AND p.oid NOT IN (SELECT split_part(item,'|',2)::oid FROM before_shape WHERE item LIKE 'function|%') AND has_function_privilege(r,p.oid,'EXECUTE')) THEN
  RAISE EXCEPTION 'public role can execute new function';
 END IF;
END $$;
SELECT 'M51_REPLAY_AND_ACL_PASS';
'@
 $m51=$all[-1]
 Query -c $beforeFn -c 'SET ROLE scc_migration_login' -f (Join-Path $m51.FullName 'migration.sql') -c $afterFn
 if($ScopedPilot -or $CompanyAccess -or $PerServiceCycle -or $RouteWatch){
  $m52=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m52_*')
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m52.FullName 'migration.sql')
  Query -f 'qualification/personal-location/m52-accountant-pilot.test.sql'
 }
 if($CompanyAccess -or $PerServiceCycle -or $RouteWatch){
  $m53=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m53_*')
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m53.FullName 'migration.sql')
  $m54=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m54_*')
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m54.FullName 'migration.sql')
  Query -f 'qualification/personal-location/m53-company-access.test.sql'
  $m55=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m55_*')
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m55.FullName 'migration.sql')
  Query -f 'qualification/personal-location/m55-company-evidence.test.sql'
 }
 if($PerServiceCycle -or $RouteWatch){
  $m56=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m56_*')
  Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m56.FullName 'migration.sql')
  Query -f 'qualification/personal-location/m56-per-service-cycle.test.sql'
  Query -f 'qualification/personal-location/m56-company-interval.test.sql'
   if($RouteWatch){
    $m57=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m57_*')
    Query -c 'SET ROLE scc_migration_login' -f (Join-Path $m57.FullName 'migration.sql')
    Query -f 'qualification/route-watch/m57-closed.test.sql'
    Query -f 'qualification/route-watch/route-watch-native.test.sql'
    Query -f 'qualification/route-watch/route-watch-push.test.sql'
    $m58=(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory -Filter '*_m58_*')
    Query -c 'RESET ROLE' -c 'CREATE TEMP TABLE route_shape_before AS SELECT oid,proacl,proowner,proconfig FROM pg_proc WHERE oid=''scc.owner_route_watch(uuid,uuid,uuid,uuid,uuid,text,jsonb)''::regprocedure' -c 'SET ROLE scc_migration_login' -f (Join-Path $m58.FullName 'migration.sql') -c 'RESET ROLE' -f 'qualification/route-watch/m58-shape.test.sql'
    Query -f 'qualification/route-watch/m57-closed.test.sql'
      if($RouteWatchPilot){
       if($env:SCC_M59_LOCAL_RELEASE_LEDGER){
        $seedLines=Get-Content -LiteralPath $env:SCC_M59_LOCAL_RELEASE_LEDGER
        if(@($seedLines).Count -ne 64 -or @($seedLines | Where-Object {$_ -notmatch '^[a-z0-9_]+:[0-9a-f]{64}$'}).Count){throw 'fixture ledger invalid'}
        $rows=@($seedLines | ForEach-Object { $k,$v=$_.Split(':'); "('$k','$v',now())" }) -join ','
        Query -c "CREATE SCHEMA scc_migration; CREATE TABLE scc_migration._prisma_migrations(migration_name text PRIMARY KEY, checksum text, finished_at timestamptz, rolled_back_at timestamptz); INSERT INTO scc_migration._prisma_migrations(migration_name,checksum,finished_at) VALUES $rows;"
        Query -f 'qualification/route-watch/m59-release-readonly.sql'
       }
       Query -c 'SET ROLE scc_migration_login' -f 'prisma/migrations/20261221_m59_owner_route_pilot_window/migration.sql' -c 'RESET ROLE'
       if($env:SCC_M59_LOCAL_RELEASE_LEDGER){
        $releaseHash=(Get-FileHash -LiteralPath 'prisma/migrations/20261221_m59_owner_route_pilot_window/migration.sql' -Algorithm SHA256).Hash.ToLower()
        Query -c "INSERT INTO scc_migration._prisma_migrations(migration_name,checksum,finished_at) VALUES ('20261221_m59_owner_route_pilot_window','$releaseHash',now());"
        Query -f 'qualification/route-watch/m59-release-readonly.sql'
       }
       Query -f 'qualification/route-watch/pilot-window.test.sql'
       if($RouteWatchPilotGpsCap){
        Query -c 'SET ROLE scc_migration_login' -f 'prisma/migrations/20261221_m60_route_pilot_gps_cutoff/migration.sql' -c 'RESET ROLE'
        if($RouteIncidentEvidence){
         Query -c 'SET ROLE scc_migration_login' -f 'prisma/migrations/20261221_m61_route_incident_evidence/migration.sql' -c 'RESET ROLE'
         Query -f 'qualification/route-watch/incident-evidence.test.sql'
         if($PositionOnlyPilot){
          Query -c 'SET ROLE scc_migration_login' -f 'prisma/migrations/20261221_m62_position_only_pilot/migration.sql' -c 'RESET ROLE'
          Query -v position_only_pilot=1 -f 'qualification/route-watch/pilot-gps-cap.test.sql'
         }
        }else{
         Query -f 'qualification/route-watch/pilot-gps-cap.test.sql'
        }
       }
      }
   }
 }
 Query -f 'qualification/personal-location/m51-full-schema.test.sql'
 Query -f 'prisma/tests/personal-garage.sql'
 Query -f 'prisma/tests/personal-expenses.sql'
 Write-Output 'M51_EXISTING_WRITER_REGRESSIONS_PASS'
}finally{
 if(Test-Path -LiteralPath (Join-Path $cluster 'postmaster.pid')){
  & "$pg\bin\pg_ctl.exe" -D $cluster -w -m fast stop | Out-Null
  if($LASTEXITCODE -ne 0){throw 'isolated cleanup failed'}
 }
 if(Test-Path -LiteralPath $base){
  $resolved=(Resolve-Path -LiteralPath $base).Path
  if($resolved -cne $base -or -not $resolved.StartsWith((Join-Path ((Resolve-Path -LiteralPath $env:TEMP).Path) 'SCC-M51-ExactSchema-'),[StringComparison]::OrdinalIgnoreCase)){throw 'isolated cleanup path unexpected'}
  Remove-Item -LiteralPath $resolved -Recurse -Force
 }
 Get-ChildItem Env: | Where-Object Name -like 'PG*' | ForEach-Object {Remove-Item -LiteralPath ('Env:'+$_.Name)}
 foreach($e in $previousPg){[Environment]::SetEnvironmentVariable($e.Name,$e.Value,'Process')}
}
