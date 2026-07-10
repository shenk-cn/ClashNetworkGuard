$ErrorActionPreference = "Stop"

$installDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$agentExe = Join-Path $installDir "ClashNetworkGuardUserAgent.exe"
$startupScript = Join-Path $installDir "ClashNetworkGuard-Startup.ps1"
$logFile = Join-Path $installDir "ClashNetworkGuard.log"

function Write-LogonLog {
    param([string]$Message)

    try {
        $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

        Add-Content `
            -Path $logFile `
            -Value "[$stamp] [LOGON] $Message" `
            -Encoding UTF8
    }
    catch {
    }
}

try {
    $agent = Get-Process `
        -Name "ClashNetworkGuardUserAgent" `
        -ErrorAction SilentlyContinue

    if ($null -eq $agent -and (Test-Path $agentExe)) {
        Start-Process -FilePath $agentExe
        Write-LogonLog "User agent started."
        Start-Sleep -Milliseconds 800
    }
    elseif ($null -ne $agent) {
        Write-LogonLog "User agent is already running."
    }

    & powershell.exe `
        -NoProfile `
        -NonInteractive `
        -ExecutionPolicy Bypass `
        -File $startupScript

    exit $LASTEXITCODE
}
catch {
    Write-LogonLog "Unhandled logon error: $($_.Exception.Message)"
    exit 99
}
