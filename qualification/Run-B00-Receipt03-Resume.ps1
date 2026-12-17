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
$codeFile=Join-Path $env:USERPROFILE 'Downloads\B00-PairCode-0.3.txt'
if(Test-Path -LiteralPath $codeFile){throw 'Prior code file exists; do not overwrite'}
$work=Join-Path ([IO.Path]::GetTempPath()) ('scc-b00-receipt03-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
 # Adopt the already installed, exact v0.3 APK from run50043953465.
 # Read ONLY this synthetic package; never access private app data.
 $pkg='app.smartcarconnect.b00syntheticpair'
 $paths=@(& $adb -s $serial shell pm path $pkg)
 if($LASTEXITCODE -ne 0 -or $paths.Count -ne 1){throw 'Exact installed base APK not established'}
 if($paths[0] -match '^package:(/data/app/\S+/base\.apk)
 Run $adb @('-s',$serial,'pull',$base,"$work\installed.apk")
 Check-Hash "$work\installed.apk" '656C0DE22F2A8FD4D1A1F33993A7FAB4639CDD51A1BAC925D55A46F9BBB85F46'
 Write-Host 'EXACT INSTALLED APK 0.3 VERIFIED — reuse prior build and installation'
 # No am start -W or any launch wait. Owner opens installed app and explicitly starts.
 $env:B00_DEVICE_SERIAL=$serial
 $env:B00_ADB_PATH=$adb
 $env:B00_LOCAL_PAIR_CODE_FILE=$codeFile
 $env:B00_NATIVE_DRIVER=Join-Path $DriverRoot 'qualification\b00-phone-pair-ack-localcode.mjs'
 if((git hash-object --no-filters $env:B00_NATIVE_DRIVER) -ne '6029aa481a96688043488ec39fc61469e8abf27a'){throw 'Exact receipt fixture mismatch'}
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
){$base=$Matches[1]}else{throw 'Unexpected installed package path'}
 Run $adb @('-s',$serial,'pull',$base,"$work\installed.apk")
 Check-Hash "$work\installed.apk" '656C0DE22F2A8FD4D1A1F33993A7FAB4639CDD51A1BAC925D55A46F9BBB85F46'
 Write-Host 'EXACT INSTALLED APK 0.3 VERIFIED — reuse prior build and installation'
 # No am start -W or any launch wait. Owner opens installed app and explicitly starts.
 $env:B00_DEVICE_SERIAL=$serial
 $env:B00_ADB_PATH=$adb
 $env:B00_LOCAL_PAIR_CODE_FILE=$codeFile
 $env:B00_NATIVE_DRIVER=Join-Path $DriverRoot 'qualification\b00-phone-pair-ack-localcode.mjs'
 if((git hash-object --no-filters $env:B00_NATIVE_DRIVER) -ne '6029aa481a96688043488ec39fc61469e8abf27a'){throw 'Exact receipt fixture mismatch'}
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
