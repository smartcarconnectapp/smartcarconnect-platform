# Build-only separate no-GPS APK. No install, hosted mutation, listener or network request.
param([Parameter(Mandatory=$true)][string]$DriverRoot,[Parameter(Mandatory=$true)][string]$WorkRoot)
$ErrorActionPreference='Stop'
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
function Hash($p,$h){if(!(Test-Path -LiteralPath $p) -or (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $h){throw 'Exact input mismatch'}}
$owner=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
Hash "$owner\Build.ps1" 'c098a6eef376e2af6bd74aeda029538a9c578a177697bdd0decfd54128257024'
$prior='D:\AWR-Workspace\B00-Periodic-4079a0fa3e2446a4b6b217be2fd3d995'
Hash "$prior\apk\SCC-Periodic-Trial.apk" '0DA18D960050825D9114B39BEDDB154D7C8952A31A855D4843CE8582B1750C51'
Hash 'D:\AWR-Workspace\B00-Private-LAN-Readiness-6d80096e769d47e8bae96d362e7dfce6\apk\SCC-Private-WiFi-Trial.apk' '790AC03E56001B9448DC4542DFFD8A922F35CE8DCFB9AE8499908B09DBF586E4'
New-Item -ItemType Directory -Path $WorkRoot,"$WorkRoot\src" | Out-Null
Copy-Item -LiteralPath "$DriverRoot\qualification\mobile-internet-prep\CellularSyntheticActivity.java" -Destination "$WorkRoot\src\CellularSyntheticActivity.java"
if((git hash-object --no-filters "$WorkRoot\src\CellularSyntheticActivity.java") -ne '98eabfca7d0f5021bb67fbc330d9827238638ce0'){throw 'Exact cellular source mismatch'}
Copy-Item -LiteralPath "$DriverRoot\qualification\real-location-prep\EphemeralFixQueue.java" -Destination "$WorkRoot\src\EphemeralFixQueue.java"
Copy-Item -LiteralPath "$DriverRoot\qualification\internet-prep\ResilientDelivery.java" -Destination "$WorkRoot\src\ResilientDelivery.java"
if((git hash-object --no-filters "$WorkRoot\src\EphemeralFixQueue.java") -ne '4053cb4609ff45060f1a581c814673b394f6bd34' -or (git hash-object --no-filters "$WorkRoot\src\ResilientDelivery.java") -ne '3a3a7ea2235f0fb6dc3becaca49d68a1a6b0dbde'){throw 'Exact retry sources mismatch'}
$enc=[Text.UTF8Encoding]::new($false)
$manifest=@'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.smartcarconnect.b00cellularsynthetic" android:versionCode="1" android:versionName="0.1">
 <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="34"/>
 <uses-permission android:name="android.permission.INTERNET"/>
 <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
 <application android:label="SCC Cellular Synthetic" android:allowBackup="false" android:debuggable="false" android:usesCleartextTraffic="false" android:theme="@android:style/Theme.Material.Light.NoActionBar">
  <activity android:name="app.smartcarconnect.b00syntheticpair.CellularSyntheticActivity" android:exported="true">
   <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
  </activity>
 </application>
</manifest>
'@
[IO.File]::WriteAllText("$WorkRoot\AndroidManifest.xml",$manifest,$enc)
# Reuse known exact SDK/signing driver, compile only the new activity.
$build=[IO.File]::ReadAllText("$owner\Build.ps1")
foreach($needle in @('"$root\src\PhoneQueue.java"','"$root\src\Pairing.java"','TransportActivity.java','SCC-Synthetic-Transport.apk')){
 if(!$build.Contains($needle)){throw 'Expected build driver input missing'}
}
$build=$build.Replace('TransportActivity.java','CellularSyntheticActivity.java').Replace('SCC-Synthetic-Transport.apk','SCC-Cellular-Synthetic.apk')
$build=[regex]::Replace($build,'\s*,\s*"\$root\\src\\(?:PhoneQueue|Pairing)\.java"','')
$build=[regex]::Replace($build,'"\$root\\src\\(?:PhoneQueue|Pairing)\.java"\s*,\s*','')
$build=$build.Replace('"$root\src\CellularSyntheticActivity.java"','"$root\src\CellularSyntheticActivity.java" ,"$root\src\EphemeralFixQueue.java" ,"$root\src\ResilientDelivery.java"')
if($build -notmatch 'EphemeralFixQueue\.java' -or $build -notmatch 'ResilientDelivery\.java'){throw 'Compile input mismatch'}
if($build -match 'PhoneQueue\.java|Pairing\.java|TransportActivity\.java'){throw 'Unexpected compile input'}
[IO.File]::WriteAllText("$WorkRoot\Build.ps1",$build,$enc)
Copy-Item -LiteralPath "$prior\synthetic-debug.jks" -Destination "$WorkRoot\synthetic-debug.jks"
& "$WorkRoot\Build.ps1" -OutputDirectory "$WorkRoot\apk"
$apk="$WorkRoot\apk\SCC-Cellular-Synthetic.apk"
$signer="$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\apksigner.bat"
$oldCert=@(& $signer verify --print-certs "$prior\apk\SCC-Periodic-Trial.apk" | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $oldCert.Count -ne 1){throw 'Prior signer unavailable'}
$newCert=@(& $signer verify --print-certs $apk | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $newCert.Count -ne 1 -or $newCert[0] -ne $oldCert[0]){throw 'Signer mismatch'}
$badging=@(& "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\aapt2.exe" dump badging $apk)
if($LASTEXITCODE -ne 0 -or ($badging -join "\n") -notmatch "package: name='app.smartcarconnect.b00cellularsynthetic'"){throw 'Package mismatch'}
$permissions=@($badging | ForEach-Object {if($_ -match "^uses-permission: name='([^']+)'"){$Matches[1]}} | Sort-Object -Unique)
if($permissions.Count -ne 2 -or 'android.permission.INTERNET' -notin $permissions -or 'android.permission.ACCESS_NETWORK_STATE' -notin $permissions){throw 'Unexpected APK permissions'}
Write-Host 'B00 CELLULAR SYNTHETIC EXACT SIGNER AND INTERNET/NETWORK-STATE ONLY VERIFIED'
Write-Host "B00 MOBILE PROBE APK SHA256=$((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash)"
Write-Host "B00 MOBILE PROBE LOCAL ARTIFACT: $apk"
Write-Host 'B00 NO INSTALL, GPS, NETWORK REQUEST, LISTENER OR HOSTED MUTATION'
