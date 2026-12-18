param()
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$sdk=Join-Path $env:LOCALAPPDATA 'Android\Sdk'
$jdk='C:\Program Files\Android\Android Studio\jbr'
$tools=Join-Path $sdk 'build-tools\36.0.0'
$stage=Join-Path $env:LOCALAPPDATA ('SCC-B09-USB-APK-'+[Guid]::NewGuid().ToString('N'))
$dest=Join-Path $stage 'qualification\b01'
$android=Join-Path $dest 'android'
$utf8=[Text.UTF8Encoding]::new($false,$true)
function Replace-Exactly($file,$old,$new) {
 $s=[IO.File]::ReadAllText($file,$utf8)
 if(([regex]::Matches($s,[regex]::Escape($old))).Count -ne 1){throw "Unexpected base file: $([IO.Path]::GetFileName($file))"}
 [IO.File]::WriteAllText($file,$s.Replace($old,$new),$utf8)
}
New-Item -ItemType Directory -Path $dest -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'qualification\b01\android') -Destination $android -Recurse
foreach($file in 'Build-Android-Candidate.ps1','check-android-labels.cjs'){
 Copy-Item -LiteralPath (Join-Path $root ('qualification\b01\'+$file)) -Destination $dest
}
$origin='http://127.0.0.1:27841'
$t=Join-Path $android 'ProtectedTransport.java'
Replace-Exactly $t 'https://smartcarconnect-platform.onrender.com' $origin
$transportSource=[IO.File]::ReadAllText($t,$utf8)
if(([regex]::Matches($transportSource,'HttpsURLConnection')).Count -ne 4){throw 'Transport assumptions changed'}
[IO.File]::WriteAllText($t,$transportSource.Replace('javax.net.ssl.HttpsURLConnection','java.net.HttpURLConnection').Replace('HttpsURLConnection','HttpURLConnection'),$utf8)
Replace-Exactly (Join-Path $android 'ProtectedTrackingActivity.java') 'https://smartcarconnect.vercel.app/' ($origin+'/')
$m=Join-Path $android 'AndroidManifest.xml'
Replace-Exactly $m 'package="app.smartcarconnect.b01candidate"' 'package="app.smartcarconnect.b09usbtrial"'
Replace-Exactly $m 'SmartCarConnect B01 DEV' 'SmartCarConnect B09 USB TEST'
Replace-Exactly $m 'android:usesCleartextTraffic="false"' 'android:usesCleartextTraffic="false" android:networkSecurityConfig="@xml/usb_trial_network"'
$xml=Join-Path $dest 'res\xml'
New-Item -ItemType Directory -Path $xml -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $xml 'usb_trial_network.xml'),'<network-security-config><base-config cleartextTrafficPermitted="false"/><domain-config cleartextTrafficPermitted="true"><domain includeSubdomains="false">127.0.0.1</domain></domain-config></network-security-config>',$utf8)
$build=Join-Path $dest 'Build-Android-Candidate.ps1'
Replace-Exactly $build '& "$build\aapt2.exe" link -o' '& "$build\aapt2.exe" compile --dir "qualification/b01/res" -o "$out/resources.zip"; if($LASTEXITCODE -ne 0){throw "Candidate resource compilation failed"}; & "$build\aapt2.exe" link "$out/resources.zip" -o'
Push-Location -LiteralPath $stage
try{
 $env:JAVA_HOME=$jdk
 $env:ANDROID_SDK_ROOT=$sdk
 & $build
 $out=Join-Path $dest 'output'
 $dex=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $out 'dex\classes.dex')))
 if($dex -match 'onrender\.com|vercel\.app|supabase\.co' -or -not $dex.Contains($origin)){throw 'Unexpected compiled endpoint'}
 $aligned=Join-Path $out 'B09-usb-aligned.apk'
 $signed=Join-Path $stage 'SmartCarConnect-B09-USB.apk'
 $key=Join-Path $stage 'ephemeral.jks'
 $env:SCC_B09_SIGN_PASSWORD=[Guid]::NewGuid().ToString('N')
 try{
  & "$jdk\bin\keytool.exe" -genkeypair -keystore $key -storetype PKCS12 -storepass:env SCC_B09_SIGN_PASSWORD -alias scc-b09-usb -keyalg RSA -keysize 2048 -validity 30 -dname 'CN=SmartCarConnect B09 USB Local Trial' 2>&1 | Out-Host
  if($LASTEXITCODE -ne 0){throw 'Test signing key generation failed'}
  & "$tools\zipalign.exe" -f 4 (Join-Path $out 'B01-android-unsigned.apk') $aligned
  if($LASTEXITCODE -ne 0){throw 'APK alignment failed'}
  & "$tools\apksigner.bat" sign --ks $key --ks-pass env:SCC_B09_SIGN_PASSWORD --out $signed $aligned
  if($LASTEXITCODE -ne 0){throw 'APK signing failed'}
  & "$tools\apksigner.bat" verify --verbose $signed
  if($LASTEXITCODE -ne 0){throw 'Signature verification failed'}
 } finally {
  Remove-Item Env:SCC_B09_SIGN_PASSWORD -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $key -Force -ErrorAction SilentlyContinue
 }
 $badge=& "$tools\aapt2.exe" dump badging $signed
 if($LASTEXITCODE -ne 0 -or -not ($badge -match "package: name='app.smartcarconnect.b09usbtrial'")){throw 'Test package isolation failed'}
 $sha=(Get-FileHash -LiteralPath $signed -Algorithm SHA256).Hash.ToLowerInvariant()
 Write-Output "B09_USB_APK_VERIFIED package=app.smartcarconnect.b09usbtrial host=127.0.0.1 port=27841 sha256=$sha"
 Write-Output "APK_PATH=$signed"
}finally{Pop-Location}
