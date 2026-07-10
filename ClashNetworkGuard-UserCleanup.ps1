param(
    [ValidateSet("SessionEnding", "ManualTest")]
    [string]$Reason = "SessionEnding",

    [switch]$PreserveDesiredState
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "ClashNetworkGuard-Common.ps1")

$config = Read-CngConfig
$state = Read-CngState -Config $config
$component = "USER-CLEANUP:$Reason"

try {
    $proxy = Get-CngCurrentUserProxy
    $now = [DateTimeOffset]::Now
    $reuseDesired = (
        [bool]$PreserveDesiredState -or
        $state.ManualTestActive -eq $true
    )

    if (-not $reuseDesired -and
        $state.ShutdownCycleActive -eq $true -and
        -not [string]::IsNullOrWhiteSpace([string]$state.ShutdownCycleStartedAt)) {
        try {
            $startedAt = [DateTimeOffset]::Parse(
                [string]$state.ShutdownCycleStartedAt
            )

            if (($now - $startedAt).TotalMinutes -lt 10) {
                $reuseDesired = $true
            }
        }
        catch {
        }
    }

    if (-not $reuseDesired -and $null -ne $proxy) {
        $state.DesiredSystemProxy = [bool]$proxy.Enabled

        if (-not [string]::IsNullOrWhiteSpace([string]$proxy.Server)) {
            $state.ProxyServer = [string]$proxy.Server
        }
    }

    $state.ShutdownCycleActive = $true
    $state.ShutdownCycleStartedAt = $now.ToString("o")
    $state.LastUserCleanupSuccess = $false
    $state.LastUserCleanupTime = $now.ToString("o")
    $state.CurrentNetworkHealthy = $false
    $state.CurrentStateTime = $now.ToString("o")
    $state.LastError = ""

    Write-CngState -State $state

    $disabled = Set-CngCurrentUserProxy `
        -Enabled $false `
        -Server ([string]$state.ProxyServer)

    $proxyAfter = Get-CngCurrentUserProxy
    $verified = (
        $disabled -and
        $null -ne $proxyAfter -and
        $proxyAfter.Enabled -eq $false
    )

    $state.LastUserCleanupSuccess = $verified
    $state.LastUserCleanupTime = [DateTimeOffset]::Now.ToString("o")

    if (-not $verified) {
        $state.LastError = "Current-user system proxy could not be verified as disabled."
    }

    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "System proxy disable result=$verified; PreserveDesiredState=$([bool]$PreserveDesiredState); DesiredSystemProxy=$($state.DesiredSystemProxy); ProxyServer=$($state.ProxyServer)"

    if ($Reason -eq "SessionEnding" -and $null -ne $config) {
        Remove-Item $script:CngPreShutdownDoneFile `
            -Force `
            -ErrorAction SilentlyContinue

        $taskName = [string]$config.PreShutdownTaskName
        $schtasks = Join-Path $env:SystemRoot "System32\schtasks.exe"

        $runResult = Invoke-CngProcess `
            -FilePath $schtasks `
            -Arguments @("/Run", "/TN", $taskName) `
            -TimeoutSeconds 8 `
            -NoWindow

        Write-CngLog `
            -Component $component `
            -Message "Pre-shutdown task trigger exit=$($runResult.ExitCode); error=$($runResult.StandardError)"

        $deadline = (Get-Date).AddSeconds(7)

        while ((Get-Date) -lt $deadline) {
            if (Test-Path $script:CngPreShutdownDoneFile) {
                Write-CngLog `
                    -Component $component `
                    -Message "Elevated system cleanup completion marker detected."

                break
            }

            Start-Sleep -Milliseconds 300
        }
    }

    if ($verified) {
        exit 0
    }

    exit 21
}
catch {
    $state.LastUserCleanupSuccess = $false
    $state.LastUserCleanupTime = [DateTimeOffset]::Now.ToString("o")
    $state.LastError = $_.Exception.Message
    Write-CngState -State $state

    Write-CngLog `
        -Component $component `
        -Message "Unhandled error: $($_.Exception.Message)"

    exit 99
}
