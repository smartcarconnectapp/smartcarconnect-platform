# B00 qualification on Owner's isolated Windows PG17.12. No hosted credentials or database effects.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedSha,[string]$PgBin='D:\AWR-Workspace\tools\pg17.12\pgsql\bin',[int]$Port=55432)
$ErrorActionPreference='Stop'
function Check-Native { if($LASTEXITCODE -ne 0){throw "Native command failed: $LASTEXITCODE"} }
function Pg([string]$Db,[string[]]$Arguments){ & "$PgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p $Port -U scc -d $Db @Arguments; Check-Native }
if ((git rev-parse HEAD) -ne $ExpectedSha) { throw 'Exact source mismatch' }
Check-Native
if (git status --porcelain) { throw 'Use clean separate candidate checkout' }
$nodeVersion=[version]((& node --version).TrimStart('v')); Check-Native
if($nodeVersion -lt [version]'22.18.0' -or $nodeVersion.Major -ne 22){throw 'Node22 >=22.18 required'}
foreach($exe in @('initdb','pg_ctl','psql','createdb')){if(!(Test-Path -LiteralPath "$PgBin\$exe.exe")){throw "Missing $exe"}}
$version=& "$PgBin\psql.exe" --version;Check-Native
if($version -notmatch '17\.12'){throw "Expected PG17.12: $version"}
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Port)
try{$listener.Start()}finally{$listener.Stop()}
# Ignore any inherited provider configuration. Do not read .env or hosted credentials.
Get-ChildItem Env: | Where-Object {$_.Name -match '^(PG|DATABASE_|MIGRATION_|TEST_DATABASE_|SCC_|SUPABASE_|VITE_)'} | ForEach-Object{Remove-Item -LiteralPath ('Env:'+$_.Name)}
if(Test-Path -LiteralPath '.env'){throw 'Unexpected .env in candidate checkout'}
$root=Join-Path ([IO.Path]::GetTempPath()) ('scc-b00-'+[guid]::NewGuid().ToString('N'))
$data=Join-Path $root 'data';$pw=Join-Path $root 'password.txt'
$secret=[guid]::NewGuid().ToString('N');$env:PGPASSWORD=$secret;$env:PGSSLMODE='disable'
$env:MIGRATION_DATABASE_URL="postgresql://scc:${secret}@127.0.0.1:${Port}/scc_b00_clean?schema=public"
$env:DATABASE_URL=$env:MIGRATION_DATABASE_URL
$env:CI='true'
$qualified=$false
try{
 New-Item -ItemType Directory -Path $root | Out-Null
 [IO.File]::WriteAllText($pw,$secret+[Environment]::NewLine,[Text.Encoding]::ASCII)
 & "$PgBin\initdb.exe" -D $data -U scc -A scram-sha-256 --no-locale --encoding=UTF8 "--pwfile=$pw";Check-Native
 Remove-Item -LiteralPath $pw
 & "$PgBin\pg_ctl.exe" -D $data -l (Join-Path $root 'postgres.log') -o "-h 127.0.0.1 -p $Port" -w start;Check-Native
 & "$PgBin\createdb.exe" -h 127.0.0.1 -p $Port -U scc scc_b00_clean;Check-Native
 & "$PgBin\createdb.exe" -h 127.0.0.1 -p $Port -U scc scc_b00_upgrade;Check-Native
 $identity=Pg 'scc_b00_clean' @('-qAt','-c',"SELECT current_database()||':'||current_user||':'||current_setting('server_version')")
 if("$identity" -notmatch '^scc_b00_clean:scc:17\.12'){throw 'Wrong local database'}
 Write-Host "EXACT SOURCE: $ExpectedSha; ISOLATED DB: $identity"
 Pg 'scc_b00_clean' @('-c','CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;')
 foreach($db in @('scc_b00_clean','scc_b00_upgrade')){
  Pg $db @('-f','prisma/tests/identity-provider-fixture.sql')
  Pg $db @('-f','scripts/a01-auth-provider-boundary.sql')
 }
 npm.cmd ci;Check-Native
 npm.cmd run schema:validate;Check-Native
 npm.cmd run schema:generate;Check-Native
 npx.cmd --no-install prisma migrate deploy;Check-Native
 npx.cmd --no-install prisma migrate status;Check-Native
 npx.cmd --no-install prisma migrate deploy;Check-Native
 $migrationCount=Pg 'scc_b00_clean' @('-qAt','-c','SELECT count(*) FROM public._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL')
 if("$migrationCount" -ne '44'){throw "Expected 44 finished migrations: $migrationCount"}
 Pg 'scc_b00_clean' @('-f','prisma/tests/b00-closed-foundation.sql')
 Pg 'scc_b00_clean' @('-f','prisma/tests/b00-telemetry-scope.sql')
 $files=@(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory | Sort-Object Name | ForEach-Object{Join-Path $_.FullName 'migration.sql'})
 if($files.Count -ne 44 -or $files[-1] -notlike '*20261216_m42_b00_telemetry_foundation*'){throw 'Unexpected ordered migration list'}
 # Fresh second DB: raw predecessor replay, same actual restricted-owner fixture, populated data preservation.
 foreach($file in $files[0..42]){Pg 'scc_b00_upgrade' @('-q','-f',$file)}
 Pg 'scc_b00_upgrade' @('-q','-f','prisma/tests/identity-role-ownership.sql')
 # Populate one canonical vehicle/ownership/odometer fact before M42.
 Pg 'scc_b00_upgrade' @('-f','prisma/tests/b00-predecessor-fixture.sql')
 $snapshot=Pg 'scc_b00_upgrade' @('-qAt','-f','prisma/tests/b00-predecessor-snapshot.sql')
 Pg 'scc_b00_upgrade' @('-c','SET ROLE scc_migration_login; SELECT current_user;','-f',$files[-1])
 $after=Pg 'scc_b00_upgrade' @('-qAt','-f','prisma/tests/b00-predecessor-snapshot.sql')
 if(($snapshot -join "`n") -cne ($after -join "`n")){throw 'Predecessor data/ACL/RLS/owner snapshot changed'}
 Pg 'scc_b00_upgrade' @('-f','prisma/tests/b00-closed-foundation.sql')
 Pg 'scc_b00_upgrade' @('-f','prisma/tests/b00-telemetry-scope.sql')
 $owners=Pg 'scc_b00_upgrade' @('-qAt','-c',"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relname IN ('TelemetryHardwareApproval','TelemetrySource','TelemetryCredential','TelemetryBinding','TrackingPolicyRevision','TrackingWorkWindow','MobileTrackingSession','TelemetryObservation','HardwareTrackingWindow') AND c.relowner='scc_migration_login'::regrole AND c.relrowsecurity")
 if("$owners" -ne '9'){throw 'Restricted new-table ownership mismatch'}
 git diff --exit-code -- package-lock.json prisma/migrations/;Check-Native
 if((git rev-parse HEAD) -ne $ExpectedSha){throw 'Source changed'}
 $qualified=$true
}finally{
 if(Test-Path -LiteralPath (Join-Path $data 'PG_VERSION')){
  & "$PgBin\pg_ctl.exe" -D $data status
  if($LASTEXITCODE -eq 0){& "$PgBin\pg_ctl.exe" -D $data -m fast -w stop;Check-Native}
  elseif($LASTEXITCODE -ne 3){throw 'Cannot establish isolated shutdown; do not delete data directory'}
 }
 if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
 foreach($key in @('PGPASSWORD','PGSSLMODE','MIGRATION_DATABASE_URL','DATABASE_URL','CI')){Remove-Item -LiteralPath ('Env:'+$key) -ErrorAction SilentlyContinue}
 Write-Host 'B00 DISPOSABLE DB CLEANUP COMPLETE'
}
if($qualified){Write-Host 'B00 EXACT NATIVE FOUNDATION QUALIFICATION: PASS (isolated fixtures only)'}
