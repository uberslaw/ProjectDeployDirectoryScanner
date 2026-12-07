# Read-only Project Deploy folder scanner.
# Run this on a Windows PC that can already open the Projects share.
# It lists folders and reads access control lists. It never changes permissions.

[CmdletBinding()]
param(
    [string]$Config,
    [string[]]$Root,
    [string]$OutputDir,
    [switch]$Resume,
    [switch]$SelfTest,
    [int]$DelayMs,
    [int]$MaxProjects
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$scriptRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptRoot)) { $scriptRoot = (Get-Location).Path }
. (Join-Path $scriptRoot 'lib/Json.ps1')
. (Join-Path $scriptRoot 'lib/Classify.ps1')
. (Join-Path $scriptRoot 'lib/Log.ps1')
. (Join-Path $scriptRoot 'lib/Report.ps1')
. (Join-Path $scriptRoot 'lib/Scan.ps1')
. (Join-Path $scriptRoot 'lib/Review.ps1')
. (Join-Path $scriptRoot 'lib/SelfTest.ps1')

function Get-ScanConfigObject {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Config file not found: $Path. Copy config.example.json to config.json and set the Projects roots."
    }
    $raw = [System.IO.File]::ReadAllText($Path)
    $parsed = ConvertFrom-ScanJsonText -Text $raw
    if ($null -eq $parsed) { throw "Config file is empty: $Path" }
    return $parsed
}

function Get-ConfiguredRoots {
    param($ConfigObject, $RootArgument)
    $roots = New-Object System.Collections.Generic.List[string]
    $fromArgument = $false
    foreach ($item in (Get-ScanItems $RootArgument)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$item)) {
            [void]$roots.Add([string]$item)
            $fromArgument = $true
        }
    }
    if (-not $fromArgument -and $null -ne $ConfigObject) {
        $configured = Get-ScanProp -Object $ConfigObject -Name 'roots'
        foreach ($item in (Get-ScanItems $configured)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$item)) { [void]$roots.Add([string]$item) }
        }
    }
    Out-Single $roots
}

if ($SelfTest) {
    $selfLog = Join-Path $scriptRoot 'output/selftest.log'
    Write-Host ("Log file: {0}" -f $selfLog)
    $code = Invoke-ProjectDeploySelfTest -ScriptRoot $scriptRoot -LogPath $selfLog
    exit $code
}

$configPath = $Config
if ([string]::IsNullOrWhiteSpace($configPath)) {
    $beside = Join-Path $scriptRoot 'config.json'
    if (Test-Path -LiteralPath $beside) { $configPath = $beside }
}

$configObject = $null
if (-not [string]::IsNullOrWhiteSpace($configPath)) {
    $configObject = Get-ScanConfigObject -Path $configPath
}
elseif (-not $PSBoundParameters.ContainsKey('Root')) {
    Write-Host "No config file was found. Copy config.example.json to config.json and set the Projects roots, or pass -Root."
    exit 2
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    if ($Resume) {
        Write-Host "Resume requires -OutputDir pointing at an existing output folder."
        exit 2
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $OutputDir = Join-Path (Join-Path $scriptRoot 'output') $stamp
}

$jsonlPath = Join-Path $OutputDir 'scan.jsonl'
if ($Resume -and -not (Test-Path -LiteralPath $jsonlPath)) {
    Write-Host "Nothing to resume. scan.jsonl was not found in $OutputDir."
    exit 2
}
if (-not $Resume -and (Test-Path -LiteralPath $jsonlPath)) {
    Write-Host "This folder already contains scan.jsonl. Pass -Resume to continue it, or choose a new -OutputDir."
    exit 2
}

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
$logPath = Join-Path $OutputDir 'scan.log'
Start-ScanLog -Path $logPath
Write-Host ("Log file: {0}" -f $logPath)
Write-ScanLog -Message ("Log file: {0}" -f $logPath)
Write-ScanLog -Message ("Output folder: {0}" -f $OutputDir)

if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-ScanLog -Message "Windows PowerShell 5.1 or newer is required."
    exit 2
}
if ($env:OS -ne 'Windows_NT') {
    Write-ScanLog -Message "Scanning requires Windows on a PC that can open the UNC path. Run -SelfTest on this machine to check the verdict rules without the share."
    exit 2
}

$roots = Get-ConfiguredRoots -ConfigObject $configObject -RootArgument $Root
if ($roots.Count -eq 0) {
    Write-ScanLog -Message "No Projects roots were configured. Add them to config.json or pass -Root."
    exit 2
}

$usable = 0
foreach ($item in $roots) {
    if (Test-Path -LiteralPath $item) { $usable++ }
}
if ($usable -eq 0) {
    Write-ScanLog -Message "None of the configured root paths exist from this PC. Check the UNC path and that this account can list it."
    foreach ($item in $roots) { Write-ScanLog -Message ("Root: {0}" -f $item) }
    exit 2
}

$delay = 0
if ($PSBoundParameters.ContainsKey('DelayMs')) {
    $delay = $DelayMs
}
elseif ($null -ne $configObject) {
    $configuredDelay = Get-ScanProp -Object $configObject -Name 'delayMs'
    if ($null -ne $configuredDelay -and [string]$configuredDelay -ne '') { $delay = [int]$configuredDelay }
}
$max = 0
if ($PSBoundParameters.ContainsKey('MaxProjects')) {
    $max = $MaxProjects
}
elseif ($null -ne $configObject) {
    $configuredMax = Get-ScanProp -Object $configObject -Name 'maxProjects'
    if ($null -ne $configuredMax -and [string]$configuredMax -ne '') { $max = [int]$configuredMax }
}

$state = New-ScanState -Roots @($roots) -UserName ([Environment]::UserName) -ComputerName ([Environment]::MachineName)
if ($Resume) {
    Import-ScanState -State $state -JsonlPath $jsonlPath | Out-Null
    Write-ScanLog -Message ("Resuming {0} folders already recorded." -f $state.KnownPaths.Count)
}

try {
    Invoke-ProjectDeployScan -State $state -OutputDir $OutputDir -DelayMs $delay -MaxProjects $max
}
finally {
    Write-ScanReport -State $state -OutputDir $OutputDir
}

Write-ScanLog -Message ("Report: {0}" -f (Join-Path $OutputDir 'report.html'))
Write-ScanLog -Message ("Review: powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Review-Scan.ps1 -OutputDir ""{0}""" -f $OutputDir)
if ($state.StoppedEarly) { exit 0 }
exit 0
