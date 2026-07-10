$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "ClashNetworkGuard-Common.ps1")

$config = Read-CngConfig
$state = Read-CngState -Config $config
$component = "STARTUP"
$lock = Enter-CngLock -TimeoutMilliseconds 20000

if ($null -eq $lock) {
    Write-CngLog `
        -Component $component `
        -Message "Could not acquire guard lock."

    exit 40
}

function Invoke-CngCleanBaseline {
    param(
        $Config,
        $State
    )

    [void](Set-CngCurrentUserProxy `
        -Enabled $false `
        -Server ([string]$State.ProxyServer))

    Stop-CngProcesses
    Stop-CngServices -ServiceNames $Config.ClashServiceNames
    Start-Sleep -Seconds 2

    $records = @(Disable-CngTunAdapters)

    if ($records.Count -gt 0) {
        $State.TunAdapters = @($records)
    }

    Clear-CngDns
}

function Start-CngStack {
    param(
        $Config,
        $State
    )

    if ($State.DesiredTun -eq $true) {
        Enable-CngSavedTunAdapters -Records $State.TunAdapters
        Start-Sleep -Seconds 1
    }

    Start-CngServices -ServiceNames $Config.ClashServiceNames

    return Start-CngApplication -AppPath ([string]$Config.AppPath)
}

try {
    if ($null -eq $config) {
        throw "Configuration file is missing."
    }

    if ([string]::IsNullOrWhiteSpace([string]$state.ProxyServer)) {
        $state.ProxyServer = [string]$config.ProxyServer
    }

    $endpoint = Get-CngLocalProxyEndpoint `
        -ProxyServer ([string]$state.ProxyServer)

    if ($null -eq $endpoint) {
        throw "No valid local proxy endpoint is configured."
    }

    $now = [DateTimeOffset]::Now.ToString("o")
    $state.LastStartupRecoveryAttempted = $true
    $state.LastStartupRecoverySuccess = $false
    $state.LastStartupRecoveryTime = $now
    $state.CurrentNetworkHealthy = $false
    $state.CurrentStateTime = $now
    $state.LastError = ""
    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "Startup recovery started. LastShutdownCleanupSuccess=$($state.LastShutdownCleanupSuccess); DesiredProxy=$($state.DesiredSystemProxy); DesiredTun=$($state.DesiredTun)"

    Invoke-CngCleanBaseline -Config $config -State $state
    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "Residual proxy, Clash processes, services, TUN and DNS state cleaned."

    $directResult = Wait-CngHttps `
        -Urls @($config.DirectTestUrls) `
        -TimeoutSeconds ([int]$config.DirectTimeoutSeconds) `
        -LogComponent $component

    if (-not $directResult.Success) {
        $state.LastError = "Direct HTTPS did not become ready."
        $state.LastStartupRecoveryTime = [DateTimeOffset]::Now.ToString("o")
        $state.CurrentStateTime = $state.LastStartupRecoveryTime
        Write-CngState -State $state

        Write-CngLog `
            -Component $component `
            -Message "Direct HTTPS did not become ready. Clash remains stopped and system proxy remains disabled."

        exit 20
    }

    $started = Start-CngStack -Config $config -State $state

    if (-not $started) {
        throw "Clash Verge could not be started: $($config.AppPath)"
    }

    Write-CngLog `
        -Component $component `
        -Message "Clash stack started."

    $proxyResult = Wait-CngHttps `
        -Urls @($config.ProxyTestUrls) `
        -ProxyAddress $endpoint.CurlAddress `
        -TimeoutSeconds ([int]$config.ProxyTimeoutSeconds) `
        -LogComponent $component

    if (-not $proxyResult.Success) {
        Write-CngLog `
            -Component $component `
            -Message "First proxy HTTPS phase failed. Performing one clean retry."

        Invoke-CngCleanBaseline -Config $config -State $state
        Write-CngState -State $state

        $retryDirect = Wait-CngHttps `
            -Urls @($config.DirectTestUrls) `
            -TimeoutSeconds ([int]$config.RetryDirectTimeoutSeconds) `
            -LogComponent $component

        if ($retryDirect.Success) {
            $started = Start-CngStack -Config $config -State $state

            if ($started) {
                $proxyResult = Wait-CngHttps `
                    -Urls @($config.ProxyTestUrls) `
                    -ProxyAddress $endpoint.CurlAddress `
                    -TimeoutSeconds ([int]$config.ProxyRetryTimeoutSeconds) `
                    -LogComponent $component
            }
        }
    }

    if (-not $proxyResult.Success) {
        [void](Set-CngCurrentUserProxy `
            -Enabled $false `
            -Server ([string]$state.ProxyServer))

        $state.LastStartupRecoverySuccess = $false
        $state.LastStartupRecoveryTime = [DateTimeOffset]::Now.ToString("o")
        $state.CurrentNetworkHealthy = $false
        $state.CurrentStateTime = $state.LastStartupRecoveryTime
        $state.LastError = "Proxy HTTPS failed after the clean retry."
        Write-CngState -State $state

        Write-CngLog `
            -Component $component `
            -Message "Proxy HTTPS failed after retry. System proxy remains disabled."

        exit 30
    }

    if ($state.DesiredSystemProxy -eq $true) {
        $restored = Set-CngCurrentUserProxy `
            -Enabled $true `
            -Server ([string]$state.ProxyServer)

        if (-not $restored) {
            throw "Proxy HTTPS succeeded, but Windows system proxy could not be restored."
        }

        Write-CngLog `
            -Component $component `
            -Message "Windows system proxy restored."
    }
    else {
        [void](Set-CngCurrentUserProxy `
            -Enabled $false `
            -Server ([string]$state.ProxyServer))

        Write-CngLog `
            -Component $component `
            -Message "Windows system proxy was previously disabled and remains disabled."
    }

    $state.ShutdownCycleActive = $false
    $state.ManualTestActive = $false
    $state.ManualTestStartedAt = ""
    $state.LastStartupRecoveryAttempted = $true
    $state.LastStartupRecoverySuccess = $true
    $state.LastStartupRecoveryTime = [DateTimeOffset]::Now.ToString("o")
    $state.CurrentNetworkHealthy = $true
    $state.CurrentStateTime = $state.LastStartupRecoveryTime
    $state.LastError = ""
    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "Startup recovery completed successfully."

    exit 0
}
catch {
    try {
        [void](Set-CngCurrentUserProxy -Enabled $false -Server "")
    }
    catch {
    }

    $state.LastStartupRecoveryAttempted = $true
    $state.LastStartupRecoverySuccess = $false
    $state.LastStartupRecoveryTime = [DateTimeOffset]::Now.ToString("o")
    $state.CurrentNetworkHealthy = $false
    $state.CurrentStateTime = $state.LastStartupRecoveryTime
    $state.LastError = $_.Exception.Message
    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "Unhandled startup error: $($_.Exception.Message)"

    exit 99
}
finally {
    if ($null -ne $lock) {
        $lock.Dispose()
    }
}
