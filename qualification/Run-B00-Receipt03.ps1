# Isolated B00 v0.3 only; never merge. No hosted credentials or real coordinates.
param([Parameter(Mandatory=$true)][string]$DriverRoot)
$ErrorActionPreference='Stop'
function Run([string]$Exe,[string[]]$ArgsList){ & $Exe @ArgsList; if($LASTEXITCODE -ne 0){throw "Native operation failed: $Exe ($LASTEXITCODE)"} }
function Check-Hash($Path,$Hash){if(!(Test-Path -LiteralPath $Path) -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Hash){throw "Exact input mismatch: $Path"}}
if($env:RUNNER_NAME -ne 'SmartCar'){throw 'Wrong runner'}
if((git rev-parse HEAD) -ne 'f7fc0383071c3af437d9ea75e10fb089f21d72ce' -or (git status --porcelain)){throw 'Wrong candidate'}
$ownerRoot=Join-Path $env:USERPROFILE 'Downloads\B00-Android-Synthetic-Pair'
$files=@{
 'AndroidManifest.xml'='24134456d02552bb487c9fc4d50353a94f858779eec629f965ed1b3128473582'
 'Build.ps1'='c098a6eef376e2af6bd74aeda029538a9c578a177697bdd0decfd54128257024'
 'src\Pairing.java'='ef74a556e213cb173720a70e1be6e08b0aa98931de89ec36c6563748228bd578'
 'src\PhoneQueue.java'='6c0af0fadf9310c63ed33d352190967eb2561cd18dfe8155f15bc60d6d28131a'
 'src\TransportActivity.java'='91489d3d4340f1fd1bbdce9f3f4a8c83b7a444a049a3e6663e57368f231113d6'
 'original\B00-Android-Trial.zip'='63cf0189942d2d3d17a455e3a12b447039ab70e8a19146cc0447958ee9b420e5'
}
foreach($rel in $files.Keys){Check-Hash (Join-Path $ownerRoot $rel) $files[$rel]}
$key=Join-Path $ownerRoot 'synthetic-debug.jks'
if(!(Test-Path -LiteralPath $key)){throw 'Existing dedicated debug signer required'}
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
New-Item -ItemType Directory -Path "$work","$work\src","$work\original" | Out-Null
try {
 foreach($rel in $files.Keys){Copy-Item -LiteralPath (Join-Path $ownerRoot $rel) -Destination (Join-Path $work $rel)}
 Copy-Item -LiteralPath $key -Destination "$work\synthetic-debug.jks"
 $enc=[Text.UTF8Encoding]::new($false)
 $queue="$work\src\PhoneQueue.java"
 $q=[IO.File]::ReadAllText($queue)
 $old='\\s*}\\s*';$new='\\s*\\}\\s*'
 if($q.Split([string[]]@($old),[StringSplitOptions]::None).Count -ne 2){throw 'Unexpected receipt expression'}
 [IO.File]::WriteAllText($queue,$q.Replace($old,$new),$enc)
 Check-Hash $queue 'dce714740efb60b18222a1503e3917cd5ce3cdffd9e41bba5e35de2b4afda9d2'
 $manifest="$work\AndroidManifest.xml"
 $m=[IO.File]::ReadAllText($manifest)
 [IO.File]::WriteAllText($manifest,$m.Replace('versionCode="2" android:versionName="0.2"','versionCode="3" android:versionName="0.3"'),$enc)
 Check-Hash $manifest 'ccebcb304bac5bd3f48a4c76bfc6cb2590d46e5968eff0add0ced6aa47659a79'
 & "$work\Build.ps1" -OutputDirectory "$work\apk"
 $apk="$work\apk\SCC-Synthetic-Transport.apk"
 if(!(Test-Path -LiteralPath $apk)){throw 'APK absent'}
 Run $adb @('-s',$serial,'install','-r',$apk)
 Run $adb @('-s',$serial,'shell','am','start','-W','-n','app.smartcarconnect.b00syntheticpair/.TransportActivity')
 Write-Host 'B00 APK 0.3 INSTALLED AND LAUNCH REQUESTED'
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
