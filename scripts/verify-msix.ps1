#requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Package)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'store-common.ps1')
$identity = Get-StoreIdentity
$settings = Get-ReleaseSettings
$packagePath = (Resolve-Path -LiteralPath $Package).Path
$file = Get-Item -LiteralPath $packagePath
if ($file.Name -cne "$($settings.Name)-Store-$($settings.Version)-x64.msix") { throw 'Unexpected MSIX file name.' }
$hash = Get-ReleaseHash $packagePath
if ((Get-Content -Raw -LiteralPath "$packagePath.sha256").Trim() -cne "$hash  $($file.Name)") { throw 'MSIX checksum mismatch.' }
$metadata = Get-Content -Raw -LiteralPath (Join-Path $file.DirectoryName 'release-build.json') | ConvertFrom-Json
$listing = @($metadata.files)
$included = @(Get-ChildItem -LiteralPath $file.DirectoryName -File | ForEach-Object Name)
$validSource = if ($metadata.source.tree -ceq 'snapshot') {
    $metadata.profile -ceq 'store-candidate-unsigned' -and !$metadata.source.commit -and
        (!$metadata.source.baselineCommit -or $metadata.source.baselineCommit -cmatch '^[a-f0-9]{40}$')
} else {
    $metadata.source.commit -cmatch '^[a-f0-9]{40}$' -and
        ($metadata.source.tree -ceq 'clean' -or
            ($metadata.profile -ceq 'store-candidate-unsigned' -and $metadata.source.tree -ceq 'dirty'))
}
if ($metadata.schemaVersion -ne 1 -or $metadata.profile -cnotin @('store-candidate-unsigned','store-submission-unsigned') -or !$validSource -or
    $metadata.app -cne $settings.Name -or $metadata.product -cne $settings.Product -or
    $metadata.publisher -cne $identity.DisplayName -or $metadata.version -cne $settings.Version -or
    $metadata.architecture -cne 'x64' -or $listing.Count -ne 2 -or $included.Count -ne 3 -or
    @($listing | Where-Object name -CEQ $file.Name).Count -ne 1 -or
    @($listing | Where-Object name -CEQ "$($file.Name).sha256").Count -ne 1) { throw 'MSIX release manifest mismatch.' }
foreach ($entry in $listing) {
    $item = Get-Item -LiteralPath (Join-Path $file.DirectoryName $entry.name)
    if ($item.Length -ne $entry.size -or (Get-ReleaseHash $item.FullName) -cne $entry.sha256) {
        throw "MSIX artifact mismatch: $($entry.name)."
    }
}

$temp = [IO.Path]::GetTempPath()
$stage = New-ReleaseStage $temp
try {
    $unpacked = Join-Path $stage 'unpacked'
    & (Get-WindowsSdkTool 'MakeAppx.exe') unpack /p $packagePath /d $unpacked
    if ($LASTEXITCODE) { throw 'MakeAppx could not unpack the package.' }
    [xml]$manifest = Get-Content -Raw -LiteralPath (Join-Path $unpacked 'AppxManifest.xml')
    $declared = $manifest.Package.Identity
    if ($declared.GetAttribute('Name') -cne $identity.Name -or $declared.Publisher -cne $identity.Publisher -or
        $manifest.Package.Properties.PublisherDisplayName -cne $identity.DisplayName -or
        $manifest.Package.Properties.DisplayName -cne $settings.Product -or
        $declared.Version -cne "$($settings.Version).0" -or $declared.ProcessorArchitecture -cne 'x64') {
        throw 'MSIX identity, publisher, version, or architecture mismatch.'
    }
    $required = @(
        'video-hok.exe', 'Assets/Logo44.png','Assets/Logo50.png','Assets/Logo150.png',
        'legal/EULA.txt','legal/LICENSE','legal/THIRD_PARTY_NOTICES.md',
        'legal/PRIVACY.ja.md','legal/PRIVACY.en.md','legal/SUPPORT.md',"legal/$($settings.Notices)"
    )
    foreach ($name in $required) {
        if (!(Test-Path -LiteralPath (Join-Path $unpacked $name) -PathType Leaf)) { throw "MSIX is missing $name." }
    }
} finally { Remove-ReleaseStage -Stage $stage -Parent $temp }
Write-Output "Store MSIX contents, identity, and SHA-256 verified ($($metadata.profile))."
