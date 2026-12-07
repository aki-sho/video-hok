#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$AllowUnsigned,
    [string]$ArtifactsDirectory,
    [string]$InstalledDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'release-common.ps1')
. (Join-Path $PSScriptRoot 'signing.ps1')

$settings = Get-ReleaseSettings
if (!$ArtifactsDirectory) {
    $base = if ($AllowUnsigned) { 'dist-unsigned' } else { 'dist' }
    $ArtifactsDirectory = Join-Path $ReleaseRoot "$base/$($settings.Version)"
}
$distPath = (Resolve-Path -LiteralPath $ArtifactsDirectory).Path
$expectedThumbprint = if (!$AllowUnsigned) { Get-ExpectedSigningThumbprint -Required }
$legal = @($ReleaseLegalFiles) + @($settings.Notices,'PRIVACY.ja.md','PRIVACY.en.md','SUPPORT.md')
$binaries = @($settings.Setup, $settings.Portable, $settings.PortableZip, $settings.Notices)
$expected = @($legal + $binaries | Sort-Object -Unique) + @($binaries | ForEach-Object { "$_.sha256" })

function Assert-EntrySet([string[]]$Expected, [string[]]$Actual, [string]$Context) {
    if (@($Actual | Sort-Object -Unique).Count -ne $Actual.Count) { throw "$Context contains duplicate entries." }
    $missing = @($Expected | Where-Object { $_ -cnotin $Actual })
    $extra = @($Actual | Where-Object { $_ -cnotin $Expected })
    if ($missing.Count -or $extra.Count) { throw "$Context mismatch. Missing: $($missing -join ', '); Unexpected: $($extra -join ', ')" }
}

$actual = @(Get-ChildItem -LiteralPath $distPath -Force | ForEach-Object Name)
Assert-EntrySet ($expected + 'release-build.json') $actual 'Release file set'

foreach ($name in $binaries) {
    $path = Join-Path $distPath $name
    $checksum = (Get-Content -Raw -LiteralPath "$path.sha256").Trim()
    if ($checksum -cne "$(Get-ReleaseHash $path)  $name") { throw "SHA-256 verification failed for $name." }
    if ($name.EndsWith('.exe')) {
        Assert-ReleaseSignature -Path $path -ExpectedThumbprint $expectedThumbprint -AllowUnsigned:$AllowUnsigned
        $exe = (Get-Item -LiteralPath $path).VersionInfo
        if ($exe.ProductName -cne $settings.Product -or $exe.ProductVersion -ne $settings.Version -or
            $exe.CompanyName -cne $settings.Publisher -or !$exe.LegalCopyright -or $exe.IsDebug) {
            throw "Unexpected version metadata or debug build: $name."
        }
    }
}

$manifest = Get-Content -Raw -LiteralPath (Join-Path $distPath 'release-build.json') | ConvertFrom-Json
$profiles = if ($AllowUnsigned) { @('unsigned-preview','unsigned-local') } else { @('signed-direct') }
if ($manifest.schemaVersion -ne 1 -or $manifest.app -cne $settings.Name -or $manifest.product -cne $settings.Product -or
    $manifest.publisher -cne $settings.Publisher -or $manifest.version -cne $settings.Version -or
    $manifest.architecture -cne 'x64' -or $manifest.profile -cnotin $profiles) {
    throw 'Release manifest metadata mismatch.'
}
if (!$AllowUnsigned -and ($manifest.source.tree -cne 'clean' -or $manifest.source.commit -cnotmatch '^[a-f0-9]{40}$')) {
    throw 'Signed distribution must identify a clean source commit.'
}
Assert-EntrySet $expected @($manifest.files | ForEach-Object name) 'Release manifest file set'
foreach ($entry in $manifest.files) {
    $file = Get-Item -LiteralPath (Join-Path $distPath $entry.name)
    if ($file.Length -le 0 -or $entry.size -ne $file.Length -or $entry.sha256 -cne (Get-ReleaseHash $file.FullName)) {
        throw "Manifest verification failed for $($entry.name)."
    }
}

