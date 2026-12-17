# Isolated B00 v0.3 only; never merge. No hosted credentials or real coordinates.
param([Parameter(Mandatory=$true)][string]$DriverRoot)
$ErrorActionPreference='Stop'
function Run([string]$Exe,[string[]]$ArgsList){ & $Exe @ArgsList; if($LASTEXITCODE -ne 0){throw "Native operation failed: $Exe ($LASTEXITCODE)"} }
function Check-Hash($Path,$Hash){if(!(Test-Path -LiteralPath $Path) -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Hash){throw "Exact input mismatch: $Path"}}
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
if((git rev-parse HEAD) -ne 'f7fc0383071c3af437d9ea75e10fb089f21d72ce' -or (git status --porcelain)){throw 'Wrong candidate'}
$adb="$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$raw=@(& $adb devices)
if($LASTEXITCODE -ne 0){throw 'ADB enumeration failed'}
$ids=@($raw | Where-Object {$_ -match '^\S+\s+device\s*$'} | ForEach-Object {($_ -split '\s+')[0]})
$sha=[Security.Cryptography.SHA256]::Create()
try{$selected=@($ids | Where-Object {([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($_))).Replace('-','').ToLowerInvariant()) -eq 'ef30c663395f69445a19e5a6e51fc483eec7c633b18e0c60c8fe499abecb8fbf'})}finally{$sha.Dispose()}
if($selected.Count -ne 1){throw 'Previously selected authorized handset is not connected; no install'}
$serial=$selected[0]
$reverse=@(& $adb -s $serial reverse --list)
if($LASTEXITCODE -ne 0 -or ($reverse -join "`n") -match 'tcp:55433'){throw 'Previous fixture reverse mapping present or unknown; do not overwrite'}
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,55432)
try{$listener.Start()}finally{$listener.Stop()}
$codeFile=Join-Path $env:USERPROFILE 'Downloads\B00-PayloadPairCode.txt'
if(Test-Path -LiteralPath $codeFile){throw 'Prior code file exists; do not overwrite'}
$work=Join-Path ([IO.Path]::GetTempPath()) ('scc-b00-receipt03-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
 # Reconstruct from the previously verified owner-local synthetic sources.
 $sourceRoot=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
 Check-Hash "$sourceRoot\Build.ps1" 'c098a6eef376e2af6bd74aeda029538a9c578a177697bdd0decfd54128257024'
 Check-Hash "$sourceRoot\src\Pairing.java" 'ef74a556e213cb173720a70e1be6e08b0aa98931de89ec36c6563748228bd578'
 New-Item -ItemType Directory -Path "$work\src" | Out-Null
 Copy-Item -LiteralPath "$sourceRoot\src\Pairing.java" -Destination "$work\src\Pairing.java"
 $src=Join-Path $DriverRoot 'qualification\real-location-prep'
 foreach($name in @('PayloadActivity.java','EphemeralFixQueue.java')){
   Copy-Item -LiteralPath "$src\$name" -Destination "$work\src\$name"
 }
 if((git hash-object --no-filters "$work\src\PayloadActivity.java") -ne '2d615d2a4dec1db16583cd7d6a796578fb58ea77' -or (git hash-object --no-filters "$work\src\EphemeralFixQueue.java") -ne '4053cb4609ff45060f1a581c814673b394f6bd34'){throw 'Client source mismatch'}
 $enc=[Text.UTF8Encoding]::new($false)
 $manifest=@'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="app.smartcarconnect.b00payloadtrial" android:versionCode="1" android:versionName="0.1">
 <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="34"/>
 <uses-permission android:name="android.permission.INTERNET"/>
 <application android:label="SCC Synthetic Payload" android:allowBackup="false" android:debuggable="true" android:usesCleartextTraffic="false" android:theme="@android:style/Theme.Material.Light.NoActionBar">
  <activity android:name="app.smartcarconnect.b00syntheticpair.PayloadActivity" android:exported="true">
   <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
  </activity>
 </application>
</manifest>
'@
 [IO.File]::WriteAllText("$work\AndroidManifest.xml",$manifest,$enc)
 $build=[IO.File]::ReadAllText("$sourceRoot\Build.ps1")
 $build=$build.Replace('TransportActivity.java','PayloadActivity.java').Replace('PhoneQueue.java','EphemeralFixQueue.java')
 [IO.File]::WriteAllText("$work\Build.ps1",$build,$enc)
 # Separate debug package; no overwrite of existing installation.
 $pkg='app.smartcarconnect.b00payloadtrial'
 $existing=@(& $adb -s $serial shell pm path $pkg)
 if($existing.Count -ne 0){throw 'Existing payload trial package; preserve it and reconcile before reinstall'}
 & "$work\Build.ps1" -OutputDirectory "$work\apk"
 $apk="$work\apk\SCC-Synthetic-Transport.apk"
 $expected=(Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash
 $badging=@(& "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0\aapt2.exe" dump badging $apk)
 if($LASTEXITCODE -ne 0 -or ($badging -join "`n") -match 'ACCESS_FINE_LOCATION|ACCESS_COARSE_LOCATION|ACCESS_BACKGROUND_LOCATION'){throw 'Location permission prohibited'}
 Run $adb @('-s',$serial,'install',$apk)
 $paths=@(& $adb -s $serial shell pm path $pkg)
 if($LASTEXITCODE -ne 0 -or $paths.Count -ne 1){throw 'Installed package not established'}
 if($paths[0] -match '^package:(/data/app/\S+/base\.apk)$'){$base=$Matches[1]}else{throw 'Unexpected package path'}
 Run $adb @('-s',$serial,'pull',$base,"$work\installed.apk")
 Check-Hash "$work\installed.apk" $expected
 Write-Host "B00 EXACT SYNTHETIC PAYLOAD APK INSTALLED SHA256=$expected"
 Write-Host 'Open SCC Synthetic Payload manually; no GPS permission and no automatic Start'
 $env:B00_DEVICE_SERIAL=$serial
 $env:B00_ADB_PATH=$adb
 $env:B00_LOCAL_PAIR_CODE_FILE=$codeFile
 $env:B00_NATIVE_DRIVER=Join-Path $DriverRoot 'qualification\b00-real-shaped-synthetic.mjs'
 if((git hash-object --no-filters $env:B00_NATIVE_DRIVER) -ne '53c6850d6571d0e0f4da16b100023c98609ee576'){throw 'Exact receipt fixture mismatch'}
 $source=Get-Content -LiteralPath '.\scripts\b00-archive-qualification.ps1' -Raw
 $needle="Pg 'scc' @('-f','prisma/tests/b00-archive-retention-rehearsal.sql')"
 if($source.Split([string[]]@($needle),[StringSplitOptions]::None).Count -ne 2){throw 'Unexpected exact driver body'}
 $replacement=@'
 npm.cmd --prefix apps/api ci --ignore-scripts;Check-Native
 node --check $env:B00_NATIVE_DRIVER;Check-Native
 node $env:B00_NATIVE_DRIVER;Check-Native
 git diff --exit-code -- apps/api/package-lock.json;Check-Native
'@
 & ([scriptblock]::Create($source.Replace($needle,$replacement))) -ExpectedSha 'f7fc0383071c3af437d9ea75e10fb089f21d72ce'
 if($LASTEXITCODE -ne 0){throw 'Native receipt fixture failed'}
}finally{
 foreach($k in @('B00_DEVICE_SERIAL','B00_ADB_PATH','B00_LOCAL_PAIR_CODE_FILE','B00_NATIVE_DRIVER')){Remove-Item -LiteralPath ('Env:'+$k) -ErrorAction SilentlyContinue}
 # Only our source and APK directory; the native driver owns its database cleanup.
 Remove-Item -LiteralPath $work -Recurse -Force
}
