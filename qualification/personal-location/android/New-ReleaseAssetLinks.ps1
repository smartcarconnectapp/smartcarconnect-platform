param([Parameter(Mandatory=$true)][string]$SigningCertificateSha256,[Parameter(Mandatory=$true)][string]$OutputPath)
$ErrorActionPreference='Stop'
if($SigningCertificateSha256 -cnotmatch '^[0-9A-F]{2}(:[0-9A-F]{2}){31}$'){throw 'Expected actual release signer fingerprint from apksigner, uppercase with colons'}
$id='app.smartcarconnect.releasebridge'
if([IO.Path]::GetFileName($OutputPath) -cne 'assetlinks.json'){throw 'Output must be named assetlinks.json'}
$record=@(@{relation=@('delegate_permission/common.handle_all_urls');target=@{namespace='android_app';package_name=$id;sha256_cert_fingerprints=@($SigningCertificateSha256)}})
[IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputPath),(ConvertTo-Json -InputObject $record -Depth 5 -Compress),[Text.UTF8Encoding]::new($false))
