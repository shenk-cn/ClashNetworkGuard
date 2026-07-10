param(
    [ValidateSet("Auto", "On", "Off")]
    [string]$DesiredSystemProxy = "Auto",

    [ValidateSet("Auto", "On", "Off")]
    [string]$DesiredTun = "Auto"
)

$ErrorActionPreference = "Stop"
$installDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$commonScript = Join-Path $installDir "ClashNetworkGuard-Common.ps1"
$startupScript = Join-Path $installDir "ClashNetworkGuard-Startup.ps1"
$logFile = Join-Path $installDir "ClashNetworkGuard.log"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

if (-not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -DesiredSystemProxy $DesiredSystemProxy -DesiredTun $DesiredTun"
    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait
    exit $LASTEXITCODE
}

. $commonScript
$config = Read-CngConfig
$state = Read-CngState -Config $config

switch ($DesiredSystemProxy) {
    "On"  { $state.DesiredSystemProxy = $true }
    "Off" { $state.DesiredSystemProxy = $false }
}

switch ($DesiredTun) {
    "On"  { $state.DesiredTun = $true }
    "Off" { $state.DesiredTun = $false }
}

$state.ManualTestActive = $false
$state.ManualTestStartedAt = ""
$state.ShutdownCycleActive = $true
$state.ShutdownCycleStartedAt = [DateTimeOffset]::Now.ToString("o")
$state.LastError = ""
Write-CngState -State $state

Write-Host ""
Write-Host "Starting ClashNetworkGuard repair..." -ForegroundColor Cyan
Write-Host "DesiredSystemProxy=$($state.DesiredSystemProxy)"
Write-Host "DesiredTun=$($state.DesiredTun)"

& powershell.exe `
    -NoProfile `
    -NonInteractive `
    -ExecutionPolicy Bypass `
    -File $startupScript

$result = $LASTEXITCODE
Write-Host "Repair result: $result"

if ($result -ne 0) {
    Write-Host "Repair failed. Windows system proxy remains disabled for safety." -ForegroundColor Red
    Get-Content $logFile -Tail 180
    exit $result
}

$stateAfter = Read-CngState -Config $config
$finalUrl = "https://www.google.com"

if ($stateAfter.DesiredSystemProxy -ne $true -and
    $stateAfter.DesiredTun -ne $true) {
    $finalUrl = "https://www.baidu.com"
}

$final = Test-CngHttps `
    -Url $finalUrl `
    -UseSystemProxy `
    -TimeoutSeconds 15

if (-not $final.Success) {
    Write-Host "Repair completed, but the final Windows-path HTTPS test failed." -ForegroundColor Red
    Write-Host "URL=$finalUrl; exit=$($final.ExitCode); HTTP=$($final.HttpCode); error=$($final.Error)"
    exit 31
}

Write-Host "Repair completed successfully." -ForegroundColor Green
exit 0
