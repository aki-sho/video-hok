. (Join-Path $PSScriptRoot 'release-common.ps1')

function Get-StoreIdentity {
    $name = ([string]$env:VIDEO_HOK_STORE_IDENTITY_NAME).Trim()
    $publisher = ([string]$env:VIDEO_HOK_STORE_PUBLISHER).Trim()
    $display = ([string]$env:VIDEO_HOK_STORE_PUBLISHER_DISPLAY_NAME).Trim()
    if (!$name -or !$publisher -or !$display) {
        throw 'Set VIDEO_HOK_STORE_IDENTITY_NAME, VIDEO_HOK_STORE_PUBLISHER and VIDEO_HOK_STORE_PUBLISHER_DISPLAY_NAME to the real Partner Center values.'
    }
    if ($name -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]{2,49}$' -or $publisher -notmatch '^CN=\S' -or
        @($name,$publisher,$display).Where({ $_ -match '(?i)placeholder|partner_center|example\.(com|org|net)' }).Count) {
        throw 'Invalid or placeholder Partner Center identity values.'
    }
    return @{ Name = $name; Publisher = $publisher; DisplayName = $display }
}

function New-StoreManifest($Identity, $Settings) {
    [xml]$xml = Get-Content -Raw -LiteralPath (Join-Path $ReleaseRoot 'packaging/store/AppxManifest.xml')
    $xml.Package.Identity.SetAttribute('Name', $Identity.Name)
    $xml.Package.Identity.SetAttribute('Publisher', $Identity.Publisher)
    $xml.Package.Identity.SetAttribute('Version', "$($Settings.Version).0")
    $xml.Package.Properties.PublisherDisplayName = $Identity.DisplayName
    return $xml
}

function Get-WindowsSdkTool([string]$Name) {
    $tools = @(
        Get-ChildItem -LiteralPath (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin') -Directory -ErrorAction SilentlyContinue |
            Where-Object Name -Match '^\d+\.\d+\.\d+\.\d+$' | Sort-Object { [version]$_.Name } -Descending |
            ForEach-Object { Join-Path $_.FullName "x64/$Name" }
        Join-Path ${env:ProgramFiles(x86)} "Windows Kits/10/App Certification Kit/$Name"
    )
    foreach ($tool in $tools) {
        if (Test-Path -LiteralPath $tool -PathType Leaf) { return $tool }
    }
    throw "Install a Windows SDK providing $Name."
}
