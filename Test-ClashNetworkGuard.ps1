$ErrorActionPreference = "Stop"

$installDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$commonScript = Join-Path $installDir "ClashNetworkGuard-Common.ps1"
$userCleanup = Join-Path $installDir "ClashNetworkGuard-UserCleanup.ps1"
$systemCleanup = Join-Path $installDir "ClashNetworkGuard-SystemCleanup.ps1"
$startup = Join-Path $installDir "ClashNetworkGuard-Startup.ps1"
$logFile = Join-Path $installDir "ClashNetworkGuard.log"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

if (-not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait
    exit $LASTEXITCODE
}

. $commonScript

$config = Read-CngConfig
$state = Read-CngState -Config $config
$proxyBefore = Get-CngCurrentUserProxy

# Start a transaction before any destructive test step. Repeated tests reuse
# the original intent instead of treating a temporary ProxyEnable=0 as a new
# user preference.
if ($state.ManualTestActive -ne $true) {
    if ($null -ne $proxyBefore -and $proxyBefore.Enabled -eq $true) {
        $state.DesiredSystemProxy = $true

        if (-not [string]::IsNullOrWhiteSpace([string]$proxyBefore.Server)) {
            $state.ProxyServer = [string]$proxyBefore.Server
        }
    }

    $state.ManualTestOriginalDesiredSystemProxy =
        [bool]$state.DesiredSystemProxy
    $state.ManualTestOriginalDesiredTun = [bool]$state.DesiredTun
}
else {
    $state.DesiredSystemProxy =
        [bool]$state.ManualTestOriginalDesiredSystemProxy
    $state.DesiredTun = [bool]$state.ManualTestOriginalDesiredTun
}

$state.ManualTestActive = $true
$state.ManualTestStartedAt = [DateTimeOffset]::Now.ToString("o")
$state.ShutdownCycleActive = $true
$state.ShutdownCycleStartedAt = $state.ManualTestStartedAt
Write-CngState -State $state

Write-Host ""
Write-Host "========== ClashNetworkGuard v3.1.2 Manual Test ==========" -ForegroundColor Cyan
Write-Host "Clash Verge and Mihomo will be stopped and restarted." -ForegroundColor Yellow
Write-Host "The startup recovery phase always runs, even if cleanup reports an error." -ForegroundColor Yellow
Write-Host ""

$userResult = -1
$systemResult = -1
$startupResult = -1
$cleanupFailure = 0

try {
    & powershell.exe `
        -NoProfile `
        -NonInteractive `
        -ExecutionPolicy Bypass `
        -File $userCleanup `
        -Reason ManualTest `
        -PreserveDesiredState

    $userResult = $LASTEXITCODE
    Write-Host "User proxy cleanup result: $userResult"

    if ($userResult -ne 0 -and $cleanupFailure -eq 0) {
        $cleanupFailure = $userResult
    }

    & powershell.exe `
        -NoProfile `
        -NonInteractive `
        -ExecutionPolicy Bypass `
        -File $systemCleanup `
        -Reason ManualTest

    $systemResult = $LASTEXITCODE
    Write-Host "System/TUN cleanup result: $systemResult"

    if ($systemResult -ne 0 -and $cleanupFailure -eq 0) {
        $cleanupFailure = $systemResult
    }
}
finally {
    Write-Host ""
    Write-Host "Running guarded startup and recovery..."

    & powershell.exe `
        -NoProfile `
        -NonInteractive `
        -ExecutionPolicy Bypass `
        -File $startup

    $startupResult = $LASTEXITCODE
    Write-Host "Startup recovery result: $startupResult"
}

if ($startupResult -ne 0) {
    Write-Host ""
    Write-Host "STARTUP RECOVERY FAILED." -ForegroundColor Red
    Write-Host "Windows system proxy remains disabled for safety."
    Write-Host "Run Repair-ClashNetworkGuard.ps1 after reviewing the log."
    Write-Host ""
    Get-Content $logFile -Tail 180
    exit $startupResult
}

# Startup already performs real direct and explicit-proxy HTTPS checks. This
# final check verifies applications using the restored Windows proxy state.
$stateAfter = Read-CngState -Config $config
$finalUrl = "https://www.google.com"

if ($stateAfter.DesiredSystemProxy -ne $true -and
    $stateAfter.DesiredTun -ne $true) {
    $finalUrl = "https://www.baidu.com"
}

$finalResult = Test-CngHttps `
    -Url $finalUrl `
    -UseSystemProxy `
    -TimeoutSeconds 15

if (-not $finalResult.Success) {
    Write-Host ""
    Write-Host "Startup recovered, but the final Windows-path HTTPS test failed." -ForegroundColor Red
    Write-Host "URL=$finalUrl; exit=$($finalResult.ExitCode); HTTP=$($finalResult.HttpCode); error=$($finalResult.Error)"
    Get-Content $logFile -Tail 180
    exit 31
}

if ($cleanupFailure -ne 0) {
    Write-Host ""
    Write-Host "NETWORK RECOVERED, BUT A CLEANUP CHECK REPORTED AN ERROR." -ForegroundColor Yellow
    Write-Host "Cleanup result: $cleanupFailure"
    Get-Content $logFile -Tail 180
    exit $cleanupFailure
}

Write-Host ""
Write-Host "MANUAL TEST PASSED." -ForegroundColor Green
Write-Host ""
Get-Content $logFile -Tail 180
exit 0
