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
if((Test-Path -LiteralPath '.env') -or (Test-Path -LiteralPath 'prisma/.env')){throw 'Unexpected .env in candidate checkout'}

$root=Join-Path ([IO.Path]::GetTempPath()) ('scc-b00-'+[guid]::NewGuid().ToString('N'))
$qualified=$false
function Run-IsolatedStage([string]$Stage,[scriptblock]$Body) {
 $stageRoot=Join-Path $root $Stage
 $data=Join-Path $stageRoot 'data'
 $pw=Join-Path $stageRoot 'password.txt'
 $secret=[guid]::NewGuid().ToString('N')
 $env:PGPASSWORD=$secret
 $env:PGSSLMODE='disable'
 $env:MIGRATION_DATABASE_URL="postgresql://scc:${secret}@127.0.0.1:${Port}/scc?schema=public"
 $env:DATABASE_URL=$env:MIGRATION_DATABASE_URL
 $env:CI='true'
 New-Item -ItemType Directory -Path $stageRoot | Out-Null
 try {
  [IO.File]::WriteAllText($pw,$secret+[Environment]::NewLine,[Text.Encoding]::ASCII)
  & "$PgBin\initdb.exe" -D $data -U scc -A scram-sha-256 --no-locale --encoding=UTF8 "--pwfile=$pw";Check-Native
  Remove-Item -LiteralPath $pw
  & "$PgBin\pg_ctl.exe" -D $data -l (Join-Path $stageRoot 'postgres.log') -o "-h 127.0.0.1 -p $Port" -w start;Check-Native
  & "$PgBin\createdb.exe" -h 127.0.0.1 -p $Port -U scc scc;Check-Native
  $identity=Pg 'scc' @('-qAt','-c',"SELECT current_database()||':'||current_user||':'||current_setting('server_version')")
  if("$identity" -notmatch '^scc:scc:17\.12'){throw 'Wrong isolated database'}
  Write-Host "EXACT SOURCE: $ExpectedSha; STAGE: $Stage; ISOLATED DB: $identity"
  Pg 'scc' @('-c','CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;')
  Pg 'scc' @('-f','prisma/tests/identity-provider-fixture.sql')
  Pg 'scc' @('-f','scripts/a01-auth-provider-boundary.sql')
  & $Body
 } finally {
  if(Test-Path -LiteralPath (Join-Path $data 'PG_VERSION')){
   & "$PgBin\pg_ctl.exe" -D $data status
   if($LASTEXITCODE -eq 0){& "$PgBin\pg_ctl.exe" -D $data -m fast -w stop;Check-Native}
   elseif($LASTEXITCODE -ne 3){throw 'Cannot establish isolated shutdown; preserve stage directory'}
  }
  if(Test-Path -LiteralPath $stageRoot){
   $resolvedRoot=(Resolve-Path -LiteralPath $root).Path.TrimEnd('\')
   $resolvedStage=(Resolve-Path -LiteralPath $stageRoot).Path
   if($resolvedStage -cne (Join-Path $resolvedRoot $Stage) -or (Get-Item -LiteralPath $stageRoot).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected disposable stage path; preserve it'}
   Remove-Item -LiteralPath $resolvedStage -Recurse -Force
  }
  foreach($key in @('PGPASSWORD','PGSSLMODE','MIGRATION_DATABASE_URL','DATABASE_URL','CI')){Remove-Item -LiteralPath ('Env:'+$key) -ErrorAction SilentlyContinue}
  Write-Host "B00 DISPOSABLE STAGE CLEANUP COMPLETE: $Stage"
 }
}
try {
 New-Item -ItemType Directory -Path $root | Out-Null
 Run-IsolatedStage 'clean' {
  npm.cmd ci;Check-Native
  npm.cmd run schema:validate;Check-Native
  npm.cmd run schema:generate;Check-Native
  npx.cmd --no-install prisma migrate deploy;Check-Native
  npx.cmd --no-install prisma migrate status;Check-Native
  npx.cmd --no-install prisma migrate deploy;Check-Native
  $migrationCount=Pg 'scc' @('-qAt','-c','SELECT count(*) FROM public._prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL')
  if("$migrationCount" -ne '49'){throw "Expected 49 finished migrations: $migrationCount"}
  $unfinished=Pg 'scc' @('-qAt','-c','SELECT count(*) FROM public._prisma_migrations WHERE finished_at IS NULL AND rolled_back_at IS NULL')
  if("$unfinished" -ne '0'){throw 'Unfinished migrations'}
  Pg 'scc' @('-f','prisma/tests/b00-closed-foundation.sql')
  Pg 'scc' @('-f','prisma/tests/b00-telemetry-scope.sql')
  Pg 'scc' @('-f','prisma/tests/purchase-reporting-history.sql')
 }
 Run-IsolatedStage 'upgrade' {
  $files=@(Get-ChildItem -LiteralPath 'prisma/migrations' -Directory | Sort-Object Name | ForEach-Object{Join-Path $_.FullName 'migration.sql'})
  if($files.Count -ne 49 -or $files[-1] -notlike '*20261218_zzzzzzz_m42_b00_telemetry_foundation*'){throw 'Unexpected ordered migration list'}
  foreach($file in $files[0..47]){Pg 'scc' @('-q','-f',$file)}
  Pg 'scc' @('-q','-f','prisma/tests/identity-role-ownership.sql')
  Pg 'scc' @('-f','prisma/tests/b00-predecessor-fixture.sql')
  $snapshot=Pg 'scc' @('-qAt','-f','prisma/tests/b00-predecessor-snapshot.sql')
  Pg 'scc' @('-c','SET ROLE scc_migration_login; SELECT current_user;','-f',$files[-1])
  $after=Pg 'scc' @('-qAt','-f','prisma/tests/b00-predecessor-snapshot.sql')
  if(($snapshot -join "`n") -cne ($after -join "`n")){throw 'Predecessor data/ACL/RLS/owner snapshot changed'}
  Pg 'scc' @('-f','prisma/tests/b00-closed-foundation.sql')
  Pg 'scc' @('-f','prisma/tests/b00-telemetry-scope.sql')
  Pg 'scc' @('-f','prisma/tests/purchase-reporting-history.sql')
  $owners=Pg 'scc' @('-qAt','-c',"SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='scc' AND c.relkind='r' AND c.relname IN ('TelemetryHardwareApproval','TelemetrySource','TelemetryCredential','TelemetryBinding','TrackingPolicyRevision','TrackingWorkWindow','MobileTrackingSession','TelemetryObservation','HardwareTrackingWindow') AND c.relowner='scc_migration_login'::regrole AND c.relrowsecurity")
  if("$owners" -ne '9'){throw 'Restricted new-table ownership mismatch'}
 }
 git diff --exit-code -- package-lock.json prisma/migrations/;Check-Native
 if((git rev-parse HEAD) -ne $ExpectedSha){throw 'Source changed'}
 $qualified=$true
}finally{
 # Never recursively delete an uncertain cluster. Stage cleanup removes only stopped clusters.
 if((Test-Path -LiteralPath $root) -and @(Get-ChildItem -LiteralPath $root -Force).Count -eq 0){Remove-Item -LiteralPath $root}
}
if($qualified){Write-Host 'B00 EXACT NATIVE FOUNDATION QUALIFICATION: PASS (isolated fixtures only)'}
