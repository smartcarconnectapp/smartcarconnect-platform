$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$sdk=Join-Path $env:LOCALAPPDATA 'Android\Sdk'
$jdk='C:\Program Files\Android\Android Studio\jbr'
$tools=Join-Path $sdk 'build-tools\36.0.0'
$openssl='C:\Program Files\Git\usr\bin\openssl.exe'
$stage=Join-Path $env:LOCALAPPDATA ('SCC-B09-ONLINE-APK-'+[Guid]::NewGuid().ToString('N'))
$dest=Join-Path $stage 'qualification\b01'
$android=Join-Path $dest 'android'
$utf8=[Text.UTF8Encoding]::new($false,$true)
function Replace-Exactly($file,$old,$new){
 $s=[IO.File]::ReadAllText($file,$utf8)
 if(([regex]::Matches($s,[regex]::Escape($old))).Count -ne 1){throw "Unexpected base file: $([IO.Path]::GetFileName($file))"}
 [IO.File]::WriteAllText($file,$s.Replace($old,$new),$utf8)
}
New-Item -ItemType Directory -Path $dest -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'qualification\b01\android') -Destination $android -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'WifiTrialNetwork.java') -Destination $android
foreach($file in 'Build-Android-Candidate.ps1','check-android-labels.cjs'){
 Copy-Item -LiteralPath (Join-Path $root ('qualification\b01\'+$file)) -Destination $dest
}
$origin="https://scc-b09-online-field-staging.onrender.com"
Replace-Exactly (Join-Path $android 'ProtectedTransport.java') 'https://smartcarconnect-platform.onrender.com' $origin
Replace-Exactly (Join-Path $android 'ProtectedTransport.java') '.openConnection();' '.openConnection(java.net.Proxy.NO_PROXY);'
$a=Join-Path $android 'ProtectedTrackingActivity.java'
Replace-Exactly $a '    private static final String ENROLL_WEB="https://smartcarconnect.vercel.app/";' ''
Replace-Exactly $a '            Uri uri=Uri.parse(ENROLL_WEB+"#b01-pair?ticket="+Uri.encode(code)+"&deviceDigest="+digest);' '            confirmWifiPair(code,digest);'
Replace-Exactly $a '            startActivity(new Intent(Intent.ACTION_VIEW,uri));' ''
Replace-Exactly $a '        enroll.setOnClickListener(v->openPairing());' @'
        enroll.setText("จับคู่โทรศัพท์ทดสอบ");
        enroll.setOnClickListener(v->openPairing());
        Button wifiCheck=new Button(this);
        wifiCheck.setText("ตรวจการเชื่อมต่อ Mobile HTTPS");
        layout.addView(wifiCheck);
        wifiCheck.setOnClickListener(v->{
            wifiCheck.setEnabled(false);
            new Thread(()->{
                String outcome=WifiTrialNetwork.check();
                main.post(()->{
                    wifiCheck.setEnabled(true);
                    new AlertDialog.Builder(this).setMessage("READY".equals(outcome)?
                        "เชื่อมต่อระบบทดสอบผ่าน Mobile HTTPS แล้ว ยังไม่ได้เปิด GPS":
                        "ยังเชื่อมต่อระบบทดสอบไม่ได้ กรุณาเช็ก Mobile HTTPS แล้วลองใหม่ ("+outcome+")")
                        .setPositiveButton("ตกลง",null).show();
                });
            }).start();
        });
'@
Replace-Exactly $a '    private void checkEnrollment(boolean explicit){' @'
    private void confirmWifiPair(String code,String digest) {
        new AlertDialog.Builder(this)
            .setMessage("จับคู่โทรศัพท์ส่วนตัวเพื่อทดสอบตำแหน่งเฉพาะเมื่อกดเริ่มงาน ข้อมูลอยู่ในระบบทดสอบแยกและจะถูกล้างเมื่อจบการทดสอบ")
            .setNegativeButton("ยกเลิก",null)
            .setPositiveButton("ยืนยันจับคู่โทรศัพท์ทดสอบ",(d,w)->new Thread(()->{
                boolean ok=false;
                try { ok=WifiTrialNetwork.request("/fixture/pair",new JSONObject().put("ticket",code)
                    .put("deviceDigest",digest).put("acceptWorkLocationConsent",true)); }
                catch(Exception ignored){}
                final boolean paired=ok;
                main.post(()->{
                    if(paired){checkEnrollment(true);}
                    else {
                        new AlertDialog.Builder(this).setMessage("จับคู่ไม่สำเร็จ กรุณาตรวจรหัสทดสอบ")
                            .setPositiveButton("ตกลง",null).show();
                    }
                });
            }).start()).show();
    }
    private void checkEnrollment(boolean explicit){
'@
$m=Join-Path $android 'AndroidManifest.xml'
Replace-Exactly $m 'package="app.smartcarconnect.b01candidate"' 'package="app.smartcarconnect.b09onlinefield"'
Replace-Exactly $m 'SmartCarConnect B01 DEV' 'SmartCarConnect B09 Mobile HTTPS DIRECT TEST'
$build=Join-Path $dest 'Build-Android-Candidate.ps1'
$checker=Join-Path $dest 'check-android-labels.cjs'
Push-Location -LiteralPath $stage
try{
 $env:JAVA_HOME=$jdk
 $env:ANDROID_SDK_ROOT=$sdk
 & $build
 $out=Join-Path $dest 'output'
 $dex=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes((Join-Path $out 'dex\classes.dex')))
 if($dex -match 'smartcarconnect-platform\.onrender\.com|vercel\.app|supabase\.co' -or -not $dex.Contains($origin)){throw 'Unexpected compiled endpoint'}
 $aligned=Join-Path $out 'B09-wifi-aligned.apk'
 $signed=Join-Path $stage 'SmartCarConnect-B09-Online.apk'
 $key=Join-Path $stage 'ephemeral.jks'
 $env:SCC_B09_SIGN_PASSWORD=[Guid]::NewGuid().ToString('N')
 try{
  & "$jdk\bin\keytool.exe" -genkeypair -keystore $key -storetype PKCS12 -storepass:env SCC_B09_SIGN_PASSWORD -alias scc-b09-wifi -keyalg RSA -keysize 2048 -validity 30 -dname 'CN=SmartCarConnect B09 WiFi Local Trial' 2>&1 | Out-Host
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
 if($LASTEXITCODE -ne 0 -or -not ($badge -match "package: name='app.smartcarconnect.b09onlinefield'")){throw 'Test package isolation failed'}
 $sha=(Get-FileHash -LiteralPath $signed -Algorithm SHA256).Hash.ToLowerInvariant()
 Write-Output "B09_ONLINE_APK_VERIFIED sha256=$sha"
 Write-Output "APK_PATH=$signed"
}finally{Pop-Location}
