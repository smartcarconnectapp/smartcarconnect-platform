
$ErrorActionPreference='Stop'
$base=Join-Path $env:LOCALAPPDATA 'SCC-Route-FreeTrial'
$exe=Join-Path $base 'binding_napi_v8/osrm-routed.exe'
$graph=Join-Path $base 'nakhon-sawan-banphot-roads.osrm'
$openssl='C:/Program Files/Git/usr/bin/openssl.exe'
foreach($path in @($exe,$openssl,($graph+'.properties'))){if(!(Test-Path -LiteralPath $path)){throw 'Missing locally prepared router asset or OpenSSL'}}
if(Get-NetTCPConnection -State Listen -LocalPort 5000 -ErrorAction SilentlyContinue){throw 'Port 5000 already in use; leave existing service untouched'}
$scratch=Join-Path $base ('hosted-proof-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$cert=Join-Path $scratch 'verify-cert.pem';$certKey=Join-Path $scratch 'verify-key.pem'
$oldCA=$env:NODE_EXTRA_CA_CERTS; $oldKey=$env:SCC_VERIFY_KEY; $oldCert=$env:SCC_VERIFY_CERT
$engine=$null
try{
  & $openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 1 -subj '/CN=127.0.0.1' -addext 'subjectAltName=IP:127.0.0.1' -keyout $certKey -out $cert 2>$null
  if($LASTEXITCODE -ne 0){throw 'Could not produce proof-only certificate'}
  $engine=Start-Process -FilePath $exe -ArgumentList @('--ip','127.0.0.1','--port','5000','--algorithm','mld','--threads','2',('"' + $graph + '"')) -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $scratch 'osrm-out.log') -RedirectStandardError (Join-Path $scratch 'osrm-err.log')
  $ready=$false
  for($i=0;$i -lt 36;$i++){
    $engine.Refresh();if($engine.HasExited){throw 'Native routing engine failed to start'}
    if((Get-NetTCPConnection -State Listen -LocalPort 5000 -ErrorAction SilentlyContinue | Where-Object {$_.LocalAddress -eq '127.0.0.1' -and $_.OwningProcess -eq $engine.Id})){ $ready=$true;break }
    Start-Sleep -Milliseconds 250
  }
  if(!$ready){throw 'Native routing engine did not listen on loopback'}
  $env:SCC_VERIFY_CERT=$cert; $env:SCC_VERIFY_KEY=$certKey; $env:NODE_EXTRA_CA_CERTS=$cert
  node qualification/route-watch/verify-hosted-history-transport.mjs
  if($LASTEXITCODE -ne 0){throw 'Hosted adapter proof failed'}
  $engine.Refresh()
  'NATIVE_ROUTER_WORKING_SET_MIB='+[Math]::Round($engine.WorkingSet64/1MB,1)
} finally {
  if($null -ne $engine -and !$engine.HasExited){Stop-Process -Id $engine.Id; $engine.WaitForExit(4000) | Out-Null}
  $env:NODE_EXTRA_CA_CERTS=$oldCA; $env:SCC_VERIFY_KEY=$oldKey; $env:SCC_VERIFY_CERT=$oldCert
  foreach($name in @('verify-cert.pem','verify-key.pem','osrm-out.log','osrm-err.log')){
    $file=Join-Path $scratch $name
    if((Split-Path -Parent ([IO.Path]::GetFullPath($file))) -ne ([IO.Path]::GetFullPath($scratch))){throw 'Unexpected proof artifact location'}
    if (Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file}
  }
  if((Split-Path -Parent ([IO.Path]::GetFullPath($scratch))) -eq ([IO.Path]::GetFullPath($base)) -and (Test-Path -LiteralPath $scratch)){Remove-Item -LiteralPath $scratch}
}
