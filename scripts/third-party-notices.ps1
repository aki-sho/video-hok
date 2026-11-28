#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$NsisSourceArchive,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$manifest = Join-Path $project 'src-tauri/Cargo.toml'
$platform = 'x86_64-pc-windows-msvc'
$version = (Get-Content -Raw -LiteralPath (Join-Path $project 'package.json') | ConvertFrom-Json).version
if (!$OutputDirectory) { $OutputDirectory = Join-Path $project 'dist-unsigned/notices' }
if (!$NsisSourceArchive) {
    $NsisSourceArchive = Join-Path $project 'dist-unsigned/notices/archives/nsis-3.11-src.tar.bz2'
}
$nsis = Get-Item -LiteralPath $NsisSourceArchive
if ($nsis.Name -ne 'nsis-3.11-src.tar.bz2' -or
    (Get-FileHash -LiteralPath $nsis.FullName -Algorithm SHA256).Hash -ne
        '19e72062676ebdc67c11dc032ba80b979cdbffd3886c60b04bb442cdd401ff4b') {
    throw 'Tauri CLI 2.11.4 のセットアップに対応する NSIS 3.11 の公式ソースを指定してください。'
}
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$destination = Join-Path $OutputDirectory "video-hok-$version-third-party-notices.zip"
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
$unicLicenses = @('unic-0.9.0-LICENSE-MIT.txt', 'unic-0.9.0-LICENSE-APACHE.txt')
$workspaceLicenses = @{
    'alloc-stdlib@0.2.4' = 'alloc-stdlib-0.2.4-LICENSE.txt'
    'selectors@0.36.1' = 'selectors-0.36.1-LICENSE.txt'
    'unic-char-property@0.9.0' = $unicLicenses
    'unic-char-range@0.9.0' = $unicLicenses
    'unic-common@0.9.0' = $unicLicenses
    'unic-ucd-ident@0.9.0' = @('unic-ucd-ident-0.9.0-LICENSE-MIT.txt', 'unic-ucd-ident-0.9.0-LICENSE-APACHE.txt')
    'unic-ucd-version@0.9.0' = $unicLicenses
    'webview2-com@0.38.2' = 'webview2-com-0.38.2-LICENSE.txt'
    'webview2-com-sys@0.38.2' = 'webview2-com-0.38.2-LICENSE.txt'
    'webview2-com-macros@0.8.1' = 'webview2-com-macros-0.8.1-LICENSE.txt'
}

$index = [Collections.Generic.List[string]]::new()
$index.Add("Package`tVersion`tLicense`tUpstream package")
$archive = [IO.Compression.ZipFile]::Open($pending, [IO.Compression.ZipArchiveMode]::Create)
try {
    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $project 'THIRD_PARTY_NOTICES.md'), 'THIRD_PARTY_NOTICES.md')
    foreach ($file in Get-ChildItem -LiteralPath $extra -File | Sort-Object Name) {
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
    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $nsis.FullName, "source/$($nsis.Name)")
    $writer = [IO.StreamWriter]::new($archive.CreateEntry('rust-dependencies.tsv').Open(), [Text.UTF8Encoding]::new($false))
    try { $writer.WriteLine(($index -join "`n")) } finally { $writer.Dispose() }
    $archive.Dispose()
    [IO.File]::Move($pending, $destination, $true)
} finally {
    $archive.Dispose()
    if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }
}

Get-Item -LiteralPath $destination
