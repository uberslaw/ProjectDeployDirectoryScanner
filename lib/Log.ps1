$script:ScanLogPath = $null

function Start-ScanLog {
    param([string]$Path)
    $directory = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $script:ScanLogPath = $Path
    if (-not (Test-Path -LiteralPath $Path)) {
        $utf8 = New-Object System.Text.UTF8Encoding $true
        [System.IO.File]::WriteAllText($Path, '', $utf8)
    }
}

function Write-ScanLog {
    param([string]$Message)
    $line = '{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    if ([string]::IsNullOrWhiteSpace($script:ScanLogPath)) { return }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::AppendAllText($script:ScanLogPath, $line + [Environment]::NewLine, $utf8)
}
