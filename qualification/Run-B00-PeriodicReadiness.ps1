# Build only: no device install, GPS capture, actual fixture launch, or database.
param([Parameter(Mandatory=$true)][string]$DriverRoot,[Parameter(Mandatory=$true)][string]$WorkRoot)
$ErrorActionPreference='Stop'
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
function Hash($p,$h){if(!(Test-Path -LiteralPath $p) -or (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $h){throw 'Exact input mismatch'}}
function Run($exe,[string[]]$argsList){& $exe @argsList;if($LASTEXITCODE -ne 0){throw "Native failure: $exe"}}
$owner=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
Hash "$owner\original\B00-Android-Trial.zip" '63cf0189942d2d3d17a455e3a12b447039ab70e8a19146cc0447958ee9b420e5'
Hash "$owner\src\Pairing.java" 'ef74a556e213cb173720a70e1be6e08b0aa98931de89ec36c6563748228bd578'
Hash "$owner\Build.ps1" 'c098a6eef376e2af6bd74aeda029538a9c578a177697bdd0decfd54128257024'
New-Item -ItemType Directory -Path $WorkRoot,"$WorkRoot\src","$WorkRoot\test-classes" | Out-Null
Expand-Archive -LiteralPath "$owner\original\B00-Android-Trial.zip" -DestinationPath "$WorkRoot\original"
Hash "$WorkRoot\original\B00-Android-Trial\src\TrialService.java" 'c29de9113b1c62ad8190063d5e03814b475eb2e53460c01b3f01f6857b5e6d4c'
Copy-Item -LiteralPath "$owner\src\Pairing.java" -Destination "$WorkRoot\src\Pairing.java"
$src=Join-Path $DriverRoot 'qualification\real-location-prep'
Copy-Item -LiteralPath "$src\EphemeralFixQueue.java" -Destination "$WorkRoot\src\EphemeralFixQueue.java"
if((git hash-object --no-filters "$WorkRoot\src\EphemeralFixQueue.java") -ne '4053cb4609ff45060f1a581c814673b394f6bd34'){throw 'Exact adapter mismatch'}
Copy-Item -LiteralPath "$src\SingleFixGate.java" -Destination "$WorkRoot\src\SingleFixGate.java"
if((git hash-object --no-filters "$WorkRoot\src\SingleFixGate.java") -ne '132df7154056325e83d0b381260c5055e99d799d'){throw 'Exact adapter mismatch'}
Copy-Item -LiteralPath "$src\SingleFixGateTest.java" -Destination "$WorkRoot\src\SingleFixGateTest.java"
if((git hash-object --no-filters "$WorkRoot\src\SingleFixGateTest.java") -ne '776abbe4c4e52d2c47eca3aad2461d0f5bcf48d8'){throw 'Exact adapter mismatch'}
Copy-Item -LiteralPath "$src\V1SingleFixSource.java" -Destination "$WorkRoot\src\V1SingleFixSource.java"
if((git hash-object --no-filters "$WorkRoot\src\V1SingleFixSource.java") -ne 'e42ea7351a116e9d5b2909fc8181b9d327eeaae2'){throw 'Exact adapter mismatch'}
Copy-Item -LiteralPath "$src\PeriodicActivity.java" -Destination "$WorkRoot\src\PeriodicActivity.java"
if((git hash-object --no-filters "$WorkRoot\src\PeriodicActivity.java") -ne '456b76658ac18c039c9918ac5f85df76ab57631a'){throw 'Exact adapter mismatch'}
Copy-Item -LiteralPath "$src\PeriodicPlan.java" -Destination "$WorkRoot\src\PeriodicPlan.java"
if((git hash-object --no-filters "$WorkRoot\src\PeriodicPlan.java") -ne '8e5f7bbdf6b65eacd4b273c037dd20c2b048c334'){throw 'Exact periodic source mismatch'}
Copy-Item -LiteralPath "$src\PeriodicPlanTest.java" -Destination "$WorkRoot\src\PeriodicPlanTest.java"
if((git hash-object --no-filters "$WorkRoot\src\PeriodicPlanTest.java") -ne '61271380e54abc09a340187533e2cb6606ba6915'){throw 'Exact periodic source mismatch'}
Copy-Item -LiteralPath "$src\PeriodicPairWindow.java" -Destination "$WorkRoot\src\PeriodicPairWindow.java"
if((git hash-object --no-filters "$WorkRoot\src\PeriodicPairWindow.java") -ne 'ceb55d8315931a5e2a001b2788c56268e9d5739b'){throw 'Exact pair contract mismatch'}
Copy-Item -LiteralPath "$src\PeriodicPairWindowTest.java" -Destination "$WorkRoot\src\PeriodicPairWindowTest.java"
if((git hash-object --no-filters "$WorkRoot\src\PeriodicPairWindowTest.java") -ne '55de7451364701828c9b7efd3d1819887c9f36c1'){throw 'Exact pair contract mismatch'}
$enc=[Text.UTF8Encoding]::new($false)
$manifest=@'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.smartcarconnect.b00periodic" android:versionCode="2" android:versionName="0.2">
 <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="34"/>
 <uses-permission android:name="android.permission.INTERNET"/>
 <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
 <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
 <application android:label="SCC Periodic Trial" android:allowBackup="false" android:debuggable="true" android:usesCleartextTraffic="false" android:theme="@android:style/Theme.Material.Light.NoActionBar">
  <activity android:name="app.smartcarconnect.b00syntheticpair.PeriodicActivity" android:exported="true">
   <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
  </activity>
 </application>
</manifest>
'@
[IO.File]::WriteAllText("$WorkRoot\AndroidManifest.xml",$manifest,$enc)
$build=[IO.File]::ReadAllText("$owner\Build.ps1")
$build=$build.Replace('TransportActivity.java','PeriodicActivity.java').Replace('"$root\src\PhoneQueue.java"','"$root\src\EphemeralFixQueue.java","$root\src\SingleFixGate.java" ,"$root\src\V1SingleFixSource.java" ,"$root\src\PeriodicPlan.java","$root\src\PeriodicPairWindow.java"').Replace('SCC-Synthetic-Transport.apk','SCC-Periodic-Trial.apk')
[IO.File]::WriteAllText("$WorkRoot\Build.ps1",$build,$enc)
$jdk="$env:ProgramFiles\Android\Android Studio\jbr\bin"
Run "$jdk\javac.exe" @('--release','8','-encoding','UTF-8','-d',"$WorkRoot\test-classes","$WorkRoot\src\PeriodicPlan.java","$WorkRoot\src\PeriodicPlanTest.java")
Run "$jdk\java.exe" @('-cp',"$WorkRoot\test-classes",'app.smartcarconnect.b00qualification.PeriodicPlanTest')
Run "$jdk\javac.exe" @('--release','8','-encoding','UTF-8','-d',"$WorkRoot\test-classes","$WorkRoot\src\PeriodicPairWindow.java","$WorkRoot\src\PeriodicPairWindowTest.java")
Run "$jdk\java.exe" @('-cp',"$WorkRoot\test-classes",'app.smartcarconnect.b00qualification.PeriodicPairWindowTest')
$prior='D:\AWR-Workspace\B00-Periodic-7db1cab672664aba912ebde5ef733f6a'
Hash "$prior\apk\SCC-Periodic-Trial.apk" 'A01A57724E040CB0F4024F0E18197482EF70DDD5DB09A0CDDEE92F8CC13278F5'
# Keep dedicated signer on owner machine; copy only within owner's local work directory.
Copy-Item -LiteralPath "$prior\synthetic-debug.jks" -Destination "$WorkRoot\synthetic-debug.jks"
& "$WorkRoot\Build.ps1" -OutputDirectory "$WorkRoot\apk"
$signer="$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\apksigner.bat"
$oldCert=@(& $signer verify --print-certs "$prior\apk\SCC-Periodic-Trial.apk" | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $oldCert.Count -ne 1){throw 'Prior signer unavailable'}
$newCert=@(& $signer verify --print-certs "$WorkRoot\apk\SCC-Periodic-Trial.apk" | Where-Object {$_ -match '^Signer #1 certificate SHA-256 digest:'})
if($LASTEXITCODE -ne 0 -or $newCert.Count -ne 1 -or $newCert[0] -ne $oldCert[0]){throw 'Signer mismatch; no install'}
Write-Host 'B00 PERIODIC UPDATE SIGNER VERIFIED'
$apk="$WorkRoot\apk\SCC-Periodic-Trial.apk"
$badging=@(& "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\aapt2.exe" dump badging $apk)
if($LASTEXITCODE -ne 0 -or ($badging -join "`n") -match 'ACCESS_BACKGROUND_LOCATION|FOREGROUND_SERVICE_LOCATION'){throw 'Unexpected background permission'}
Write-Host "B00 BUILD ONLY PERIODIC APK SHA256=$((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash)"
Write-Host "B00 LOCAL ARTIFACT: $apk"
Write-Host 'NOT INSTALLED; NO REAL LOCATION CAPTURE OR NETWORK TEST'
