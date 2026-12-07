#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$NsisSourceArchive,
    [string]$OutputDirectory,
    [switch]$IncludeNsis
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$manifest = Join-Path $project 'src-tauri/Cargo.toml'
$platform = 'x86_64-pc-windows-msvc'
$version = (Get-Content -Raw -LiteralPath (Join-Path $project 'package.json') | ConvertFrom-Json).version
if (!$OutputDirectory) { $OutputDirectory = Join-Path $project 'artifacts/notices' }
$nsis = $null
if ($IncludeNsis) {
    if (!$NsisSourceArchive) { throw 'Set VIDEO_HOK_NSIS_SOURCE to the verified NSIS 3.13 source archive.' }
    $nsis = Get-Item -LiteralPath $NsisSourceArchive
    $sourceHashes = @{
        'nsis-3.13-src.tar.bz2' = 'a8ffe024602d46b6d766f9e1ce30c324ad2a24daeacd3efc2642d436a0c157ac'
        'nsis-3.13-v313-source.zip' = '649b8c2a9c856fa8116cf0e2d6d91492acf3922d7dde10736e5742a178c8b22d'
    }
    if (!$sourceHashes.ContainsKey($nsis.Name) -or
        (Get-FileHash -LiteralPath $nsis.FullName -Algorithm SHA256).Hash -ne $sourceHashes[$nsis.Name]) {
        throw 'Supply the matching NSIS 3.13 source archive (upstream distribution or official v313 mirror snapshot).'
    }
}
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$destination = Join-Path $OutputDirectory "video-hok-$version-third-party-notices.zip"
if (Test-Path -LiteralPath $destination) { throw "Notice archive already exists: $destination" }
$pending = Join-Path $OutputDirectory ([guid]::NewGuid().ToString() + '.zip')

$tree = & cargo tree --offline --locked --manifest-path $manifest --target $platform --edges normal --prefix none --format '{p}'
if ($LASTEXITCODE) { throw 'Windows 向け Cargo 依存関係を取得できません。' }
$metadata = & cargo metadata --offline --locked --manifest-path $manifest --filter-platform $platform --format-version 1
if ($LASTEXITCODE) { throw 'Cargo のパッケージ情報を取得できません。' }
$packages = (($metadata -join "`n") | ConvertFrom-Json).packages
$keys = @{}
foreach ($line in $tree) {
    if ($line -match '^([A-Za-z0-9_-]+) v([^ (]+)') {
        $keys["$($Matches[1])@$($Matches[2])"] = $true
    }
}
$dependencies = @($packages | Where-Object {
    $_.source -and $keys.ContainsKey("$($_.name)@$($_.version)")
} | Sort-Object name, version)
if (!$dependencies.Count) { throw 'Windows 向け Cargo 依存関係が見つかりません。' }

$checksums = @{}
$lock = Get-Content -Raw -LiteralPath (Join-Path $project 'src-tauri/Cargo.lock')
foreach ($section in $lock -split '(?m)^\[\[package\]\]') {
    $name = [regex]::Match($section, '(?m)^name = "([^"]+)"').Groups[1].Value
    $release = [regex]::Match($section, '(?m)^version = "([^"]+)"').Groups[1].Value
    $checksum = [regex]::Match($section, '(?m)^checksum = "([a-f0-9]{64})"').Groups[1].Value
    if ($checksum) { $checksums["$name@$release"] = $checksum }
}

$extra = Join-Path $project 'third-party'
# Source packages without the root license text of their upstream project.
$workspaceLicenses = @{
    'alloc-stdlib@0.3.0' = 'alloc-stdlib-0.3.0-LICENSE.txt'
    'selectors@0.41.0' = 'MPL-2.0.txt'
    'webview2-com@0.39.1' = 'webview2-com-0.39.1-LICENSE.txt'
    'webview2-com-sys@0.39.1' = 'webview2-com-0.39.1-LICENSE.txt'
    'webview2-com-macros@0.8.1' = 'webview2-com-macros-0.8.1-LICENSE.txt'
}

$index = [Collections.Generic.List[string]]::new()
$index.Add("Package`tVersion`tLicense`tUpstream package")
$archive = [IO.Compression.ZipFile]::Open($pending, [IO.Compression.ZipArchiveMode]::Create)
try {
    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $project 'THIRD_PARTY_NOTICES.md'), 'THIRD_PARTY_NOTICES.md')
    foreach ($file in Get-ChildItem -LiteralPath $extra -File | Where-Object {
        $_.Name -like 'Microsoft-WebView2-*' -or ($IncludeNsis -and $_.Name -match '^(NSIS-|nsis-tauri-utils-)')
    } | Sort-Object Name) {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, "distribution/$($file.Name)")
    }
    foreach ($dependency in $dependencies) {
        $key = "$($dependency.name)@$($dependency.version)"
        $folder = Split-Path -Parent $dependency.manifest_path
        $label = "$($dependency.name)-$($dependency.version)"
        $index.Add("$($dependency.name)`t$($dependency.version)`t$($dependency.license)`thttps://crates.io/crates/$($dependency.name)/$($dependency.version)")
        $files = @(Get-ChildItem -LiteralPath $folder -File | Where-Object Name -Match '^(LICENSE|LICENCE|COPYING|COPYRIGHT|NOTICE|UNLICENSE|AUTHORS)([._-]|$)')
        if ($dependency.license_file) { $files += Get-Item -LiteralPath (Join-Path $folder $dependency.license_file) }
        foreach ($license in $workspaceLicenses[$key]) {
            $files += Get-Item -LiteralPath (Join-Path $extra $license)
        }
        if (!$files.Count) { throw "$label のライセンス原文が見つかりません。" }
        foreach ($file in $files | Sort-Object FullName -Unique) {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, "rust/$label/$($file.Name)")
        }
        if ($dependency.license -match 'MPL|GPL|CPL|EPL|CDDL') {
            if ($dependency.license -ne 'MPL-2.0') { throw "$label の配布条件を確認してください（$($dependency.license)）。" }
            $registry = Get-Item -LiteralPath (Split-Path -Parent $folder)
            $crate = Join-Path $registry.Parent.Parent.FullName "cache/$($registry.Name)/$label.crate"
            if (!$checksums.ContainsKey($key) -or (Get-FileHash -LiteralPath $crate -Algorithm SHA256).Hash -ne $checksums[$key]) {
                throw "$label の対応ソースが Cargo.lock と一致しません。"
            }
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $crate, "source/$label.crate")
        }
    }
    if ($nsis) {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $nsis.FullName, "source/$($nsis.Name)")
    }
    $writer = [IO.StreamWriter]::new($archive.CreateEntry('rust-dependencies.tsv').Open(), [Text.UTF8Encoding]::new($false))
    try { $writer.WriteLine(($index -join "`n")) } finally { $writer.Dispose() }
    $archive.Dispose()
    [IO.File]::Move($pending, $destination)
} finally {
    $archive.Dispose()
    if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }
}

Get-Item -LiteralPath $destination
