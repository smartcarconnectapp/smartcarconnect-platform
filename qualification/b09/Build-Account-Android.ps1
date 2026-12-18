[CmdletBinding()]
param([switch]$OwnerTrial,[switch]$OwnerTrialDev)
if($OwnerTrialDev -and !$OwnerTrial){throw 'OwnerTrialDev requires OwnerTrial'}
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$stage=Join-Path $env:LOCALAPPDATA ('SCC-B09-INTEGRATED-APK-'+[guid]::NewGuid().ToString('N'))
$dest=Join-Path $stage 'qualification\b01'
[void](New-Item -ItemType Directory -Path $dest -Force)
Copy-Item -LiteralPath (Join-Path $root 'qualification\b01\android') -Destination (Join-Path $dest 'android') -Recurse
$expected=@('AccountPhoneHandoff.java','ProtectedDeviceVault.java','ProtectedTransport.java','ProtectedTrackingActivity.java','AndroidManifest.xml')
foreach($n in $expected){Copy-Item -LiteralPath (Join-Path $PSScriptRoot ('account-android\'+$n)) -Destination (Join-Path $dest 'android') -Force}
if($OwnerTrial){
 foreach($n in 'AccountPhoneHandoff.java','ProtectedDeviceVault.java','ProtectedTransport.java','ProtectedLifecycle.java','ProtectedTrackingActivity.java'){
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot ('owner-android\'+$n)) -Destination (Join-Path $dest 'android') -Force
 }
}
if($OwnerTrialDev){
 foreach($f in 'AndroidManifest.xml','AccountPhoneHandoff.java','ProtectedTransport.java'){
  $path=Join-Path $dest ('android\'+$f)
  $s=[IO.File]::ReadAllText($path).Replace('scc-b09-online-field-staging.onrender.com','smartcarconnect-platform.onrender.com').Replace('scc-b09-integrated-web-staging.vercel.app','smartcarconnect-platform.vercel.app').Replace('/b09/phone-return','/b09/owner-return').Replace('app.smartcarconnect.b09accountcandidate','app.smartcarconnect.b09ownertrial').Replace('SmartCarConnect B09 Integrated TEST','SmartCarConnect Owner Trial')
  [IO.File]::WriteAllText($path,$s,[Text.UTF8Encoding]::new($false))
 }
}
foreach($n in 'Build-Android-Candidate.ps1','check-android-labels.cjs'){Copy-Item -LiteralPath (Join-Path $root ('qualification\b01\'+$n)) -Destination $dest}
Push-Location -LiteralPath $stage
try{
 & (Get-Command pwsh.exe).Source -NoProfile -File (Join-Path $dest 'Build-Android-Candidate.ps1')
 if($LASTEXITCODE){throw 'Integrated Android build failed'}
 $dex=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $dest 'output\dex\classes.dex')))
 $redeem=if($OwnerTrial){'/api/b09/owner-trial/redeem'}else{'/api/b09/account-phone/redeem'}
 $apiHost=if($OwnerTrialDev){'https://smartcarconnect-platform.onrender.com'}else{'https://scc-b09-online-field-staging.onrender.com'}
 $webHost=if($OwnerTrialDev){'https://smartcarconnect-platform.vercel.app'}else{'https://scc-b09-integrated-web-staging.vercel.app'}
 $disallowed=if($OwnerTrialDev){'scc-b09-online-field-staging.onrender.com'}else{'https://smartcarconnect-platform.onrender.com'}
 if(!$dex.Contains($apiHost) -or !$dex.Contains($webHost) -or !$dex.Contains($redeem) -or $dex.Contains($disallowed))
 {throw 'APK escaped the exact endpoint boundary'}
 if($OwnerTrialDev){Write-Output ('B09_OWNER_TRIAL_OUTPUT='+ (Join-Path $dest 'output'))}
 Write-Output ('B09_ACCOUNT_ANDROID_UNSIGNED_SHA256='+((Get-FileHash -LiteralPath (Join-Path $dest 'output\B01-android-unsigned.apk')).Hash.ToLowerInvariant()))
}finally{Pop-Location}
