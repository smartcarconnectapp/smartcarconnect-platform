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
 foreach($n in 'AccountPhoneHandoff.java','ProtectedDeviceVault.java','ProtectedTransport.java','ProtectedLifecycle.java','ProtectedTrackingActivity.java','DurableDeviceRenewal.java'){
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot ('owner-android\'+$n)) -Destination (Join-Path $dest 'android') -Force
 }
}
if($OwnerTrialDev){
 Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'owner-android\ProtectedTrackingService.java') -Destination (Join-Path $dest 'android\ProtectedTrackingService.java') -Force
 foreach($f in 'AndroidManifest.xml','AccountPhoneHandoff.java','ProtectedTransport.java'){
  $path=Join-Path $dest ('android\'+$f)
  $s=[IO.File]::ReadAllText($path).Replace('scc-b09-online-field-staging.onrender.com','smartcarconnect-platform.onrender.com').Replace('scc-b09-integrated-web-staging.vercel.app','smartcarconnect-platform.vercel.app').Replace('/b09/phone-return','/b09/owner-return').Replace('app.smartcarconnect.b09accountcandidate','app.smartcarconnect.b09ownertrial').Replace('SmartCarConnect B09 Integrated TEST','SmartCarConnect')
  [IO.File]::WriteAllText($path,$s,[Text.UTF8Encoding]::new($false))
 }
 # The DEV owner bridge opens only from the existing web UI or its own GPS notification.
 # Isolated staging and non-owner builds keep their original manifest and launcher.
 $manifestPath=Join-Path $dest 'android\AndroidManifest.xml'
 $manifest=[xml][IO.File]::ReadAllText($manifestPath)
 $androidNamespace='http://schemas.android.com/apk/res/android'
 $manager=[Xml.XmlNamespaceManager]::new($manifest.NameTable)
 $manager.AddNamespace('android',$androidNamespace)
 [void]$manifest.DocumentElement.SetAttribute('versionCode',$androidNamespace,'6')
 [void]$manifest.DocumentElement.SetAttribute('versionName',$androidNamespace,'0.6-durable-verify-dev')
 $activity=$manifest.SelectSingleNode('/manifest/application/activity[@android:name="app.smartcarconnect.b00syntheticpair.ProtectedTrackingActivity"]',$manager)
 if($null -eq $activity){throw 'Owner DEV bridge activity missing'}
 $launcher=$activity.SelectNodes('intent-filter[action[@android:name="android.intent.action.MAIN"] and category[@android:name="android.intent.category.LAUNCHER"]]',$manager)
 if($launcher.Count -ne 1){throw 'Expected exactly one original launcher filter'}
 [void]$activity.RemoveChild($launcher[0])
 $callback=$activity.SelectSingleNode('intent-filter[@android:autoVerify="true"][data[@android:scheme="https" and @android:host="smartcarconnect-platform.onrender.com" and @android:path="/b09/owner-return"]]',$manager)
 if($null -eq $callback){throw 'Verified owner callback missing'}
 $ownerOpen=$callback.CloneNode($true)
 [void]$ownerOpen.SelectSingleNode('data').SetAttribute('path',$androidNamespace,'/b09/owner-open')
 [void]$activity.AppendChild($ownerOpen)
 $manifest.Save($manifestPath)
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
