#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$Candidate,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'store-common.ps1')

# Check real submission inputs before compiling or creating an output directory.
$identity = Get-StoreIdentity
$settings = Get-ReleaseSettings
$source = Get-ReleaseSource
if (!$Candidate -and $source.tree -ne 'clean') { throw 'The Store submission requires a clean Git checkout. Use -Candidate for local verification.' }
$profile = if ($Candidate) { 'store-candidate-unsigned' } else { 'store-submission-unsigned' }
$makeAppx = Get-WindowsSdkTool 'MakeAppx.exe'
if (!$OutputDirectory) {
    $base = if ($Candidate) { 'dist-store-candidate' } else { 'dist-store' }
    $OutputDirectory = Join-Path $ReleaseRoot "$base/$($settings.Version)"
}
$destination = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw "Store release destination already exists: $destination" }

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
    $assets = Initialize-ReleaseAssets -Stage $assetStage
    $env:TAURI_CONFIG = @{build=@{frontendDist=$assets.Frontend}} | ConvertTo-Json -Depth 4 -Compress
    & cargo build --locked --release --target $ReleaseTarget --manifest-path $ReleaseManifest --features store
    if ($LASTEXITCODE) { throw 'Store-mode binary build failed.' }

    $layout = New-Item -ItemType Directory -Path (Join-Path $stage 'layout')
    $out = New-Item -ItemType Directory -Path (Join-Path $stage 'output')
    (New-StoreManifest $identity $settings).Save((Join-Path $layout.FullName 'AppxManifest.xml'))
    Copy-Item -LiteralPath (Join-Path $target "$ReleaseTarget/release/video-hok.exe") -Destination $layout.FullName
    Copy-Item -LiteralPath (Join-Path $ReleaseRoot 'packaging/store/assets') -Destination (Join-Path $layout.FullName 'Assets') -Recurse
    Copy-Item -LiteralPath $assets.Legal -Destination (Join-Path $layout.FullName 'legal') -Recurse
    $package = Join-Path $out.FullName "$($settings.Name)-Store-$($settings.Version)-x64.msix"
    & $makeAppx pack /d $layout.FullName /p $package
    if ($LASTEXITCODE) { throw 'MakeAppx packing failed.' }

    $settings.Publisher = $identity.DisplayName
    New-ReleaseMetadata -Directory $out.FullName -Settings $settings -Profile $profile -Source $source
    & (Join-Path $PSScriptRoot 'verify-msix.ps1') -Package $package
    [IO.Directory]::Move($out.FullName, $destination)
    Write-Output "Verified MSIX ($profile): $destination"
} finally {
    Pop-Location
    $env:CARGO_TARGET_DIR = $oldTarget
    $env:TAURI_CONFIG = $oldConfig
    $env:CARGO_ENCODED_RUSTFLAGS = $oldRustFlags
    try { Remove-ReleaseStage -Stage $stage -Parent $parent }
    finally { Remove-ReleaseStage -Stage $assetStage -Parent $assetParent }
}
