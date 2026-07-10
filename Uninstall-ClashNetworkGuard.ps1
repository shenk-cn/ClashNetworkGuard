param(
    [switch]$KeepLogs
)

$ErrorActionPreference = "Stop"

$GuardServiceName = "ClashNetworkGuard"
$StartupTaskName = "Clash Network Guard Startup"
$PreShutdownTaskName = "Clash Network Guard PreShutdown"
$InstallDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$ConfigFile = Join-Path $InstallDir "config.xml"
$StateFile = Join-Path $InstallDir "state.json"
$LogFile = Join-Path $InstallDir "ClashNetworkGuard.log"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

function Restore-ServiceStartMode {
    param(
        [string]$Name,
        [string]$Mode
    )

    switch -Regex ($Mode) {
        "Auto" {
            Set-Service -Name $Name -StartupType Automatic -ErrorAction SilentlyContinue
            break
        }
        "Manual" {
            Set-Service -Name $Name -StartupType Manual -ErrorAction SilentlyContinue
            break
        }
        "Disabled" {
            Set-Service -Name $Name -StartupType Disabled -ErrorAction SilentlyContinue
            break
        }
    }
}

if (-not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""

    if ($KeepLogs) {
        $arguments += " -KeepLogs"
    }

    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait
    exit
}

$config = $null
$state = $null

if (Test-Path $ConfigFile) {
    $config = Import-Clixml $ConfigFile
}

if (Test-Path $StateFile) {
    try {
        $state = Get-Content $StateFile -Raw | ConvertFrom-Json
    }
    catch {
    }
}

$proxyPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

if (Test-Path $proxyPath) {
    Set-ItemProperty `
        -Path $proxyPath `
        -Name ProxyEnable `
        -Type DWord `
        -Value 0 `
        -ErrorAction SilentlyContinue
}

Stop-ScheduledTask -TaskName $StartupTaskName -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName $PreShutdownTaskName -ErrorAction SilentlyContinue

Unregister-ScheduledTask `
    -TaskName $StartupTaskName `
    -Confirm:$false `
    -ErrorAction SilentlyContinue

Unregister-ScheduledTask `
    -TaskName $PreShutdownTaskName `
    -Confirm:$false `
    -ErrorAction SilentlyContinue

Get-Process `
    -Name "ClashNetworkGuardUserAgent" `
    -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue

if (Get-Service -Name $GuardServiceName -ErrorAction SilentlyContinue) {
    Stop-Service `
        -Name $GuardServiceName `
        -Force `
        -ErrorAction SilentlyContinue

    & sc.exe delete $GuardServiceName | Out-Null
    Start-Sleep -Seconds 2
}

if ($null -ne $config) {
    foreach ($serviceInfo in @($config.ClashServices)) {
        Restore-ServiceStartMode `
            -Name ([string]$serviceInfo.Name) `
            -Mode ([string]$serviceInfo.OriginalStartMode)

        if ($serviceInfo.WasRunning -eq $true) {
            Start-Service `
                -Name ([string]$serviceInfo.Name) `
                -ErrorAction SilentlyContinue
        }
    }

    if (Test-Path ([string]$config.AppPath)) {
        Start-Process -FilePath ([string]$config.AppPath)
    }
}

$archivePath = ""

if ($KeepLogs -and (Test-Path $LogFile)) {
    $archivePath = Join-Path `
        $env:USERPROFILE `
        ("Desktop\ClashNetworkGuard-log-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".txt")

    Copy-Item $LogFile $archivePath -Force
}

Start-Sleep -Seconds 3

if (Test-Path $InstallDir) {
    Remove-Item $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "ClashNetworkGuard v3.1.2 was removed." -ForegroundColor Green
Write-Host "Windows system proxy was left disabled for safety."
Write-Host "Clash Verge service start modes were restored."
Write-Host "Re-enable Clash Verge built-in auto-start manually if required."

if (-not [string]::IsNullOrWhiteSpace($archivePath)) {
    Write-Host "Log archive: $archivePath"
}
