#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PackageFullName,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'store-common.ps1')
$identity = Get-StoreIdentity
if (!(Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
    Import-Module Appx -UseWindowsPowerShell
}
$packages = @(Get-AppxPackage -Name $identity.Name)
$target = @($packages | Where-Object { $_.PackageFullName -ceq $PackageFullName -and $_.Publisher -ceq $identity.Publisher })
if ($target.Count -ne 1) { throw 'Install the matching Store test package in the disposable test environment before running WACK.' }
if (!$ReportPath) {
    $ReportPath = Join-Path $ReleaseRoot ('artifacts/wack/' + [guid]::NewGuid().ToString('N') + '.xml')
}
$ReportPath = [IO.Path]::GetFullPath($ReportPath)
if (Test-Path -LiteralPath $ReportPath) { throw 'WACK report already exists.' }
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $ReportPath))
& (Get-WindowsSdkTool 'appcert.exe') test -packagefullname $PackageFullName -reportoutputpath $ReportPath
if ($LASTEXITCODE -or !(Test-Path -LiteralPath $ReportPath)) { throw 'WACK did not produce a successful command result and report.' }
[xml]$report = Get-Content -Raw -LiteralPath $ReportPath
$summary = $report.SelectSingleNode('//*[@OVERALL_RESULT]')
if (!$summary -or $summary.GetAttribute('OVERALL_RESULT') -ine 'PASS') { throw "WACK did not report PASS: $ReportPath" }
Write-Output "WACK passed: $ReportPath"
