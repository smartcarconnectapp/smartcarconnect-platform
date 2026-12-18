$ErrorActionPreference='Stop';$jdk=if($env:JAVA_HOME){$env:JAVA_HOME}else{'C:\Program Files\Android\Android Studio\jbr'};$sdk=if($env:ANDROID_SDK_ROOT){$env:ANDROID_SDK_ROOT}else{Join-Path $env:LOCALAPPDATA 'Android\Sdk'};$jar=Join-Path $sdk 'platforms\android-37.0\android.jar';$build=Join-Path $sdk 'build-tools\36.0.0';$classes=Join-Path (Get-Location).Path 'qualification/b01/output/classes';$out=Split-Path $classes -Parent
foreach($path in "$jdk\bin\javac.exe","$jdk\bin\jar.exe","$build\d8.bat","$build\aapt2.exe",$jar){if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw "Android tool missing"}}
New-Item -ItemType Directory -Force -Path $classes,(Join-Path $out 'dex') | Out-Null
$sources=@(Get-ChildItem -LiteralPath 'qualification/b01/android' -File -Filter '*.java' | Where-Object {$_.Name -notlike '*Test.java'} | Select-Object -ExpandProperty FullName)
if($sources.Count -lt 8){throw 'Android sources incomplete'}
$env:JAVA_HOME=$jdk;$env:PATH="$jdk\bin;$env:PATH"
& "$jdk\bin\javac.exe" -encoding UTF-8 -source 11 -target 11 -classpath $jar -d $classes @sources
if($LASTEXITCODE -ne 0){throw 'Candidate javac failed'}
& "$jdk\bin\jar.exe" --create --file "$out\classes.jar" -C $classes .
if($LASTEXITCODE -ne 0){throw 'Candidate jar failed'}
& "$build\d8.bat" --release --min-api 29 --lib $jar --output "$out\dex" "$out\classes.jar"
if($LASTEXITCODE -ne 0){throw 'Candidate dex failed'}
& "$build\aapt2.exe" link -o "$out\B01-android-unsigned.apk" --manifest (Join-Path (Get-Location).Path 'qualification/b01/android/AndroidManifest.xml') -I $jar
if($LASTEXITCODE -ne 0){throw 'Candidate APK manifest failed'}
& "$jdk\bin\jar.exe" --update --file "$out\B01-android-unsigned.apk" -C "$out\dex" classes.dex
if($LASTEXITCODE -ne 0){throw 'Candidate package failed'}
& "$build\aapt2.exe" dump badging "$out\B01-android-unsigned.apk" | Select-Object -First 8
if($LASTEXITCODE -ne 0){throw 'Candidate APK verification failed'}
(Get-FileHash -LiteralPath "$out\B01-android-unsigned.apk").Hash
Write-Output 'B01_ANDROID_UNSIGNED_PACKAGE_VERIFIED_NOT_INSTALLED'
$bin=Join-Path $jdk 'bin'
$jvm=Join-Path $out 'jvm'
New-Item -ItemType Directory -Path $jvm -Force|Out-Null
& "$bin\javac.exe" -encoding UTF-8 -d $jvm @('qualification/b01/android/ProtectedWorkAuthority.java','qualification/b01/android/ProtectedControlState.java','qualification/b01/android/ProtectedControlPresentation.java','qualification/b01/android/ProtectedControlPresentationTest.java','qualification/b01/android/ProtectedWorkAuthorityTest.java','qualification/b01/android/EphemeralFixQueue.java','qualification/b01/android/PeriodicPlan.java')
if($LASTEXITCODE -ne 0){throw 'B01 JVM compilation failed'}
& "$bin\java.exe" -cp $jvm app.smartcarconnect.b00syntheticpair.ProtectedWorkAuthorityTest
if($LASTEXITCODE -ne 0){throw 'B01 JVM proof failed'}
& "$bin\java.exe" -cp $jvm app.smartcarconnect.b00syntheticpair.ProtectedControlPresentationTest
if($LASTEXITCODE -ne 0){throw 'B01 control presentation proof failed'}
& node qualification/b01/check-android-labels.cjs "$out\B01-android-unsigned.apk"
if($LASTEXITCODE -ne 0){throw 'B01 Thai source and packaged DEX proof failed'}
