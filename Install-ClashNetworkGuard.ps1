param(
    [switch]$Force,

    [ValidateSet("Auto", "On", "Off")]
    [string]$DesiredSystemProxy = "Auto",

    [ValidateSet("Auto", "On", "Off")]
    [string]$DesiredTun = "Auto",

    [switch]$SkipRecovery
)

$ErrorActionPreference = "Stop"

$Version = "3.1.2"
$GuardServiceName = "ClashNetworkGuard"
$StartupTaskName = "Clash Network Guard Startup"
$PreShutdownTaskName = "Clash Network Guard PreShutdown"
$InstallDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$SourceDir = Split-Path -Parent $PSCommandPath

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

function Find-ClashVergePath {
    $oldConfig = Join-Path $InstallDir "config.xml"

    if (Test-Path $oldConfig) {
        try {
            $config = Import-Clixml $oldConfig

            if (Test-Path ([string]$config.AppPath)) {
                return [string]$config.AppPath
            }
        }
        catch {
        }
    }

    $process = Get-Process -Name "clash-verge" -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($null -ne $process) {
        try {
            if (Test-Path $process.Path) {
                return $process.Path
            }
        }
        catch {
        }
    }

    $registryPaths = @(
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )

    foreach ($registryPath in $registryPaths) {
        $entry = Get-ItemProperty $registryPath -ErrorAction SilentlyContinue |
            Where-Object {
                $_.DisplayName -like "*Clash Verge*"
            } |
            Select-Object -First 1

        if ($null -eq $entry) {
            continue
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$entry.DisplayIcon)) {
            $candidate = ([string]$entry.DisplayIcon).Trim('"')

            if ($candidate -match "^(.*?\.exe)") {
                $candidate = $Matches[1]
            }

            if (Test-Path $candidate) {
                return $candidate
            }
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$entry.InstallLocation)) {
            $candidate = Join-Path $entry.InstallLocation "clash-verge.exe"

            if (Test-Path $candidate) {
                return $candidate
            }
        }
    }

    $candidates = @(
        (Join-Path $env:ProgramFiles "Clash Verge\clash-verge.exe"),
        (Join-Path $env:ProgramFiles "Clash Verge Rev\clash-verge.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Clash Verge\clash-verge.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Clash Verge Rev\clash-verge.exe")
    )

    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $candidates += Join-Path ${env:ProgramFiles(x86)} "Clash Verge\clash-verge.exe"
        $candidates += Join-Path ${env:ProgramFiles(x86)} "Clash Verge Rev\clash-verge.exe"
    }

    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }

    return $null
}

function Get-ClashServices {
    return @(
        Get-CimInstance Win32_Service -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -ne $GuardServiceName -and
                (
                    $_.Name -match "(?i)clash[-_].*verge|verge.*service" -or
                    $_.DisplayName -match "(?i)clash.*verge"
                )
            } |
            ForEach-Object {
                [PSCustomObject]@{
                    Name = [string]$_.Name
                    DisplayName = [string]$_.DisplayName
                    OriginalStartMode = [string]$_.StartMode
                    WasRunning = ([string]$_.State -eq "Running")
                }
            }
    )
}

function Get-AutorunWarnings {
    $warnings = @()

    foreach ($path in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"
    )) {
        if (-not (Test-Path $path)) {
            continue
        }

        $properties = (Get-ItemProperty $path).PSObject.Properties |
            Where-Object {
                $_.Name -notmatch "^PS"
            }

        foreach ($property in $properties) {
            if ([string]$property.Value -match "(?i)clash-verge") {
                $warnings += "$path -> $($property.Name) = $($property.Value)"
            }
        }
    }

    return @($warnings)
}

