<#
.SYNOPSIS
Registers the EIS Sync Agent as a Windows Scheduled Task running at startup.

.DESCRIPTION
Validates parameters, runs the agent --check preflight, stores secrets in
Machine-level environment variables (keeping them out of task arguments), and
registers a Scheduled Task that restarts automatically on failure.
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$TaskName = 'EIS-Sync-Agent',

    [ValidateNotNullOrEmpty()]
    [string]$BinaryPath = 'C:\EIS\bin\eis_sync_agent.exe',

    [ValidateNotNullOrEmpty()]
    [string]$InboxDir = 'C:\EIS\inbox',

    [ValidateNotNullOrEmpty()]
    [string]$SupabaseUrl = 'https://<YOUR_PROJECT_REF>.supabase.co',

    [ValidateNotNullOrEmpty()]
    [string]$ApiKey = '<YOUR_EIS_API_KEY>',

    [ValidateNotNullOrEmpty()]
    [string]$Connector = 'generic_pos',

    [string]$TaxpayerId = '',

    [string]$HmacSecret = '<YOUR_HMAC_SECRET>',

    [ValidateRange(1, 86400)]
    [int]$PollSeconds = 5,

    [ValidateRange(1, 100)]
    [int]$MaxRetries = 5,

    [ValidateRange(0, 60000)]
    [int]$SettleMs = 300,

    [ValidateNotNullOrEmpty()]
    [string]$LogFile = 'C:\EIS\logs\eis_sync_agent.log',

    [switch]$AllowInsecureHttp
)

$ErrorActionPreference = 'Stop'

# Gene - Dec, 25, 2026: reject unreplaced placeholders and unsafe URLs before registering task
function Assert-ReplacedPlaceholder {
    param(
        [string]$Value,
        [string]$ParamName
    )
    if ($Value -match '<YOUR_[A-Z0-9_]+>') {
        throw "Parameter -$ParamName still contains a placeholder ($Value). Pass a real value before installing."
    }
}

Assert-ReplacedPlaceholder -Value $SupabaseUrl -ParamName 'SupabaseUrl'
Assert-ReplacedPlaceholder -Value $ApiKey -ParamName 'ApiKey'
if (-not [string]::IsNullOrWhiteSpace($TaxpayerId)) {
    Assert-ReplacedPlaceholder -Value $TaxpayerId -ParamName 'TaxpayerId'
}
if (-not [string]::IsNullOrWhiteSpace($HmacSecret) -and $HmacSecret -ne '<YOUR_HMAC_SECRET>') {
    Assert-ReplacedPlaceholder -Value $HmacSecret -ParamName 'HmacSecret'
}
elseif ($HmacSecret -eq '<YOUR_HMAC_SECRET>') {
    # Leave HMAC disabled unless the operator supplies a real secret.
    $HmacSecret = ''
}

$parsedUri = $null
if (-not [Uri]::TryCreate($SupabaseUrl, [UriKind]::Absolute, [ref]$parsedUri)) {
    throw "Invalid -SupabaseUrl: $SupabaseUrl"
}
if ($parsedUri.Scheme -ne 'https' -and -not $AllowInsecureHttp) {
    throw "Refusing non-HTTPS -SupabaseUrl ($SupabaseUrl). Pass -AllowInsecureHttp only for local testing."
}

if (-not (Test-Path -LiteralPath $BinaryPath -PathType Leaf)) {
    throw "Agent binary not found at: $BinaryPath"
}

New-Item -ItemType Directory -Path $InboxDir -Force | Out-Null
$logDir = Split-Path -Parent $LogFile
if (-not [string]::IsNullOrWhiteSpace($logDir)) {
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
}

# Run preflight check before registering the scheduled task.
$env:EIS_SUPABASE_URL = $SupabaseUrl
$env:EIS_API_KEY = $ApiKey
$env:EIS_INBOX_DIR = $InboxDir
$env:EIS_CONNECTOR = $Connector
$env:EIS_POLL_SECONDS = "$PollSeconds"
$env:EIS_MAX_RETRIES = "$MaxRetries"
$env:EIS_SETTLE_MS = "$SettleMs"
$env:EIS_LOG_FILE = $LogFile
if (-not [string]::IsNullOrWhiteSpace($TaxpayerId)) {
    $env:EIS_TAXPAYER_ID = $TaxpayerId
}
if (-not [string]::IsNullOrWhiteSpace($HmacSecret)) {
    $env:EIS_HMAC_SECRET = $HmacSecret
}
if ($AllowInsecureHttp) {
    $env:EIS_ALLOW_INSECURE_HTTP = 'true'
}

& $BinaryPath --check
if ($LASTEXITCODE -ne 0) {
    throw "Preflight check failed with exit code $LASTEXITCODE."
}

# Persist settings at Machine scope so SYSTEM can read credentials without exposing them in CLI args.
[System.Environment]::SetEnvironmentVariable('EIS_SUPABASE_URL', $SupabaseUrl, 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_API_KEY', $ApiKey, 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_INBOX_DIR', $InboxDir, 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_CONNECTOR', $Connector, 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_POLL_SECONDS', "$PollSeconds", 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_MAX_RETRIES', "$MaxRetries", 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_SETTLE_MS', "$SettleMs", 'Machine')
[System.Environment]::SetEnvironmentVariable('EIS_LOG_FILE', $LogFile, 'Machine')
if (-not [string]::IsNullOrWhiteSpace($TaxpayerId)) {
    [System.Environment]::SetEnvironmentVariable('EIS_TAXPAYER_ID', $TaxpayerId, 'Machine')
}
if (-not [string]::IsNullOrWhiteSpace($HmacSecret)) {
    [System.Environment]::SetEnvironmentVariable('EIS_HMAC_SECRET', $HmacSecret, 'Machine')
}
if ($AllowInsecureHttp) {
    [System.Environment]::SetEnvironmentVariable('EIS_ALLOW_INSECURE_HTTP', 'true', 'Machine')
}

$action = New-ScheduledTaskAction -Execute $BinaryPath -WorkingDirectory (Split-Path -Parent $BinaryPath)
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Days 0)
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $action `
    -Trigger $trigger `
    -Settings $settings `
    -Principal $principal `
    -Force | Out-Null

Write-Output "Registered Windows Scheduled Task '$TaskName' for $BinaryPath (inbox: $InboxDir)."
