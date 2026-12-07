#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$AllowUnsigned,
    [switch]$PublicPreview,
    [string]$NsisSourceArchive = $env:VIDEO_HOK_NSIS_SOURCE,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'release-common.ps1')
. (Join-Path $PSScriptRoot 'signing.ps1')

if ($AllowUnsigned -and $PublicPreview) { throw 'Select a single release mode.' }
$settings = Get-ReleaseSettings
$unsigned = $AllowUnsigned -or $PublicPreview
$profile = if ($PublicPreview) { 'unsigned-preview' } elseif ($AllowUnsigned) { 'unsigned-local' } else { 'signed-direct' }
$signing = if (!$unsigned) { Get-WindowsSigningOptions }
$source = Get-ReleaseSource
if (!$unsigned -and $source.tree -ne 'clean') { throw 'A signed release requires a clean Git checkout.' }
[void](Get-Release7Zip)

if (!$OutputDirectory) {
    $base = if ($PublicPreview) { 'dist-preview' } elseif ($AllowUnsigned) { 'dist-unsigned' } else { 'dist' }
    $OutputDirectory = Join-Path $ReleaseRoot "$base/$($settings.Version)"
}
$destination = [IO.Path]::GetFullPath($OutputDirectory)
if ([IO.Directory]::Exists($destination) -or [IO.File]::Exists($destination)) {
    throw "Release destination already exists: $destination. Choose another -OutputDirectory."
}

$parent = Split-Path -Parent $destination
$stage = New-ReleaseStage $parent
$assetParent = Join-Path $ReleaseRoot '.release-stage'
$assetStage = New-ReleaseStage $assetParent
$oldTarget = $env:CARGO_TARGET_DIR
$oldConfig = $env:TAURI_CONFIG
$oldRustFlags = $env:CARGO_ENCODED_RUSTFLAGS
$target = if ($oldTarget) { [IO.Path]::GetFullPath($oldTarget) } else { Join-Path $ReleaseRoot 'src-tauri/target' }
$env:CARGO_TARGET_DIR = $target
$env:CARGO_ENCODED_RUSTFLAGS = Get-ReleaseRustFlags

Push-Location $ReleaseRoot
try {
    $assets = Initialize-ReleaseAssets -Stage $assetStage -NsisSourceArchive $NsisSourceArchive -IncludeNsis
    $out = New-Item -ItemType Directory -Path (Join-Path $stage 'output')

    $resources = @{}
    foreach ($name in @($ReleaseLegalFiles) + @($settings.Notices,'PRIVACY.ja.md','PRIVACY.en.md','SUPPORT.md')) {
        $resources[(Join-Path $assets.Legal $name)] = "legal/$name"
    }
    $installerLicense = Join-Path $stage 'installer-EULA.txt'
    [IO.File]::WriteAllText($installerLicense, [IO.File]::ReadAllText((Join-Path $assets.Legal 'EULA.txt')), [Text.UTF8Encoding]::new($true))
    $overrides = @{
        build = @{ frontendDist = $assets.Frontend }
        bundle = @{ resources = $resources; licenseFile = $installerLicense; useLocalToolsDir = $false; windows = @{} }
    }
    if ($signing) {
        $overrides.bundle.windows.signCommand = @{
            cmd = 'pwsh.exe'
            args = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'sign-windows.ps1'), '-Path', '%1')
        }
    }
    $configuration = Join-Path $stage 'tauri-direct.json'
    [IO.File]::WriteAllText($configuration, ($overrides | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
    $arguments = @('run','build','--','--ci','--target',$ReleaseTarget,'--bundles','nsis','--config',$configuration)
    if ($unsigned) { $arguments += '--no-sign' }
    $arguments += @('--','--locked')
    & npm.cmd @arguments
    if ($LASTEXITCODE) { throw 'Tauri NSIS build failed.' }

    $releaseTree = Join-Path $target "$ReleaseTarget/release"
    $installer = Join-Path $releaseTree "bundle/nsis/$($settings.Product)_$($settings.Version)_x64-setup.exe"
    Copy-Item -LiteralPath $installer -Destination (Join-Path $out.FullName $settings.Setup)
    # The portable product embeds the legal assets too, without the NSIS-only bundle-resource mappings.
    $env:TAURI_CONFIG = @{ build = @{ frontendDist = $assets.Frontend } } | ConvertTo-Json -Depth 4 -Compress
    & cargo build --locked --release --target $ReleaseTarget --manifest-path $ReleaseManifest --features portable
    if ($LASTEXITCODE) { throw 'Portable build failed.' }
    $portablePath = Join-Path $out.FullName $settings.Portable
    Copy-Item -LiteralPath (Join-Path $releaseTree "$($settings.Name).exe") -Destination $portablePath
    if ($signing) { Invoke-WindowsSigning -Path $portablePath -Options $signing }

    $archiveRoot = New-Item -ItemType Directory -Path (Join-Path $stage "$($settings.Name)-Portable-$($settings.Version)")
    Copy-Item -LiteralPath $portablePath -Destination $archiveRoot.FullName
    foreach ($name in @($ReleaseLegalFiles) + @($settings.Notices,'PRIVACY.ja.md','PRIVACY.en.md','SUPPORT.md')) {
        $file = Join-Path $assets.Legal $name
        Copy-Item -LiteralPath $file -Destination $out.FullName
        Copy-Item -LiteralPath $file -Destination $archiveRoot.FullName
    }
    $readme = [IO.File]::ReadAllText((Join-Path $ReleaseRoot 'packaging/README-Portable.txt'))
    $readme = $readme.Replace('{{VERSION}}', $settings.Version).Replace('{{PORTABLE_EXE}}', $settings.Portable).
        Replace('{{PORTABLE_DATA}}', "$($settings.Name)-PortableData").Replace('{{NOTICE_ZIP}}', $settings.Notices)
    $banner = if ($PublicPreview) { 'UNSIGNED PUBLIC PREVIEW' } elseif ($AllowUnsigned) { 'UNSIGNED LOCAL TEST BUILD - NOT FOR DISTRIBUTION' } else { 'SIGNED RELEASE CANDIDATE' }
    [IO.File]::WriteAllText((Join-Path $archiveRoot.FullName 'README.txt'), ($banner + [Environment]::NewLine + $readme), [Text.UTF8Encoding]::new($false))
    [IO.Compression.ZipFile]::CreateFromDirectory($archiveRoot.FullName, (Join-Path $out.FullName $settings.PortableZip),
        [IO.Compression.CompressionLevel]::Optimal, $true)

    New-ReleaseMetadata -Directory $out.FullName -Settings $settings -Profile $profile -Source $source
    & (Join-Path $PSScriptRoot 'verify-release.ps1') -ArtifactsDirectory $out.FullName -AllowUnsigned:$unsigned
    [IO.Directory]::Move($out.FullName, $destination)
    Write-Output "Verified release set: $destination"
} finally {
    Pop-Location
    $env:CARGO_TARGET_DIR = $oldTarget
    $env:TAURI_CONFIG = $oldConfig
    $env:CARGO_ENCODED_RUSTFLAGS = $oldRustFlags
    try { Remove-ReleaseStage -Stage $stage -Parent $parent }
    finally { Remove-ReleaseStage -Stage $assetStage -Parent $assetParent }
}
