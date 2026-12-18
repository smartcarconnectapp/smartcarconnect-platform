[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$stage=Join-Path $env:LOCALAPPDATA ('SCC-B09-INTEGRATED-APK-'+[guid]::NewGuid().ToString('N'))
$dest=Join-Path $stage 'qualification\b01'
[void](New-Item -ItemType Directory -Path $dest -Force)
Copy-Item -LiteralPath (Join-Path $root 'qualification\b01\android') -Destination (Join-Path $dest 'android') -Recurse
$expected=@('AccountPhoneHandoff.java','ProtectedDeviceVault.java','ProtectedTransport.java','ProtectedTrackingActivity.java','AndroidManifest.xml')
foreach($n in $expected){Copy-Item -LiteralPath (Join-Path $PSScriptRoot ('account-android\'+$n)) -Destination (Join-Path $dest 'android') -Force}
foreach($n in 'Build-Android-Candidate.ps1','check-android-labels.cjs'){Copy-Item -LiteralPath (Join-Path $root ('qualification\b01\'+$n)) -Destination $dest}
Push-Location -LiteralPath $stage
try{
 & (Get-Command pwsh.exe).Source -NoProfile -File (Join-Path $dest 'Build-Android-Candidate.ps1')
 if($LASTEXITCODE){throw 'Integrated Android build failed'}
 $dex=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $dest 'output\dex\classes.dex')))
 if(!$dex.Contains('https://scc-b09-online-field-staging.onrender.com') -or
    !$dex.Contains('https://scc-b09-integrated-web-staging.vercel.app') -or
    !$dex.Contains('/api/b09/account-phone/redeem') -or $dex.Contains('https://smartcarconnect-platform.onrender.com'))
 {throw 'Integrated APK escaped the staging endpoint boundary'}
 Write-Output ('B09_ACCOUNT_ANDROID_UNSIGNED_SHA256='+((Get-FileHash -LiteralPath (Join-Path $dest 'output\B01-android-unsigned.apk')).Hash.ToLowerInvariant()))
}finally{Pop-Location}
