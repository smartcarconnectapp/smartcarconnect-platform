param([string]$PgHome=(Join-Path $env:LOCALAPPDATA 'SCC138-PG17-649bf233\pgsql'))
$ErrorActionPreference='Stop'
$source=$PSScriptRoot
$root=(Resolve-Path -LiteralPath (Join-Path $source '../..')).Path
$pg=(Resolve-Path -LiteralPath $PgHome).Path
$base=Join-Path $env:LOCALAPPDATA ('SCC-M76-PGFixture-'+[Guid]::NewGuid().ToString('N'))
$cluster=Join-Path $base 'cluster';$log=Join-Path $base 'postgres.log';$pw=Join-Path $base 'fixture.key';$helpers=Join-Path $base 'exact-owner.sql'
$started=$false
$original=@(Get-ChildItem Env: | Where-Object Name -like 'PG*')
try{
 [void][IO.Directory]::CreateDirectory($base)
 $m65=[IO.File]::ReadAllText((Join-Path $root 'prisma/migrations/20261221_m65_stationary_alerts/migration.sql'))
 $m66=[IO.File]::ReadAllText((Join-Path $root 'prisma/migrations/20261221_m66_gps_minute_and_raw_retention/migration.sql'))
 $one=[regex]::Match($m65,'(?ms)^CREATE FUNCTION scc\.stationary_owner_scope\(.*?^\$owns\$;')
 $two=[regex]::Match($m66,'(?ms)^CREATE OR REPLACE FUNCTION scc\.owner_stationary_alerts\(.*?^END \$owner\$;')
 if(-not $one.Success -or -not $two.Success){throw 'Exact function extraction failed'}
 [IO.File]::WriteAllText($helpers,($one.Value+[Environment]::NewLine+$two.Value+[Environment]::NewLine+'REVOKE ALL ON FUNCTION scc.stationary_owner_scope(uuid,uuid,uuid,uuid,text),scc.owner_stationary_alerts(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean) FROM PUBLIC,anon,authenticated,service_role,scc_app_login; GRANT EXECUTE ON FUNCTION scc.owner_stationary_alerts(uuid,uuid,text,uuid,uuid,uuid,text,integer,boolean) TO scc_app_login; RESET ROLE;'),[Text.UTF8Encoding]::new($false))
 foreach($e in $original){Remove-Item "Env:$($e.Name)"}
 $secret=[Guid]::NewGuid().ToString('N')
 [IO.File]::WriteAllText($pw,$secret)
 & "$pg\bin\initdb.exe" -D $cluster -L "$pg\share" -U scc --auth=scram-sha-256 --encoding=UTF8 --locale=C "--pwfile=$pw" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'isolated init failed'}
 Remove-Item -LiteralPath $pw
 $socket=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$socket.Start();$port=$socket.LocalEndpoint.Port;$socket.Stop()
 $pc=Start-Process -FilePath "$pg\bin\pg_ctl.exe" -ArgumentList @('-D',('"'+$cluster+'"'),'-l',('"'+$log+'"'),'-o',('"-h 127.0.0.1 -p '+$port+'"'),'-w','start') -WindowStyle Hidden -RedirectStandardOutput (Join-Path $base 'ctl.out') -RedirectStandardError (Join-Path $base 'ctl.err') -PassThru
 if(-not $pc.WaitForExit(45000)){throw 'isolated start timed out'}
 & "$pg\bin\pg_ctl.exe" -D $cluster status | Out-Null
 if($LASTEXITCODE -ne 0){throw 'isolated server status failed'}
 $started=$true
 $env:PGPASSWORD=$secret;$env:PGSSLMODE='disable';$env:PGCLIENTENCODING='UTF8'
 $conn=@('-X','-q','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',"$port",'-U','scc','-d','postgres')
 & "$pg\bin\psql.exe" @conn -f (Join-Path $source 'm76-owner-location-notice-fixture.sql') -f $helpers -f (Join-Path $root 'prisma/migrations/20261222_m76_owner_location_notice_ack/migration.sql') -f (Join-Path $source 'm76-owner-location-notice.test.sql')
 if($LASTEXITCODE){throw 'M76 synthetic PostgreSQL tests failed'}
}finally{
 if($started -or (Test-Path -LiteralPath (Join-Path $cluster 'postmaster.pid'))){& "$pg\bin\pg_ctl.exe" -D $cluster -w -m fast stop; if($LASTEXITCODE){throw 'Isolated stop failed; leaving fixture intact'}}
 Remove-Item Env:PGPASSWORD,Env:PGSSLMODE,Env:PGCLIENTENCODING -ErrorAction SilentlyContinue
 foreach($e in $original){Set-Item "Env:$($e.Name)" $e.Value}
 $secret=$null
 if(Test-Path -LiteralPath $pw){Remove-Item -LiteralPath $pw -Force}
 if(Test-Path -LiteralPath $base){
  $real=(Resolve-Path -LiteralPath $base).Path
  if($real -ceq $base -and $real.StartsWith((Join-Path $env:LOCALAPPDATA 'SCC-M76-PGFixture-'),[StringComparison]::OrdinalIgnoreCase)){
   Remove-Item -LiteralPath $real -Recurse -Force
  }
 }
}
