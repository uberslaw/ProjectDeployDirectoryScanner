# Local search page for a finished or partial Project Deploy scan.
# Binds to 127.0.0.1 only. It reads the output folder. It does not touch the file share.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputDir,
    [int]$Port = 8765,
    [switch]$NoBrowser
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

if (-not (Test-Path -LiteralPath $OutputDir)) {
    Write-Host "Output folder not found: $OutputDir"
    exit 2
}

$logPath = Join-Path $OutputDir 'review.log'
Start-ScanLog -Path $logPath
Write-Host ("Log file: {0}" -f $logPath)

try {
    Start-ReviewServer -OutputDir $OutputDir -HtmlPath (Join-Path $scriptRoot 'review/review.html') -Port $Port -NoBrowser:$NoBrowser
}
catch {
    Write-ScanLog -Message $_.Exception.Message
    exit 2
}