function Remove-OldTasks {
    foreach ($name in @(
        "Clash Proxy Startup Fix",
        "Clash Verge Delayed Startup",
        $StartupTaskName,
        $PreShutdownTaskName
    )) {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue

        Unregister-ScheduledTask `
            -TaskName $name `
            -Confirm:$false `
            -ErrorAction SilentlyContinue
    }
}


function Get-StateBooleanProperty {
    param(
        $State,
        [string]$Name,
        [bool]$Default = $false
    )

    if ($null -ne $State -and
        $null -ne $State.PSObject.Properties[$Name]) {
        return [bool]$State.$Name
    }

    return $Default
}

function Find-LastHealthyIntentState {
    param([string]$BaseDirectory)

    $candidates = @()

    if (Test-Path (Join-Path $BaseDirectory "state.json")) {
        $candidates += Get-Item (Join-Path $BaseDirectory "state.json")
    }

    $candidates += @(
        Get-ChildItem `
            -Path $BaseDirectory `
            -Directory `
            -Filter "UpgradeBackup-*" `
            -ErrorAction SilentlyContinue |
            ForEach-Object {
                $candidate = Join-Path $_.FullName "state.json"

                if (Test-Path $candidate) {
                    Get-Item $candidate
                }
            }
    )

    foreach ($file in @($candidates | Sort-Object LastWriteTime -Descending)) {
        try {
            $candidateState = Get-Content $file.FullName -Raw | ConvertFrom-Json
            $healthy = (
                (Get-StateBooleanProperty -State $candidateState -Name "CurrentNetworkHealthy") -or
                (Get-StateBooleanProperty -State $candidateState -Name "LastStartupRecoverySuccess") -or
                (Get-StateBooleanProperty -State $candidateState -Name "LastStartupSuccess")
            )

            if ($healthy) {
                return $candidateState
            }
        }
        catch {
        }
    }

    return $null
}

if (-not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""

    if ($Force) {
        $arguments += " -Force"
    }

    $arguments += " -DesiredSystemProxy $DesiredSystemProxy"
    $arguments += " -DesiredTun $DesiredTun"

    if ($SkipRecovery) {
        $arguments += " -SkipRecovery"
    }

    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait
    exit
}

Write-Host ""
Write-Host "Installing ClashNetworkGuard v$Version..." -ForegroundColor Cyan
Write-Host ""

$appPath = Find-ClashVergePath

if ([string]::IsNullOrWhiteSpace($appPath)) {
    throw "Clash Verge executable was not found. Start Clash Verge and run the installer again."
}

$proxyPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
$proxyValue = Get-ItemProperty -Path $proxyPath
$proxyEnabled = ([int]$proxyValue.ProxyEnable -eq 1)
$proxyServer = [string]$proxyValue.ProxyServer

if ($proxyServer -notmatch "(?i)(127\.0\.0\.1|localhost|\[::1\]):\d{2,5}") {
    throw "A local Clash proxy endpoint was not found in Windows system proxy settings."
}

$autorunWarnings = @(Get-AutorunWarnings)

if ($autorunWarnings.Count -gt 0) {
    Write-Host "Clash Verge built-in auto-start entries were detected:" -ForegroundColor Yellow

    foreach ($warning in $autorunWarnings) {
        Write-Host "  $warning"
    }

    Write-Host ""

    if (-not $Force) {
        throw @"
Clash Verge built-in auto-start must be disabled before installation.
Open Clash Verge settings, disable auto-start/delayed startup, close the settings,
then run this installer again.

The current partial ClashNetworkGuard installation can be repaired safely by
rerunning this installer after the Clash Verge auto-start entry is removed.

Use -Force only if another startup mechanism intentionally owns this entry.
"@
    }

    Write-Host "Continuing because -Force was specified." -ForegroundColor Yellow
    Write-Host ""
}

New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null

$backupDir = Join-Path $InstallDir ("UpgradeBackup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

foreach ($name in @(
    "config.xml",
    "state.json",
    "ClashNetworkGuard.log"
)) {
    $source = Join-Path $InstallDir $name

    if (Test-Path $source) {
        Copy-Item $source (Join-Path $backupDir $name) -Force
    }
}

$oldLogPath = Join-Path $InstallDir "ClashNetworkGuard.log"

if (Test-Path $oldLogPath) {
    $historyName = "ClashNetworkGuard-history-" +
        (Get-Date -Format "yyyyMMdd-HHmmss") + ".log"

    Move-Item `
        $oldLogPath `
        (Join-Path $InstallDir $historyName) `
        -Force `
        -ErrorAction SilentlyContinue
}

$oldState = $null
$oldStatePath = Join-Path $InstallDir "state.json"

if (Test-Path $oldStatePath) {
    try {
        $oldState = Get-Content $oldStatePath -Raw | ConvertFrom-Json
    }
    catch {
    }
}

$oldConfig = $null
$oldConfigPath = Join-Path $InstallDir "config.xml"

if (Test-Path $oldConfigPath) {
    try {
        $oldConfig = Import-Clixml $oldConfigPath
    }
    catch {
    }
}

Get-Process `
    -Name "ClashNetworkGuardUserAgent" `
    -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue

Remove-OldTasks

if (Get-Service -Name $GuardServiceName -ErrorAction SilentlyContinue) {
    Stop-Service `
        -Name $GuardServiceName `
        -Force `
        -ErrorAction SilentlyContinue

    & sc.exe delete $GuardServiceName | Out-Null
    Start-Sleep -Seconds 2
}

$requiredFiles = @(
    "ClashNetworkGuard-Common.ps1",
    "ClashNetworkGuard-UserCleanup.ps1",
    "ClashNetworkGuard-SystemCleanup.ps1",
    "ClashNetworkGuard-MinimalShutdown.ps1",
    "ClashNetworkGuard-Startup.ps1",
    "ClashNetworkGuard-Logon.ps1",
    "ClashNetworkGuardService.cs",
    "ClashNetworkGuardUserAgent.cs",
    "Check-ClashNetworkGuard.ps1",
    "Test-ClashNetworkGuard.ps1",
    "Repair-ClashNetworkGuard.ps1",
    "Repair.cmd",
    "Uninstall-ClashNetworkGuard.ps1",
    "README.md",
    "CHANGELOG.md",
    "VERSION.txt"
)

foreach ($name in $requiredFiles) {
    $source = Join-Path $SourceDir $name

    if (-not (Test-Path $source)) {
        throw "Required package file is missing: $source"
    }

    Copy-Item $source (Join-Path $InstallDir $name) -Force
}

$userIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
$userName = $userIdentity.Name
$userSid = $userIdentity.User.Value

$clashServices = @(Get-ClashServices)

if ($null -ne $oldConfig -and
    $null -ne $oldConfig.PSObject.Properties["ClashServices"]) {
    foreach ($serviceInfo in $clashServices) {
        $oldServiceInfo = @(
            $oldConfig.ClashServices |
                Where-Object {
                    [string]$_.Name -eq [string]$serviceInfo.Name
                }
        ) | Select-Object -First 1

        if ($null -ne $oldServiceInfo) {
            if (-not [string]::IsNullOrWhiteSpace(
                [string]$oldServiceInfo.OriginalStartMode
            )) {
                $serviceInfo.OriginalStartMode =
                    [string]$oldServiceInfo.OriginalStartMode
            }

            if ($null -ne $oldServiceInfo.PSObject.Properties["WasRunning"]) {
                $serviceInfo.WasRunning = [bool]$oldServiceInfo.WasRunning
            }
        }
    }
}

if ($clashServices.Count -eq 0 -and $null -ne $oldConfig) {
    foreach ($oldName in @($oldConfig.ClashServiceNames)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$oldName)) {
            $service = Get-CimInstance `
                Win32_Service `
                -Filter "Name='$oldName'" `
                -ErrorAction SilentlyContinue

            if ($null -ne $service) {
                $clashServices += [PSCustomObject]@{
                    Name = [string]$service.Name
                    DisplayName = [string]$service.DisplayName
                    OriginalStartMode = [string]$service.StartMode
                    WasRunning = ([string]$service.State -eq "Running")
                }
            }
        }
    }
}

foreach ($serviceInfo in $clashServices) {
    Set-Service `
        -Name ([string]$serviceInfo.Name) `
        -StartupType Manual `
        -ErrorAction SilentlyContinue
}

$config = [PSCustomObject]@{
    SchemaVersion = "3.1"
    Version = $Version
    UserName = $userName
    UserSid = $userSid
    AppPath = $appPath
    ProxyServer = $proxyServer
    ClashServiceNames = @($clashServices.Name)
    ClashServices = @($clashServices)
    StartupTaskName = $StartupTaskName
    PreShutdownTaskName = $PreShutdownTaskName
    DirectTestUrls = @(
        "https://www.baidu.com",
        "https://www.microsoft.com"
    )
    ProxyTestUrls = @(
        "https://www.google.com",
        "https://cp.cloudflare.com/generate_204"
    )
    DirectTimeoutSeconds = 300
    RetryDirectTimeoutSeconds = 120
    ProxyTimeoutSeconds = 180
    ProxyRetryTimeoutSeconds = 120
}

$config |
    Export-Clixml `
        -Path (Join-Path $InstallDir "config.xml") `
        -Force

. (Join-Path $InstallDir "ClashNetworkGuard-Common.ps1")

$state = ConvertTo-CngState31 `
    -ExistingState $oldState `
    -Config $config

$healthyIntentState = Find-LastHealthyIntentState -BaseDirectory $InstallDir

switch ($DesiredSystemProxy) {
    "On" {
        $state.DesiredSystemProxy = $true
    }
    "Off" {
        $state.DesiredSystemProxy = $false
    }
    default {
        if ($proxyEnabled) {
            $state.DesiredSystemProxy = $true
        }
        elseif ($null -ne $healthyIntentState -and
            $null -ne $healthyIntentState.PSObject.Properties["DesiredSystemProxy"]) {
            $state.DesiredSystemProxy =
                [bool]$healthyIntentState.DesiredSystemProxy
        }
        elseif ($null -eq $oldState) {
            $state.DesiredSystemProxy = $false
        }
    }
}

switch ($DesiredTun) {
    "On" {
        $state.DesiredTun = $true
    }
    "Off" {
        $state.DesiredTun = $false
    }
    default {
        if ($null -ne $healthyIntentState -and
            $null -ne $healthyIntentState.PSObject.Properties["DesiredTun"]) {
            $state.DesiredTun = [bool]$healthyIntentState.DesiredTun
        }
        elseif ($null -eq $oldState) {
            $state.DesiredTun = $true
        }
    }
}

$state.ProxyServer = $proxyServer
$state.SchemaVersion = "3.1.2"
$state.ManualTestActive = $false
$state.ManualTestStartedAt = ""
$state.ManualTestOriginalDesiredSystemProxy =
    [bool]$state.DesiredSystemProxy
$state.ManualTestOriginalDesiredTun = [bool]$state.DesiredTun
$state.ShutdownCycleActive = $true
$state.ShutdownCycleStartedAt = [DateTimeOffset]::Now.ToString("o")
$state.CurrentNetworkHealthy = $false
$state.CurrentStateTime = $state.ShutdownCycleStartedAt
$state.LastError = "Installed or upgraded to v3.1.2; recovery pending."
Write-CngState -State $state

$serviceSource = Join-Path $InstallDir "ClashNetworkGuardService.cs"
$serviceExe = Join-Path $InstallDir "ClashNetworkGuardService.exe"
$agentSource = Join-Path $InstallDir "ClashNetworkGuardUserAgent.cs"
$agentExe = Join-Path $InstallDir "ClashNetworkGuardUserAgent.exe"

Remove-Item $serviceExe, $agentExe -Force -ErrorAction SilentlyContinue

Add-Type `
    -Path $serviceSource `
    -OutputAssembly $serviceExe `
    -OutputType WindowsApplication `
    -ReferencedAssemblies @(
        "System.dll",
        "System.ServiceProcess.dll"
    )

Add-Type `
    -Path $agentSource `
    -OutputAssembly $agentExe `
    -OutputType WindowsApplication `
    -ReferencedAssemblies @(
        "System.dll",
        "System.Windows.Forms.dll",
        "System.Drawing.dll"
    )

New-Service `
    -Name $GuardServiceName `
    -BinaryPathName "`"$serviceExe`"" `
    -DisplayName "Clash Network Guard" `
    -Description "Provides minimal Clash/Mihomo cleanup during Windows shutdown." `
    -StartupType Automatic

& sc.exe failure $GuardServiceName reset= 86400 actions= restart/5000 | Out-Null
Start-Service -Name $GuardServiceName

$logonScript = Join-Path $InstallDir "ClashNetworkGuard-Logon.ps1"
$startupAction = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$logonScript`""

$startupTrigger = New-ScheduledTaskTrigger `
    -AtLogOn `
    -User $userName

$startupPrincipal = New-ScheduledTaskPrincipal `
    -UserId $userName `
    -LogonType Interactive `
    -RunLevel Highest

$startupSettings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

Register-ScheduledTask `
    -TaskName $StartupTaskName `
    -Action $startupAction `
    -Trigger $startupTrigger `
    -Principal $startupPrincipal `
    -Settings $startupSettings `
    -Description "Starts the user agent, verifies direct Internet, starts Clash, verifies HTTPS through the local proxy, and restores Windows system proxy." `
    -Force | Out-Null

$systemCleanup = Join-Path $InstallDir "ClashNetworkGuard-SystemCleanup.ps1"
$preShutdownAction = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$systemCleanup`" -Reason UserSessionEnding"

$preShutdownPrincipal = New-ScheduledTaskPrincipal `
    -UserId "SYSTEM" `
    -LogonType ServiceAccount `
    -RunLevel Highest

$preShutdownSettings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 2)

Register-ScheduledTask `
    -TaskName $PreShutdownTaskName `
    -Action $preShutdownAction `
    -Principal $preShutdownPrincipal `
    -Settings $preShutdownSettings `
    -Description "Runs elevated Clash/Mihomo/TUN cleanup when the user session is ending." `
    -Force | Out-Null

Start-Process -FilePath $agentExe

$recoveryResult = -1

if (-not $SkipRecovery) {
    $startupScript = Join-Path $InstallDir "ClashNetworkGuard-Startup.ps1"

    & powershell.exe `
        -NoProfile `
        -NonInteractive `
        -ExecutionPolicy Bypass `
        -File $startupScript

    $recoveryResult = $LASTEXITCODE
}

Write-CngLog `
    -Component "INSTALL" `
    -Message "Installed or upgraded to v$Version. User=$userName; AppPath=$appPath; Proxy=$proxyServer; DesiredProxy=$($state.DesiredSystemProxy); DesiredTun=$($state.DesiredTun); RecoveryResult=$recoveryResult; ClashServices=$($clashServices.Name -join ', ')"

Write-Host "Installation/upgrade/repair completed." -ForegroundColor Green
Write-Host ""
Write-Host "Version: $Version"
Write-Host "Install directory: $InstallDir"
Write-Host "Guard service: $GuardServiceName"
Write-Host "Startup task: $StartupTaskName"
Write-Host "Pre-shutdown task: $PreShutdownTaskName"
Write-Host "User agent: running"
Write-Host "Clash executable: $appPath"
Write-Host "Proxy endpoint: $proxyServer"
Write-Host "Desired system proxy: $($state.DesiredSystemProxy)"
Write-Host "Desired TUN: $($state.DesiredTun)"
Write-Host "Immediate recovery result: $recoveryResult"
Write-Host "Clash services: $($clashServices.Name -join ', ')"
Write-Host ""
Write-Host "IMPORTANT: Clash Verge built-in auto-start must remain disabled." -ForegroundColor Yellow
Write-Host ""
if (-not $SkipRecovery -and $recoveryResult -ne 0) {
    Write-Host "Immediate recovery failed. System proxy remains disabled for safety." -ForegroundColor Red
    Write-Host "Run:"
    Write-Host "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$InstallDir\Repair-ClashNetworkGuard.ps1`" -DesiredSystemProxy On -DesiredTun On"
    exit $recoveryResult
}

Write-Host "Next command:"
Write-Host "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$InstallDir\Test-ClashNetworkGuard.ps1`""
