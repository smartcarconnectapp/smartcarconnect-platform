param([Parameter(Mandatory=$true)][string]$M71Migration,[string]$PgHome=(Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233/pgsql'))
$ErrorActionPreference='Stop'
$source=$PSScriptRoot
$root=(Resolve-Path -LiteralPath (Join-Path $source '../..')).Path
$m71=(Resolve-Path -LiteralPath $M71Migration).Path
$pg=(Resolve-Path -LiteralPath $PgHome).Path
$base=Join-Path $env:LOCALAPPDATA ('SCC-M72-PGFixture-'+[Guid]::NewGuid().ToString('N'))
$cluster=Join-Path $base 'cluster';$log=Join-Path $base 'postgres.log';$pw=Join-Path $base 'fixture.key';$helpers=Join-Path $base 'm71-exact-helpers.sql'
$started=$false
$original=@(Get-ChildItem Env: | Where-Object Name -like 'PG*')
try {
 [void][IO.Directory]::CreateDirectory($base)
 $buffer=[IO.File]::ReadAllText($m71)
 $selected=[Regex]::Matches($buffer,'(?ms)^CREATE FUNCTION scc\.b09_company_grant_(?:only|present)\([^\n]*\).*?^\$(?:grant|present)\$;')
 if($selected.Count -ne 2){throw 'M71 helper extraction failed'}
 [IO.File]::WriteAllText($helpers,($selected.Value -join "`n"),[Text.UTF8Encoding]::new($false))
 foreach($e in $original){Remove-Item "Env:$($e.Name)"}
 $secret=[Guid]::NewGuid().ToString('N')
 [IO.File]::WriteAllText($pw,$secret)
 & "$pg\bin\initdb.exe" -D $cluster -L "$pg\share" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C "--pwfile=$pw" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'isolated init failed'}
 Remove-Item -LiteralPath $pw
 $socket=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
 $socket.Start();$port=$socket.LocalEndpoint.Port;$socket.Stop()
 $pc=Start-Process -FilePath "$pg\bin\pg_ctl.exe" -ArgumentList @('-D',('"'+$cluster+'"'),'-l',('"'+$log+'"'),'-o',('"-h 127.0.0.1 -p '+$port+'"'),'-w','start') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $base 'ctl.out') -RedirectStandardError (Join-Path $base 'ctl.err') -PassThru
 if(-not $pc.WaitForExit(45000) -or $pc.ExitCode -ne 0){throw 'isolated start failed'}
 $started=$true
 $env:PGPASSWORD=$secret;$env:PGSSLMODE='disable'
 $conn=@('-X','-q','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',"$port",'-U','scc','-d','postgres')
 & "$pg\bin\psql.exe" @conn -f (Join-Path $source 'm72-grant-phone-handoff-fixture.sql') -f $helpers -f (Join-Path $root 'prisma/migrations/20261222_m72_company_grant_phone_handoff_closed/migration.sql') -f (Join-Path $source 'm72-grant-phone-closed-acl.test.sql') -f (Join-Path $source 'm72-company-grant-phone-runtime-grants.sql') -f (Join-Path $source 'm72-grant-phone-handoff-checks.sql')
 if($LASTEXITCODE){throw 'M72 synthetic PostgreSQL tests failed'}
}finally{
 if($started){& "$pg\bin\pg_ctl.exe" -D $cluster -w -m fast stop;if($LASTEXITCODE){throw 'M72 isolated stop failed'}}
 Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
 Remove-Item Env:PGSSLMODE -ErrorAction SilentlyContinue
 foreach($e in $original){Set-Item "Env:$($e.Name)" $e.Value}
 $secret=$null
 if(Test-Path -LiteralPath $pw){Remove-Item -LiteralPath $pw -Force}
 if(Test-Path -LiteralPath $base){
  $real=(Resolve-Path -LiteralPath $base).Path
  if($real -ceq $base -and $real.StartsWith((Join-Path $env:LOCALAPPDATA 'SCC-M72-PGFixture-'),[StringComparison]::OrdinalIgnoreCase)){
   Remove-Item -LiteralPath $real -Recurse -Force
  }
 }
}