function Get-EntryHash($Entry) {
    $stream = $Entry.Open()
    try { (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant() } finally { $stream.Dispose() }
}
$archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $distPath $settings.PortableZip))
try {
    $archiveRoot = "$($settings.Name)-Portable-$($settings.Version)"
    $portablePaths = @($legal + @($settings.Portable, 'README.txt') | ForEach-Object { "$archiveRoot/$_" })
    Assert-EntrySet $portablePaths @($archive.Entries | ForEach-Object { $_.FullName.Replace('\','/') }) 'Portable ZIP'
    foreach ($entry in $archive.Entries) {
        if ($entry.Name -eq 'README.txt') {
            $reader = [IO.StreamReader]::new($entry.Open(), [Text.UTF8Encoding]::new($false,$true))
            try { $readme = $reader.ReadToEnd() } finally { $reader.Dispose() }
            if (!$readme.Contains($settings.Portable) -or !$readme.Contains($settings.Notices) -or
                !$readme.Contains('EULA.txt') -or !$readme.Contains('WebView2 Runtime') -or $readme.Contains('{{') -or
                ($AllowUnsigned -ne $readme.StartsWith('UNSIGNED '))) { throw 'Portable README metadata mismatch.' }
        } elseif ((Get-EntryHash $entry) -cne (Get-ReleaseHash (Join-Path $distPath $entry.Name))) {
            throw "Portable ZIP contents do not match the verified standalone file: $($entry.Name)."
        }
    }
} finally { $archive.Dispose() }

$notice = [IO.Compression.ZipFile]::OpenRead((Join-Path $distPath $settings.Notices))
try {
    $names = @($notice.Entries | ForEach-Object FullName)
    if ('rust-dependencies.tsv' -cnotin $names -or 'THIRD_PARTY_NOTICES.md' -cnotin $names -or
        @($names | Where-Object { $_ -cmatch '^source/nsis-3\.13-(src\.tar\.bz2|v313-source\.zip)$' }).Count -ne 1 -or
        @($names | Sort-Object -Unique).Count -ne $names.Count) {
        throw 'The third-party notice archive is incomplete or contains duplicate entries.'
    }
} finally { $notice.Dispose() }

$sevenZip = Get-Release7Zip
$setupPath = Join-Path $distPath $settings.Setup
$lines = @(& $sevenZip l -slt -- $setupPath)
if ($LASTEXITCODE -or 'Type = Nsis' -notin $lines) { throw 'Cannot list the NSIS installer.' }
$listed = $false
$payload = foreach ($line in $lines) {
    if ($line -eq '----------') { $listed = $true }
    if (!$listed -or $line -notmatch '^Path = (.+)$') { continue }
    $relative = $Matches[1].Replace('\','/')
    if ($relative -notmatch '^[\w.$ -]+(?:/[\w.$ -]+)*$' -or $relative.Split('/') -contains '..' -or $relative.Split('/') -contains '.') {
        throw 'The installer contains an unsafe path.'
    }
    $relative
}
foreach ($name in $legal) {
    if (@($payload | Where-Object { $_.EndsWith("/$name", [StringComparison]::Ordinal) }).Count -ne 1) {
        throw "Installer lacks a unique legal resource: $name."
    }
}
$pePaths = @($payload | Where-Object { $_ -match '\.(exe|dll)$' })
if ("$($settings.Name).exe" -notin $pePaths) { throw 'Installer has no program executable.' }
foreach ($required in @('System.dll','nsDialogs.dll','StartMenu.dll','NSISdl.dll','nsis_tauri_utils.dll')) {
    if (@($pePaths | Where-Object { ($_ -split '/')[-1] -ieq $required }).Count -ne 1) {
        throw "Installer lacks an expected PE: $required."
    }
}
$temp = [IO.Path]::GetTempPath()
$stage = New-ReleaseStage $temp
try {
    & $sevenZip x "-o$stage" -aos -bso0 -bsp0 -- $setupPath
    if ($LASTEXITCODE) { throw 'Unable to extract the NSIS installer.' }
    foreach ($path in $pePaths) {
        Assert-ReleaseSignature -Path (Join-Path $stage $path) -ExpectedThumbprint $expectedThumbprint -AllowUnsigned:$AllowUnsigned
    }
    foreach ($name in $legal) {
        $relative = @($payload | Where-Object { $_.EndsWith("/$name", [StringComparison]::Ordinal) })[0]
        if ((Get-ReleaseHash (Join-Path $stage $relative)) -cne (Get-ReleaseHash (Join-Path $distPath $name))) {
            throw "Installer legal resource differs: $name."
        }
    }
} finally { Remove-ReleaseStage -Stage $stage -Parent $temp }

if ($InstalledDirectory) {
    $installed = (Resolve-Path -LiteralPath $InstalledDirectory).Path
    Assert-ReleaseSignature -Path (Join-Path $installed 'uninstall.exe') -ExpectedThumbprint $expectedThumbprint -AllowUnsigned:$AllowUnsigned
    $installedApp = Join-Path $installed "$($settings.Name).exe"
    Assert-ReleaseSignature -Path $installedApp -ExpectedThumbprint $expectedThumbprint -AllowUnsigned:$AllowUnsigned
}
Write-Output "Verified complete $($manifest.profile) file set and $($pePaths.Count) extracted installer PE files."
if (!$InstalledDirectory) { Write-Output 'Installed uninstaller verification remains pending.' }
