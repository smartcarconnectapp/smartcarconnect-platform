# B00 owner-authorized one actual GPS fix; disposable USB/HTTPS native fixture only. Never merge.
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
$codeFile=Join-Path $env:USERPROFILE 'Downloads\B00-SingleFixPairCode.txt'
if(Test-Path -LiteralPath $codeFile){throw 'Prior code file exists; do not overwrite'}
$work=Join-Path ([IO.Path]::GetTempPath()) ('scc-b00-singlefix-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
 # Exact build from §70; no rebuild, no automatic launch or permission grant.
 $pkg='app.smartcarconnect.b00singlefix'
 $apk='D:\AWR-Workspace\B00-SingleFix-Readiness-13d739f5a8de48a6b676b87bacacccfc\apk\SCC-Single-Fix-Trial.apk'
 $expected='7E296D8DF22828E02EF0BD28BE3B16005BF16A256E99BA002C1638C165559A87'
 Check-Hash $apk $expected
 $paths=@(& $adb -s $serial shell pm path $pkg)
 if($paths.Count -eq 0){
   Run $adb @('-s',$serial,'install',$apk)
   $paths=@(& $adb -s $serial shell pm path $pkg)
 }
 if($LASTEXITCODE -ne 0 -or $paths.Count -ne 1){throw 'Exact installed APK not established'}
 if($paths[0] -match '^package:(/data/app/\S+/base\.apk)$'){$base=$Matches[1]}else{throw 'Unexpected package path'}
 Run $adb @('-s',$serial,'pull',$base,"$work\installed.apk")
 Check-Hash "$work\installed.apk" $expected
 Write-Host 'B00 EXACT SINGLE-FIX APK INSTALLED; OWNER CONSENT AND START REQUIRED'
 $env:B00_SINGLE_FIX_AUTHORITY='OWNER_APPROVED_SINGLE_FIX_ISOLATED_USB'
 $env:B00_DEVICE_SERIAL=$serial
 $env:B00_ADB_PATH=$adb
 $env:B00_LOCAL_PAIR_CODE_FILE=$codeFile
 $env:B00_NATIVE_DRIVER=Join-Path $DriverRoot 'qualification\b00-actual-single-fix.mjs'
 if((git hash-object --no-filters $env:B00_NATIVE_DRIVER) -ne '3114893584e4262bda0a12463234bf5960dda588'){throw 'Exact receipt fixture mismatch'}
 $source=Get-Content -LiteralPath '.\scripts\b00-archive-qualification.ps1' -Raw
 if((git hash-object --no-filters '.\scripts\b00-archive-qualification.ps1') -ne 'c5dd252d17845c9cb84f4ef07f2cfd903d94ac42'){throw 'Exact native driver mismatch'}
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
 foreach($k in @('B00_DEVICE_SERIAL','B00_ADB_PATH','B00_LOCAL_PAIR_CODE_FILE','B00_NATIVE_DRIVER','B00_SINGLE_FIX_AUTHORITY')){Remove-Item -LiteralPath ('Env:'+$k) -ErrorAction SilentlyContinue}
 # Only our source and APK directory; the native driver owns its database cleanup.
 Remove-Item -LiteralPath $work -Recurse -Force
}
