param(
 [Parameter(Mandatory)][string]$CertificateDirectory,
 [Parameter(Mandatory)][ValidatePattern('^192\.168\.1\.102$')][string]$HostAddress,
 [Parameter(Mandatory)][ValidatePattern('^192\.168\.1\.112$')][string]$PhoneAddress
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$certDir=(Resolve-Path -LiteralPath $CertificateDirectory).Path
$apkPrefix=Join-Path $env:LOCALAPPDATA 'SCC-B09-WIFI-APK-'
if(-not $certDir.StartsWith($apkPrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Certificate must be from this isolated build'}
$cert=Join-Path $certDir 'test-server.pem'; $key=Join-Path $certDir 'test-server.key'
if(-not (Test-Path -LiteralPath $cert -PathType Leaf) -or -not (Test-Path -LiteralPath $key -PathType Leaf)){throw 'Trial certificate missing'}
if((Get-NetConnectionProfile -InterfaceAlias 'Wi-Fi').NetworkCategory -ne 'Public'){throw 'Wi-Fi profile changed'}
if(Get-NetTCPConnection -State Listen -LocalPort 55434,27841 -ErrorAction SilentlyContinue){throw 'Trial port occupied'}
$node=(Get-Command node.exe).Source
$pwsh=(Get-Command pwsh.exe).Source
$adb=Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$serial='BEV5T19315002341'
if((& $adb -s $serial get-state) -ne 'device' -or (& $adb -s $serial shell getprop ro.product.model).Trim() -ne 'EVR-L29'){throw 'Connect the authorized Huawei briefly to copy the trial code'}
if(-not ((& $adb -s $serial shell ip -4 addr show wlan0) -match ('\binet '+[regex]::Escape($PhoneAddress)+'/'))){throw 'Huawei Wi-Fi address changed'}
& $adb -s $serial shell pm path app.smartcarconnect.b09wifitrialdirect | Out-Null
if($LASTEXITCODE -ne 0){throw 'Exact Wi-Fi test app not installed'}
$run=Join-Path $env:LOCALAPPDATA ('SCC-B09-WIFI-GPS-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run | Out-Null
$stop=Join-Path $run 'stop.flag';$copied=Join-Path $run 'copied.flag';$bridgeStop=Join-Path $run 'bridge-stop.flag'
$fo=Join-Path $run 'fixture.out';$fe=Join-Path $run 'fixture.err'
$bo=Join-Path $run 'bridge.out';$be=Join-Path $run 'bridge.err'
$runner=Join-Path $PSScriptRoot 'Run-Isolated-ProtectedIngress.ps1'
$proxy=Join-Path $PSScriptRoot 'wifi-trial-bridge.mjs'
$ruleName='SCC-B09-WIFI-GPS-Huawei-'+([IO.Path]::GetFileName($run).Split('-')[-1])
$fixture=$null;$bridge=$null;$mapped=$false;$rule=$false
$last=0;$activationDeadline=$null
function Signal([string]$file){[IO.File]::WriteAllText($file,'stop')}
function Remove-Reverse {
 if($mapped){
  & $adb -s $serial reverse --remove tcp:27841 2>$null | Out-Null
  if($LASTEXITCODE -ne 0){throw 'Reconnect USB briefly to remove the test reverse mapping'}
 }
}
try{
 Write-Output "B09_WIFI_GPS_CONTROL_PATH=$run"
 $env:SCC_B09_USB_STOP_FILE=$stop
 $fixture=Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile','-File',('"' + $runner + '"'),'-Mode','UsbSession') -WorkingDirectory $root -WindowStyle Hidden -RedirectStandardOutput $fo -RedirectStandardError $fe -PassThru
 $boundBy=[DateTime]::UtcNow.AddMinutes(2)
 $cap=$null
 do {
  if($fixture.HasExited){throw 'Isolated PostgreSQL fixture exited before readiness'}
  if(Test-Path -LiteralPath $fo){$line=Get-Content -LiteralPath $fo | Where-Object {$_ -match '^B09_USB_PRIVATE_PICKUP=[a-f0-9]{48}$'} | Select-Object -First 1; if($line){$cap=$line.Split('=')[1]}}
  if(-not $cap){Start-Sleep -Milliseconds 400}
 }while(-not $cap -and [DateTime]::UtcNow -lt $boundBy)
 if(-not $cap){throw 'Isolated fixture did not become ready'}
 & $adb -s $serial reverse --no-rebind tcp:27841 tcp:27841 | Out-Null
 if($LASTEXITCODE -ne 0){throw 'Unable to create exact temporary reverse mapping'}
 $mapped=$true
 & $adb -s $serial shell am start -a android.intent.action.VIEW -d ('http://127.0.0.1:27841/copy#'+$cap) 2>$null | Out-Null
 if($LASTEXITCODE -ne 0){throw 'Private copy page failed'}
 $cap=$null
 'B09_WIFI_PRIVATE_COPY_READY'
 $copyBy=[DateTime]::UtcNow.AddMinutes(3)
 while(-not(Test-Path -LiteralPath $copied) -and -not(Test-Path -LiteralPath $stop) -and -not $fixture.HasExited -and [DateTime]::UtcNow -lt $copyBy){Start-Sleep -Milliseconds 350}
 if(-not(Test-Path -LiteralPath $copied) -or (Test-Path -LiteralPath $stop)){throw 'Operator did not confirm copying before deadline'}
 Remove-Reverse
 $mapped=$false
 'B09_WIFI_REVERSE_REMOVED'
 $detachBy=[DateTime]::UtcNow.AddMinutes(1)
 do {
  $attached=@(& $adb devices | Where-Object {$_ -match ('^'+[regex]::Escape($serial)+'\s+')}).Count -gt 0
  if($attached){Start-Sleep -Milliseconds 350}
 }while($attached -and [DateTime]::UtcNow -lt $detachBy -and -not(Test-Path -LiteralPath $stop))
 if($attached -or (Test-Path -LiteralPath $stop) -or $fixture.HasExited){throw 'Stop requested, fixture ended or USB still connected'}
 $bridge=Start-Process -FilePath $node -ArgumentList @(('"' + $proxy + '"'),$HostAddress,$PhoneAddress,('"' + $cert + '"'),('"' + $key + '"'),('"' + $bridgeStop + '"'),'--attended-gps','55434') -WindowStyle Hidden -RedirectStandardOutput $bo -RedirectStandardError $be -PassThru
 for($i=0;$i -lt 30 -and -not (Select-String -LiteralPath $bo -Pattern '^B09_WIFI_TLS_BOUND$' -Quiet);$i++){Start-Sleep -Milliseconds 250}
 if(-not (Select-String -LiteralPath $bo -Pattern '^B09_WIFI_TLS_BOUND$' -Quiet)){throw 'Private HTTPS bridge not ready'}
 New-NetFirewallRule -Name $ruleName -DisplayName 'SmartCarConnect Huawei attended GPS test' -Direction Inbound -Action Allow -Profile Public -InterfaceAlias 'Wi-Fi' -Protocol TCP -LocalAddress $HostAddress -RemoteAddress $PhoneAddress -LocalPort 55434 -Program $node | Out-Null
 $rule=$true
 'B09_WIFI_GPS_READY_UNTETHERED'
 $end=[DateTime]::UtcNow.AddMinutes(22)
 $activationDeadline=[DateTime]::UtcNow.AddMinutes(5)
 while(-not(Test-Path -LiteralPath $stop) -and -not $fixture.HasExited -and -not $bridge.HasExited -and [DateTime]::UtcNow -lt $end){
  $all=@(Get-Content -LiteralPath $fo)
  for($k=$last;$k -lt $all.Count;$k++){
   $s=$all[$k]
   if($s.StartsWith('B09_USB_COUNTS ')){
    $counts=$s.Substring('B09_USB_COUNTS '.Length) | ConvertFrom-Json
    if($counts.stored -gt 0){$activationDeadline=$null}
    Write-Output ('B09_WIFI_GPS_COUNTS '+($counts | ConvertTo-Json -Compress))
   } elseif($s -match '^B09_USB_STEP \{'){Write-Output ($s.Replace('B09_USB_STEP','B09_WIFI_GPS_STEP'))}
  }
  $last=$all.Count
  if($activationDeadline -and [DateTime]::UtcNow -gt $activationDeadline){'B09_WIFI_GPS_NO_START_CUTOFF';break}
  Start-Sleep -Milliseconds 500
 }
} finally {
 if($rule){Remove-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue}
 if($bridge -and -not $bridge.HasExited){Signal $bridgeStop; if(-not $bridge.WaitForExit(7000)){Stop-Process -Id $bridge.Id}}
 if($fixture -and -not $fixture.HasExited){Signal $stop; if(-not $fixture.WaitForExit(35000)){Write-Warning 'Fixture requires cleanup verification'}}
 if($mapped){try{Remove-Reverse}catch{Write-Warning 'Exact USB reverse mapping still needs verification'}}
 Remove-Item Env:SCC_B09_USB_STOP_FILE -ErrorAction SilentlyContinue
 if($fixture -and $fixture.HasExited){foreach($file in $fo,$fe,$bo,$be){Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue}}
 if(-not(Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue) -and -not(Get-NetTCPConnection -State Listen -LocalPort 55434,27841 -ErrorAction SilentlyContinue) -and (-not $fixture -or $fixture.HasExited)){
  foreach($file in $stop,$copied,$bridgeStop){Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue}
  Remove-Item -LiteralPath $run -ErrorAction SilentlyContinue
  'B09_WIFI_GPS_LISTENERS_CLOSED'
 }
}
