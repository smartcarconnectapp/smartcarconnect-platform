# Isolated build of owner-only QR pilot. Preserves exact 0.2 APK and source.
param([Parameter(Mandatory=$true)][string]$DriverRoot,[Parameter(Mandatory=$true)][string]$WorkRoot)
$ErrorActionPreference='Stop'
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Unexpected runner'}
function Check {if($LASTEXITCODE -ne 0){throw 'Native build command failed'}}
$baseline='D:\AWR-Workspace\B00-Cellular-Periodic-Readiness-cc956b90bbec473eaf598c77e13558d9\apk\SCC-Cellular-GPS-0.2.apk'
if((Get-FileHash -LiteralPath $baseline -Algorithm SHA256).Hash -ne 'EAD948D80F388808570EE826819CB2C971EA80F73A80A2D223C5E411AD41B8F4'){throw 'Accepted baseline mismatch'}
$prior='D:\AWR-Workspace\B00-Periodic-4079a0fa3e2446a4b6b217be2fd3d995'
$sdk="$env:LOCALAPPDATA\Android\Sdk"
$bt="$sdk\build-tools\36.0.0"
$android="$sdk\platforms\android-37\android.jar"
$java=(Get-Command java.exe -ErrorAction Stop).Source
$javac=(Get-Command javac.exe -ErrorAction Stop).Source
$jar=(Get-Command jar.exe -ErrorAction Stop).Source
$keytool=(Get-Command keytool.exe -ErrorAction Stop).Source
New-Item -ItemType Directory -Path $WorkRoot,"$WorkRoot\src","$WorkRoot\classes","$WorkRoot\host","$WorkRoot\dex","$WorkRoot\apk" | Out-Null
$lib="$WorkRoot\zxing-core-3.5.3.jar"
$uri='https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.3/core-3.5.3.jar'
Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $lib -TimeoutSec 90
$sha1=(Invoke-WebRequest -UseBasicParsing -Uri ($uri+'.sha1') -TimeoutSec 30).Content.Trim()
if($sha1 -notmatch '^[a-fA-F0-9]{40}$' -or (Get-FileHash -LiteralPath $lib -Algorithm SHA1).Hash -ne $sha1 -or (Get-Item -LiteralPath $lib).Length -ne 607650){throw 'Maven artifact receipt mismatch'}
Write-Host "B00 ZXING 3.5.3 SHA256=$((Get-FileHash -LiteralPath $lib -Algorithm SHA256).Hash)"
$map=@(
 'qualification/mobile-internet-prep/CellularGpsCrypto.java',
 'qualification/real-location-prep/LanFixSource.java',
 'qualification/real-location-prep/SingleFixGate.java',
 'qualification/real-location-prep/EphemeralFixQueue.java',
 'qualification/real-location-prep/PeriodicPlan.java',
 'qualification/internet-prep/ResilientDelivery.java',
 'qualification/pilot/CellularPeriodicService.java',
 'qualification/pilot/CellularPilotActivity.java',
 'qualification/pilot/PilotPair.java',
 'qualification/pilot/PilotQrActivity.java'
)
foreach($p in $map){
 $dest=Join-Path "$WorkRoot\src" ([IO.Path]::GetFileName($p))
 Copy-Item -LiteralPath (Join-Path $DriverRoot $p) -Destination $dest
 $want=git -C $DriverRoot rev-parse "HEAD:$p";Check
 if((git hash-object --no-filters $dest) -ne $want){throw 'Exact file mismatch'}
}
$display=Join-Path $DriverRoot 'qualification\pilot\PilotQrDisplay.java'
& $javac -encoding UTF-8 -cp $lib -d "$WorkRoot\host" "$WorkRoot\src\PilotPair.java" $display;Check
$hostcp="$WorkRoot\host;$lib"
& $java -cp $hostcp app.smartcarconnect.b00syntheticpair.PilotQrDisplay --self-test;Check
$files=@(Get-ChildItem -LiteralPath "$WorkRoot\src" -Filter '*.java' | ForEach-Object {$_.FullName})
& $javac -encoding UTF-8 -source 8 -target 8 -cp "$android;$lib" -d "$WorkRoot\classes" @files;Check
& $jar cf "$WorkRoot\classes.jar" -C "$WorkRoot\classes" .;Check
& "$bt\d8.bat" --lib $android --min-api 29 --output "$WorkRoot\dex" "$WorkRoot\classes.jar" $lib;Check
$manifest=Join-Path $DriverRoot 'qualification\pilot\AndroidManifest.xml'
& "$bt\aapt2.exe" link -I $android --manifest $manifest -o "$WorkRoot\unsigned.apk";Check
& $jar uf "$WorkRoot\unsigned.apk" -C "$WorkRoot\dex" classes.dex;Check
& "$bt\zipalign.exe" -f 4 "$WorkRoot\unsigned.apk" "$WorkRoot\aligned.apk";Check
Copy-Item -LiteralPath "$prior\synthetic-debug.jks" -Destination "$WorkRoot\synthetic-debug.jks"
# Debug key only, same signer as accepted qualification APK. No production signing material.
$aliases=@(& $keytool -list -keystore "$WorkRoot\synthetic-debug.jks" -storepass android -v | Select-String '^Alias name: (.+)$' | ForEach-Object {$_.Matches[0].Groups[1].Value});Check
if($aliases.Count -ne 1){throw 'Expected unique prior test key'}
$apk="$WorkRoot\apk\SCC-Cellular-Pilot-0.3.apk"
& "$bt\apksigner.bat" sign --ks "$WorkRoot\synthetic-debug.jks" --ks-key-alias $aliases[0] --ks-pass pass:android --key-pass pass:android --out $apk "$WorkRoot\aligned.apk";Check
$old=@(& "$bt\apksigner.bat" verify --print-certs $baseline | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'});Check
$new=@(& "$bt\apksigner.bat" verify --print-certs $apk | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'});Check
if($old.Count -ne 1 -or $new.Count -ne 1 -or $old[0] -ne $new[0]){throw 'Pilot signer mismatch'}
$badging=@(& "$bt\aapt2.exe" dump badging $apk);Check
if(($badging -join ' ') -notmatch "package: name='app.smartcarconnect.b00cellularpilot'"){throw 'Wrong package'}
$perms=@($badging|ForEach-Object {if($_ -match "^uses-permission: name='([^']+)'"){$Matches[1]}}|Sort-Object -Unique)
$expected=@('android.permission.INTERNET','android.permission.ACCESS_NETWORK_STATE','android.permission.ACCESS_FINE_LOCATION','android.permission.ACCESS_COARSE_LOCATION','android.permission.FOREGROUND_SERVICE','android.permission.FOREGROUND_SERVICE_LOCATION','android.permission.POST_NOTIFICATIONS','android.permission.WAKE_LOCK','android.permission.CAMERA')
if(@(Compare-Object $expected $perms).Count){throw 'Unexpected permission set'}
Write-Host "B00 PILOT APK SHA256=$((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash)"
Write-Host "B00 PILOT APK=$apk"
Write-Host "B00 PILOT HOST CLASS PATH=$hostcp"
Write-Host 'B00 QR BUILD AND SYNTHETIC ROUNDTRIP COMPLETE; NO GPS OR INSTALL'
