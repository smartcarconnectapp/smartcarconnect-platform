# Build-only separate encrypted periodic GPS APK. No install or request.
param([Parameter(Mandatory=$true)][string]$DriverRoot,[Parameter(Mandatory=$true)][string]$WorkRoot)
$ErrorActionPreference='Stop'
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
function Hash($p,$h){if(!(Test-Path -LiteralPath $p) -or (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $h){throw 'Exact input mismatch'}}
$owner=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
Hash "$owner\Build.ps1" 'c098a6eef376e2af6bd74aeda029538a9c578a177697bdd0decfd54128257024'
$prior='D:\AWR-Workspace\B00-Periodic-4079a0fa3e2446a4b6b217be2fd3d995'
Hash "$prior\apk\SCC-Periodic-Trial.apk" '0DA18D960050825D9114B39BEDDB154D7C8952A31A855D4843CE8582B1750C51'
Hash 'D:\AWR-Workspace\B00-Private-LAN-Readiness-6d80096e769d47e8bae96d362e7dfce6\apk\SCC-Private-WiFi-Trial.apk' '790AC03E56001B9448DC4542DFFD8A922F35CE8DCFB9AE8499908B09DBF586E4'
Hash 'D:\AWR-Workspace\B00-Mobile-Internet-Readiness-eadd64f54f514f36a5bf18a4a7081583\apk\SCC-Mobile-Internet-Probe.apk' 'FA05E869152B8A7D62EC339820860878826D0BE5C95C387B94E86B47870874B1'
Hash 'D:\AWR-Workspace\B00-Cellular-Synthetic-Readiness-07d2c43184e041868191919002b133b7\apk\SCC-Cellular-Synthetic.apk' '7626715040EFFE9F291F350B76E5FC2476015CA638836BCF8CD5586C6E65B076'
New-Item -ItemType Directory -Path $WorkRoot,"$WorkRoot\src" | Out-Null
$inputs=@(
 @{p='mobile-internet-prep\CellularGpsCrypto.java';n='CellularGpsCrypto.java';h='ffda8d1c6d099acde6de40ac19b8a9f77fa3b3c1'},
 @{p='real-location-prep\LanFixSource.java';n='LanFixSource.java';h='dbd94c9cf8bd62ecc0b2a26519d9623e633dd16e'},
 @{p='real-location-prep\SingleFixGate.java';n='SingleFixGate.java';h='132df7154056325e83d0b381260c5055e99d799d'}
)
foreach($inputFile in $inputs){
 $dest=Join-Path "$WorkRoot\src" $inputFile.n
 Copy-Item -LiteralPath (Join-Path "$DriverRoot\qualification" $inputFile.p) -Destination $dest
 if((git hash-object --no-filters $dest) -ne $inputFile.h){throw 'Exact GPS/encryption source mismatch'}
}
Copy-Item -LiteralPath "$DriverRoot\qualification\mobile-internet-prep\CellularPeriodicActivity.java" -Destination "$WorkRoot\src\CellularPeriodicActivity.java"
Copy-Item -LiteralPath "$DriverRoot\qualification\mobile-internet-prep\CellularPeriodicService.java" -Destination "$WorkRoot\src\CellularPeriodicService.java"
Copy-Item -LiteralPath "$DriverRoot\qualification\real-location-prep\PeriodicPlan.java" -Destination "$WorkRoot\src\PeriodicPlan.java"
foreach($name in @('CellularPeriodicActivity.java','CellularPeriodicService.java','PeriodicPlan.java')){
 $rel=if($name -eq 'PeriodicPlan.java'){'qualification/real-location-prep/'+$name}else{'qualification/mobile-internet-prep/'+$name}
 $expected=git -C $DriverRoot rev-parse "HEAD:$rel"
 if((git hash-object --no-filters "$WorkRoot\src\$name") -ne $expected){throw 'Exact periodic input mismatch'}
}
Copy-Item -LiteralPath "$DriverRoot\qualification\real-location-prep\EphemeralFixQueue.java" -Destination "$WorkRoot\src\EphemeralFixQueue.java"
Copy-Item -LiteralPath "$DriverRoot\qualification\internet-prep\ResilientDelivery.java" -Destination "$WorkRoot\src\ResilientDelivery.java"
if((git hash-object --no-filters "$WorkRoot\src\EphemeralFixQueue.java") -ne '4053cb4609ff45060f1a581c814673b394f6bd34' -or (git hash-object --no-filters "$WorkRoot\src\ResilientDelivery.java") -ne '3a3a7ea2235f0fb6dc3becaca49d68a1a6b0dbde'){throw 'Exact retry sources mismatch'}
$enc=[Text.UTF8Encoding]::new($false)
$manifest=@'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.smartcarconnect.b00cellularperiodic" android:versionCode="2" android:versionName="0.2">
 <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="34"/>
 <uses-permission android:name="android.permission.INTERNET"/>
 <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
 <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
 <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
 <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
 <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
 <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
 <uses-permission android:name="android.permission.WAKE_LOCK"/>
 <application android:label="SCC Cellular GPS 0.2" android:allowBackup="false" android:debuggable="false" android:usesCleartextTraffic="false" android:theme="@android:style/Theme.Material.Light.NoActionBar">
  <activity android:name="app.smartcarconnect.b00syntheticpair.CellularPeriodicActivity" android:exported="true">
   <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
  </activity>
  <service android:name="app.smartcarconnect.b00syntheticpair.CellularPeriodicService" android:exported="false" android:foregroundServiceType="location" android:stopWithTask="false"/>
 </application>
</manifest>
'@
[IO.File]::WriteAllText("$WorkRoot\AndroidManifest.xml",$manifest,$enc)
# Reuse known exact SDK/signing driver, compile only the new activity.
$build=[IO.File]::ReadAllText("$owner\Build.ps1")
foreach($needle in @('"$root\src\PhoneQueue.java"','"$root\src\Pairing.java"','TransportActivity.java','SCC-Synthetic-Transport.apk')){
 if(!$build.Contains($needle)){throw 'Expected build driver input missing'}
}
$build=$build.Replace('TransportActivity.java','CellularPeriodicActivity.java').Replace('SCC-Synthetic-Transport.apk','SCC-Cellular-GPS-0.2.apk')
$build=[regex]::Replace($build,'\s*,\s*"\$root\\src\\(?:PhoneQueue|Pairing)\.java"','')
$build=[regex]::Replace($build,'"\$root\\src\\(?:PhoneQueue|Pairing)\.java"\s*,\s*','')
$build=$build.Replace('"$root\src\CellularPeriodicActivity.java"','"$root\src\CellularPeriodicActivity.java" ,"$root\src\EphemeralFixQueue.java" ,"$root\src\ResilientDelivery.java" ,"$root\src\CellularGpsCrypto.java" ,"$root\src\LanFixSource.java" ,"$root\src\SingleFixGate.java" ,"$root\src\CellularPeriodicService.java" ,"$root\src\PeriodicPlan.java"')
if($build -notmatch 'EphemeralFixQueue\.java' -or $build -notmatch 'ResilientDelivery\.java' -or $build -notmatch 'CellularGpsCrypto\.java' -or $build -notmatch 'LanFixSource\.java' -or $build -notmatch 'SingleFixGate\.java'){throw 'Compile input mismatch'}
if($build -match 'PhoneQueue\.java|Pairing\.java|TransportActivity\.java'){throw 'Unexpected compile input'}
[IO.File]::WriteAllText("$WorkRoot\Build.ps1",$build,$enc)
Copy-Item -LiteralPath "$prior\synthetic-debug.jks" -Destination "$WorkRoot\synthetic-debug.jks"
& "$WorkRoot\Build.ps1" -OutputDirectory "$WorkRoot\apk"
$apk="$WorkRoot\apk\SCC-Cellular-GPS-0.2.apk"
$signer="$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\apksigner.bat"
$oldCert=@(& $signer verify --print-certs "$prior\apk\SCC-Periodic-Trial.apk" | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $oldCert.Count -ne 1){throw 'Prior signer unavailable'}
$newCert=@(& $signer verify --print-certs $apk | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $newCert.Count -ne 1 -or $newCert[0] -ne $oldCert[0]){throw 'Signer mismatch'}
$badging=@(& "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\aapt2.exe" dump badging $apk)
if($LASTEXITCODE -ne 0 -or ($badging -join "\n") -notmatch "package: name='app.smartcarconnect.b00cellularperiodic'"){throw 'Package mismatch'}
$permissions=@($badging | ForEach-Object {if($_ -match "^uses-permission: name='([^']+)'"){$Matches[1]}} | Sort-Object -Unique)
if($permissions.Count -ne 8 -or 'android.permission.INTERNET' -notin $permissions -or 'android.permission.ACCESS_NETWORK_STATE' -notin $permissions -or 'android.permission.ACCESS_FINE_LOCATION' -notin $permissions -or 'android.permission.ACCESS_COARSE_LOCATION' -notin $permissions -or 'android.permission.FOREGROUND_SERVICE' -notin $permissions -or 'android.permission.FOREGROUND_SERVICE_LOCATION' -notin $permissions -or 'android.permission.POST_NOTIFICATIONS' -notin $permissions -or 'android.permission.WAKE_LOCK' -notin $permissions){throw 'Unexpected APK permissions'}
Write-Host 'B00 CELLULAR GPS EXACT SIGNER AND VISIBLE FOREGROUND LOCATION / INTERNET / NETWORK-STATE / BOUNDED WAKE LOCK VERIFIED'
Write-Host "B00 CELLULAR GPS APK SHA256=$((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash)"
Write-Host "B00 CELLULAR GPS LOCAL ARTIFACT: $apk"
Write-Host 'B00 NO INSTALL, GPS, NETWORK REQUEST, LISTENER OR HOSTED MUTATION'
