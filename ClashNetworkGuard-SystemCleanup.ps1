param(
    [ValidateSet("UserSessionEnding", "ManualTest", "StartupRecovery")]
    [string]$Reason = "UserSessionEnding"
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "ClashNetworkGuard-Common.ps1")

if (-not (Test-CngIsAdministrator)) {
    Write-CngLog `
        -Component "SYSTEM-CLEANUP:$Reason" `
        -Message "Administrator privileges are required."

    exit 5
}

$config = Read-CngConfig
$state = Read-CngState -Config $config
$component = "SYSTEM-CLEANUP:$Reason"
$lock = Enter-CngLock -TimeoutMilliseconds 12000

if ($null -eq $lock) {
    Write-CngLog `
        -Component $component `
        -Message "Could not acquire guard lock."

    exit 40
}

try {
    if ($null -eq $config) {
        throw "Configuration file is missing."
    }

    Write-CngLog `
        -Component $component `
        -Message "System cleanup started."

    $initialAdapters = @(Get-CngTunAdapterRecords)

    if ($initialAdapters.Count -gt 0) {
        $state.DesiredTun = $true
        $state.TunAdapters = @($initialAdapters)
    }

    Stop-CngProcesses
    Stop-CngServices -ServiceNames $config.ClashServiceNames
    Start-Sleep -Seconds 2

    $disabledRecords = @(Disable-CngTunAdapters)

    if ($disabledRecords.Count -gt 0) {
        $state.TunAdapters = @($disabledRecords)
    }

    Clear-CngDns

    $remainingProcesses = @(
        Get-Process `
            -Name "clash-verge", "verge-mihomo", "verge-mihomo-alpha", "mihomo", "clash-meta" `
            -ErrorAction SilentlyContinue
    )

    $runningServices = @()

    foreach ($name in @($config.ClashServiceNames)) {
        $service = Get-Service -Name ([string]$name) -ErrorAction SilentlyContinue

        if ($null -ne $service -and $service.Status -ne "Stopped") {
            $runningServices += $service
        }
    }

    $activeTun = @(
        Get-CngTunAdapters |
            Where-Object {
                $_.Status -eq "Up"
            }
    )

    $success = (
        $remainingProcesses.Count -eq 0 -and
        $runningServices.Count -eq 0 -and
        $activeTun.Count -eq 0
    )

    $now = [DateTimeOffset]::Now.ToString("o")
    $state.LastSystemCleanupSuccess = $success
    $state.LastSystemCleanupTime = $now
    $state.CurrentNetworkHealthy = $false
    $state.CurrentStateTime = $now

    if ($Reason -eq "UserSessionEnding") {
        $state.LastShutdownCleanupSuccess = (
            $success -and
            $state.LastUserCleanupSuccess -eq $true
        )
        $state.LastShutdownCleanupTime = $now
    }

    if ($success) {
        $state.LastError = ""
    }
    else {
        $state.LastError = "System cleanup verification failed."
    }

    Write-CngState -State $state

    if ($Reason -eq "UserSessionEnding") {
        Set-Content `
            -Path $script:CngPreShutdownDoneFile `
            -Value $now `
            -Encoding ASCII
    }

    Write-CngLog `
        -Component $component `
        -Message "System cleanup completed. Success=$success; Processes=$($remainingProcesses.Count); Services=$($runningServices.Count); ActiveTun=$($activeTun.Count)"

    if ($success) {
        exit 0
    }

    exit 22
}
catch {
    $now = [DateTimeOffset]::Now.ToString("o")
    $state.LastSystemCleanupSuccess = $false
    $state.LastSystemCleanupTime = $now

    if ($Reason -eq "UserSessionEnding") {
        $state.LastShutdownCleanupSuccess = $false
        $state.LastShutdownCleanupTime = $now
    }

    $state.CurrentNetworkHealthy = $false
    $state.CurrentStateTime = $now
    $state.LastError = $_.Exception.Message
    Write-CngState -State $state

    if ($Reason -eq "UserSessionEnding") {
        Set-Content `
            -Path $script:CngPreShutdownDoneFile `
            -Value $now `
            -Encoding ASCII `
            -ErrorAction SilentlyContinue
    }

    Write-CngLog `
        -Component $component `
        -Message "Unhandled error: $($_.Exception.Message)"

    exit 99
}
finally {
    if ($null -ne $lock) {
        $lock.Dispose()
    }
}
