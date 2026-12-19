[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$UnsignedApk,
    [Parameter(Mandatory)][ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$ExpectedUnsignedSha256,
    [Parameter(Mandatory)][string]$BuildTools,
    [Parameter(Mandatory)][string]$Keystore,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$KeyAlias
)
$ErrorActionPreference = 'Stop'
$expectedCertificate = 'fc56e016f5188550f02da3eb7e42f6b656c68704db3e7ad8f7da25e61ef55998'
function Get-File([string]$Path) {
    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer -or $item.PSProvider.Name -ne 'FileSystem') { throw 'Expected a file' }
    $item.FullName
}
$unsigned = Get-File $UnsignedApk
$key = Get-File $Keystore
if ((Get-FileHash -LiteralPath $unsigned -Algorithm SHA256).Hash -ine $ExpectedUnsignedSha256) { throw 'Unexpected unsigned candidate digest' }
$aapt2 = Get-File (Join-Path $BuildTools 'aapt2.exe')
$zipalign = Get-File (Join-Path $BuildTools 'zipalign.exe')
$apksigner = Get-File (Join-Path $BuildTools 'apksigner.bat')
$badging = @(& $aapt2 dump badging $unsigned)
if ($LASTEXITCODE -ne 0 -or (-not ($badging -match "^package: name='app\.smartcarconnect\.b09ownertrial' "))) {
    throw 'Not the isolated SmartCarConnect DEV package'
}
if ($badging -match '^launchable-activity:') { throw 'Unexpected launcher entry' }

$outRoot = Get-Item -LiteralPath $OutputDirectory
if (-not $outRoot.PSIsContainer -or $outRoot.PSProvider.Name -ne 'FileSystem') { throw 'Use an existing private output directory' }
$output = Join-Path $outRoot.FullName 'SmartCarConnect-GPS-DEV.apk'
if (Test-Path -LiteralPath $output) { throw 'Use a fresh output directory; existing artifact was not changed' }
$workId = [Guid]::NewGuid().ToString('N')
$aligned = Join-Path $outRoot.FullName ("scc-" + $workId + "-aligned.apk")
$staged = Join-Path $outRoot.FullName ("scc-" + $workId + "-pending.apk")
$passVariable = 'SCC_B09_DEV_APK_SIGN_PASSWORD'
$oldValue = [Environment]::GetEnvironmentVariable($passVariable,'Process')
[Security.SecureString]$protected = $null
try {
    & $zipalign -p 4 $unsigned $aligned
    if ($LASTEXITCODE -ne 0) { throw 'DEV APK alignment failed' }
    if (-not $oldValue) {
        $protected = Read-Host 'Existing DEV signing password (hidden; not a SmartCarConnect login)' -AsSecureString
        if ($protected.Length -eq 0) { throw 'Signing stopped: no DEV signing password' }
        [Environment]::SetEnvironmentVariable($passVariable,([Net.NetworkCredential]::new('', $protected)).Password,'Process')
    }
    $signArgs = @('sign','--ks',$key,'--ks-pass',('env:' + $passVariable),
        '--key-pass',('env:' + $passVariable),'--out',$staged)
    if ($KeyAlias) { $signArgs += @('--ks-key-alias',$KeyAlias) }
    & $apksigner @signArgs $aligned
    if ($LASTEXITCODE -ne 0) { throw 'DEV APK signing failed' }
    $certReport = @(& $apksigner verify --print-certs $staged)
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed' }
    $certs = @($certReport | ForEach-Object {
        if ($_ -match '^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$') { $Matches[1] }
    })
    if ($certs.Count -ne 1 -or $certs[0] -ine $expectedCertificate) { throw 'Signer does not match the DEV App Link certificate' }
    Move-Item -LiteralPath $staged -Destination $output
    Write-Output ('SIGNED_DEV_APK_SHA256=' + (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant())
} finally {
    [Environment]::SetEnvironmentVariable($passVariable,$oldValue,'Process')
    if ($null -ne $protected) { $protected.Dispose() }
    foreach ($scratch in @($aligned,$staged,($staged+'.idsig'))) {
        if (Test-Path -LiteralPath $scratch -PathType Leaf) { Remove-Item -LiteralPath $scratch -Force }
    }
}
