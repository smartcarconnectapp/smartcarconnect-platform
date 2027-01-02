param([string]$JdkHome='C:\Program Files\Android\Android Studio\jbr',[string]$SdkHome=(Join-Path $env:LOCALAPPDATA 'Android\Sdk'),[Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$srcDir=$PSScriptRoot
$out=[IO.Path]::GetFullPath($OutputDirectory)
if(Test-Path -LiteralPath $out){throw 'Use a new output directory'}
$class=Join-Path $out 'classes'; $tests=Join-Path $out 'tests'; $dex=Join-Path $out 'dex'
foreach($x in @($class,$tests,$dex)){New-Item -Path $x -ItemType Directory -Force|Out-Null}
$bt=Join-Path $SdkHome 'build-tools\36.0.0'; $android=Join-Path $SdkHome 'platforms\android-37.0\android.jar'
$src=@(Get-ChildItem -LiteralPath $srcDir -File -Filter '*.java' | Where-Object Name -NotMatch 'Test\.java$' | Select-Object -ExpandProperty FullName)
$ts=@(Get-ChildItem -LiteralPath $srcDir -File -Filter '*Test.java' | Select-Object -ExpandProperty FullName)
function Check([string]$step){if($LASTEXITCODE -ne 0){throw "$step failed"}}
& "$JdkHome\bin\javac.exe" --release 11 -encoding UTF-8 -cp $android -d $class @src; Check 'Native compile'
& "$JdkHome\bin\javac.exe" --release 11 -encoding UTF-8 -cp $class -d $tests @ts; Check 'JVM fixture compile'
foreach($t in 'OfflineShareTest','HomeShareCommandTest','HomeShareRequestLinkTest','PersonalPhoneLinkTest','CompanyPhoneLinkTest','GuestPhoneAudienceTest','PersonalLocationLeaseTest','DeliveryHealthTest','PersonalStopReceiptTest','RouteWatchMotionTest','LocationDeliveryScheduleTest','ShareConnectivityPolicyTest','ConfirmedShareResumeTest','LocationIngestDecisionTest','ExplicitStopIntentTest','NotificationStopScopeTest','FreshFixQualityTest','EdgeCapturePolicyTest','EdgeArchiveCipherTest','EdgeArchiveScopeTest','EdgeTripSummaryTest','EdgeLiveDemandScheduleTest','EdgeDiagnosticSnapshotTest','EdgeObservedFixTimeTest','EdgeSpeedBufferTest'){
 & "$JdkHome\bin\java.exe" -cp "$class;$tests" "app.smartcarconnect.releasebridge.$t"; Check $t
}
& "$JdkHome\bin\jar.exe" --create --file "$out\classes.jar" -C $class .; Check 'JAR'
$prior=$env:JAVA_HOME
try{ $env:JAVA_HOME=$JdkHome; & "$bt\d8.bat" --min-api 29 --lib $android --output $dex "$out\classes.jar"; Check 'D8'}
finally{$env:JAVA_HOME=$prior}
$resources=Join-Path $out 'compiled-resources.zip'
& "$bt\aapt2.exe" compile --dir (Join-Path $srcDir 'res') -o $resources; Check 'AAPT2 resource compile'
& "$bt\aapt2.exe" link -I $android --manifest "$srcDir\AndroidManifest.xml" --auto-add-overlay -R $resources -o "$out\base-unsigned.apk"; Check 'AAPT2'
& "$JdkHome\bin\jar.exe" uf "$out\base-unsigned.apk" -C $dex classes.dex; Check 'APK packing'
$apk="$out\smartcarconnect-link-unsigned.apk"
& "$bt\zipalign.exe" -f -p 4 "$out\base-unsigned.apk" $apk; Check 'APK alignment'
$badging=@(& "$bt\aapt.exe" dump badging $apk);Check 'APK metadata'
if($badging -match '^launchable-activity:'){throw 'No launcher expected'}
if(-not($badging -match "name='app.smartcarconnect.releasebridge' versionCode='25' versionName='0.1.0-rc25-offline'")){throw 'Unexpected app ID/version'}
$badging|Select-Object -First 6
"UNSIGNED_ANDROID_LINK_APK_OK sha256=$((Get-FileHash -LiteralPath $apk).Hash.ToLowerInvariant())"
