$ErrorActionPreference = 'Stop'
$ReleaseRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ReleaseManifest = Join-Path $ReleaseRoot 'src-tauri/Cargo.toml'
$ReleaseTarget = 'x86_64-pc-windows-msvc'
$ReleaseLegalFiles = @('LICENSE', 'EULA.txt', 'THIRD_PARTY_NOTICES.md')

function Get-ReleaseSettings {
    $package = Get-Content -Raw -LiteralPath (Join-Path $ReleaseRoot 'package.json') | ConvertFrom-Json
    $tauri = Get-Content -Raw -LiteralPath (Join-Path $ReleaseRoot 'src-tauri/tauri.conf.json') | ConvertFrom-Json
    $lock = Get-Content -Raw -LiteralPath (Join-Path $ReleaseRoot 'package-lock.json') | ConvertFrom-Json -AsHashtable
    $cargo = Get-Content -Raw -LiteralPath $ReleaseManifest
    if ($package.name -cnotmatch '^[a-z][a-z0-9-]+$' -or $package.version -notmatch '^\d+\.\d+\.\d+$' -or
        $package.version -cne $tauri.version -or $package.version -cne $lock.version -or
        $package.displayName -cne $tauri.productName -or
        $cargo -notmatch "(?m)^version = `"$([regex]::Escape($package.version))`"\s*$" -or
        $cargo -notmatch "(?m)^authors = \[`"$([regex]::Escape($tauri.bundle.publisher))`"\]\s*$") {
        throw 'Package, Tauri and Cargo release names, publisher or versions do not match.'
    }
    [pscustomobject]@{
        Name = $package.name
        Product = $tauri.productName
        Publisher = $tauri.bundle.publisher
        Version = $package.version
        Setup = "$($package.name)-Setup-$($package.version).exe"
        Portable = "$($package.name)-Portable-$($package.version).exe"
        PortableZip = "$($package.name)-Portable-$($package.version).zip"
        Notices = "$($package.name)-$($package.version)-third-party-notices.zip"
    }
}

function Get-ReleaseSource {
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git -and (Test-Path -LiteralPath (Join-Path $ReleaseRoot '.git'))) {
        $commit = & $git.Source -C $ReleaseRoot rev-parse HEAD
        if ($LASTEXITCODE -or $commit -cnotmatch '^[a-f0-9]{40}$') { throw 'Cannot resolve release source commit.' }
        $changes = @(& $git.Source -C $ReleaseRoot status --porcelain --untracked-files=normal)
        if ($LASTEXITCODE) { throw 'Cannot check release worktree.' }
        return @{ commit = $commit; tree = $(if ($changes.Count) { 'dirty' } else { 'clean' }) }
    }
    $baseline = [string]$env:VIDEO_HOK_BASE_COMMIT
    if ($baseline -and $baseline -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid baseline commit.' }
    @{ commit = $null; tree = 'snapshot'; baselineCommit = $baseline }
}

function Get-ReleaseHash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-ReleaseRustFlags {
    $separator = [string][char]31
    $pathMaps = @("--remap-path-prefix=$ReleaseRoot=/video-hok", "--remap-path-prefix=$($ReleaseRoot.Replace('\','/'))=/video-hok")
    if ($env:USERPROFILE) {
        $pathMaps += "--remap-path-prefix=$env:USERPROFILE=/build-user"
        $pathMaps += "--remap-path-prefix=$($env:USERPROFILE.Replace('\','/'))=/build-user"
    }
    $extraFlags = if ($env:CARGO_ENCODED_RUSTFLAGS) { $env:CARGO_ENCODED_RUSTFLAGS.Split([char]31) }
        elseif ($env:RUSTFLAGS) { $env:RUSTFLAGS -split '\s+' }
    (@($extraFlags | Where-Object { $_ }) + $pathMaps) -join $separator
}

function New-ReleaseMetadata([string]$Directory, $Settings, [string]$Profile, $Source) {
    $files = @(Get-ChildItem -LiteralPath $Directory -File | Sort-Object Name)
    foreach ($file in $files | Where-Object Extension -In '.exe', '.zip', '.msix') {
        $checksum = "$(Get-ReleaseHash $file.FullName)  $($file.Name)`n"
        [IO.File]::WriteAllText("$($file.FullName).sha256", $checksum, [Text.Encoding]::ASCII)
    }
    $items = foreach ($file in Get-ChildItem -LiteralPath $Directory -File | Sort-Object Name) {
        @{ name = $file.Name; size = $file.Length; sha256 = (Get-ReleaseHash $file.FullName) }
    }
    $document = @{
        schemaVersion = 1; app = $Settings.Name; product = $Settings.Product; publisher = $Settings.Publisher
        version = $Settings.Version; architecture = 'x64'; profile = $Profile; source = $Source; files = @($items)
        rust = (& rustc --version); node = (& node --version)
    }
    [IO.File]::WriteAllText((Join-Path $Directory 'release-build.json'),
        ($document | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
}

function New-ReleaseStage([string]$Parent) {
    [void][IO.Directory]::CreateDirectory($Parent)
    $stage = Join-Path (Resolve-Path -LiteralPath $Parent).Path ('.stage-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    return $stage
}

function Remove-ReleaseStage([string]$Stage, [string]$Parent) {
    if (!(Test-Path -LiteralPath $Stage)) { return }
    $resolved = (Resolve-Path -LiteralPath $Stage).Path
    $parentPath = [IO.Path]::TrimEndingDirectorySeparator((Resolve-Path -LiteralPath $Parent).Path)
    if ([IO.Path]::TrimEndingDirectorySeparator((Split-Path -Parent $resolved)) -ne $parentPath -or
        (Split-Path -Leaf $resolved) -notmatch '^\.stage-[a-f0-9]{32}$') {
        throw 'Refusing to remove a path outside the temporary release staging area.'
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}

function Initialize-ReleaseAssets([string]$Stage, [string]$NsisSourceArchive, [switch]$IncludeNsis) {
    $frontend = Join-Path $Stage 'frontend'
    Copy-Item -LiteralPath (Join-Path $ReleaseRoot 'app') -Destination $frontend -Recurse
    $legal = Join-Path $frontend 'legal'
    [void][IO.Directory]::CreateDirectory($legal)
    $supportFiles = @('PRIVACY.ja.md','PRIVACY.en.md','SUPPORT.md')
    foreach ($name in $ReleaseLegalFiles) { Copy-Item -LiteralPath (Join-Path $ReleaseRoot $name) -Destination $legal }
    foreach ($name in $supportFiles) {
        Copy-Item -LiteralPath (Join-Path $ReleaseRoot "docs/$name") -Destination $legal
    }
    $documents = @{}
    foreach ($name in $ReleaseLegalFiles + $supportFiles) {
        $documents[$name] = [IO.File]::ReadAllText((Join-Path $legal $name))
    }
    $module = 'export default ' + ($documents | ConvertTo-Json -Compress) + ';'
    [IO.File]::WriteAllText((Join-Path $frontend 'legal-documents.js'), $module, [Text.UTF8Encoding]::new($false))
    $parameters = @{ OutputDirectory = $legal; IncludeNsis = $IncludeNsis }
    if ($NsisSourceArchive) { $parameters.NsisSourceArchive = $NsisSourceArchive }
    $notices = & (Join-Path $PSScriptRoot 'third-party-notices.ps1') @parameters
    $settings = Get-ReleaseSettings
    if (!$notices -or $notices.Name -cne $settings.Notices) { throw 'Third-party notices were not generated.' }
    $page = Join-Path $frontend 'index.html'
    $html = [IO.File]::ReadAllText($page)
    [IO.File]::WriteAllText($page, $html.Replace('id="showLegal" class="text-button" hidden','id="showLegal" class="text-button"').
        Replace('./legal/third-party-notices.zip', "./legal/$($settings.Notices)"), [Text.UTF8Encoding]::new($false))
    # An absolute Windows path in frontendDist is parsed as a file URL by Tauri.
    $relative = [IO.Path]::GetRelativePath((Split-Path -Parent $ReleaseManifest), $frontend).Replace('\','/')
    if ([IO.Path]::IsPathRooted($relative)) { throw 'Staged frontend files must be on the source volume.' }
    return @{ Frontend = $relative; Legal = $legal }
}

function Get-Release7Zip {
    $command = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $installed = Join-Path $env:ProgramFiles '7-Zip/7z.exe'
    if (Test-Path -LiteralPath $installed -PathType Leaf) { return $installed }
    throw '7-Zip is required to verify the NSIS installer contents.'
}
