$script:CngInstallDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$script:CngConfigFile = Join-Path $script:CngInstallDir "config.xml"
$script:CngStateFile = Join-Path $script:CngInstallDir "state.json"
$script:CngLogFile = Join-Path $script:CngInstallDir "ClashNetworkGuard.log"
$script:CngLockFile = Join-Path $script:CngInstallDir "guard.lock"
$script:CngPreShutdownDoneFile = Join-Path $script:CngInstallDir "preshutdown.done"

function Write-CngLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Component,

        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    try {
        New-Item -ItemType Directory -Path $script:CngInstallDir -Force | Out-Null

        if (Test-Path $script:CngLogFile) {
            $item = Get-Item $script:CngLogFile -ErrorAction SilentlyContinue

            if ($null -ne $item -and $item.Length -gt 4194304) {
                Move-Item `
                    $script:CngLogFile `
                    "$script:CngLogFile.old" `
                    -Force `
                    -ErrorAction SilentlyContinue
            }
        }

        $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

        Add-Content `
            -Path $script:CngLogFile `
            -Value "[$stamp] [$Component] $Message" `
            -Encoding UTF8
    }
    catch {
    }
}

function Enter-CngLock {
    param([int]$TimeoutMilliseconds = 15000)

    New-Item -ItemType Directory -Path $script:CngInstallDir -Force | Out-Null
    $started = [Environment]::TickCount

    while (([Environment]::TickCount - $started) -lt $TimeoutMilliseconds) {
        try {
            return [System.IO.File]::Open(
                $script:CngLockFile,
                [System.IO.FileMode]::OpenOrCreate,
                [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None
            )
        }
        catch {
            Start-Sleep -Milliseconds 200
        }
    }

    return $null
}

function Read-CngConfig {
    if (-not (Test-Path $script:CngConfigFile)) {
        return $null
    }

    try {
        return Import-Clixml $script:CngConfigFile
    }
    catch {
        return $null
    }
}

function New-CngDefaultState {
    param($Config)

    $proxyServer = ""

    if ($null -ne $Config) {
        $proxyServer = [string]$Config.ProxyServer
    }

    return [PSCustomObject]@{
        SchemaVersion = "3.1.2"
        DesiredSystemProxy = $true
        ProxyServer = $proxyServer
        DesiredTun = $true
        ShutdownCycleActive = $false
        ShutdownCycleStartedAt = ""
        LastUserCleanupSuccess = $false
        LastUserCleanupTime = ""
        LastSystemCleanupSuccess = $false
        LastSystemCleanupTime = ""
        LastShutdownCleanupSuccess = $false
        LastShutdownCleanupTime = ""
        LastStartupRecoveryAttempted = $false
        LastStartupRecoverySuccess = $false
        LastStartupRecoveryTime = ""
        CurrentNetworkHealthy = $false
        CurrentStateTime = ""
        LastError = ""
        ManualTestActive = $false
        ManualTestStartedAt = ""
        ManualTestOriginalDesiredSystemProxy = $true
        ManualTestOriginalDesiredTun = $true
        TunAdapters = @()
    }
}

function ConvertTo-CngState31 {
    param(
        $ExistingState,
        $Config
    )

    $state = New-CngDefaultState -Config $Config

    if ($null -eq $ExistingState) {
        return $state
    }

    # Copy every field known by the current schema. This is intentionally
    # generic so later 3.1.x reads do not reset transaction and health fields.
    foreach ($property in @($state.PSObject.Properties)) {
        $name = [string]$property.Name
        $existingProperty = $ExistingState.PSObject.Properties[$name]

        if ($null -ne $existingProperty) {
            $state.$name = $existingProperty.Value
        }
    }

    # Legacy v3 mappings. Only use them when the corresponding v3.1 field is
    # absent in the source state.
    if ($null -eq $ExistingState.PSObject.Properties["LastStartupRecoverySuccess"] -and
        $null -ne $ExistingState.PSObject.Properties["LastStartupSuccess"]) {
        $state.LastStartupRecoverySuccess = [bool]$ExistingState.LastStartupSuccess
        $state.CurrentNetworkHealthy = [bool]$ExistingState.LastStartupSuccess
    }

    if ($null -eq $ExistingState.PSObject.Properties["LastStartupRecoveryTime"] -and
        $null -ne $ExistingState.PSObject.Properties["LastStartupTime"]) {
        $state.LastStartupRecoveryTime = [string]$ExistingState.LastStartupTime
        $state.CurrentStateTime = [string]$ExistingState.LastStartupTime
    }

    if ($null -eq $ExistingState.PSObject.Properties["LastSystemCleanupSuccess"] -and
        $null -ne $ExistingState.PSObject.Properties["LastCleanupClean"]) {
        $state.LastSystemCleanupSuccess = [bool]$ExistingState.LastCleanupClean
        $state.LastShutdownCleanupSuccess = [bool]$ExistingState.LastCleanupClean
    }

    if ($null -eq $ExistingState.PSObject.Properties["LastSystemCleanupTime"] -and
        $null -ne $ExistingState.PSObject.Properties["LastCleanupTime"]) {
        $state.LastSystemCleanupTime = [string]$ExistingState.LastCleanupTime
        $state.LastShutdownCleanupTime = [string]$ExistingState.LastCleanupTime
    }

    $state.SchemaVersion = "3.1.2"
    return $state
}

function Read-CngState {
    param($Config = $null)

    if (-not (Test-Path $script:CngStateFile)) {
        return New-CngDefaultState -Config $Config
    }

    try {
        $existing = Get-Content $script:CngStateFile -Raw | ConvertFrom-Json
        return ConvertTo-CngState31 -ExistingState $existing -Config $Config
    }
    catch {
        return New-CngDefaultState -Config $Config
    }
}

function Write-CngState {
    param(
        [Parameter(Mandatory = $true)]
        $State
    )

    New-Item -ItemType Directory -Path $script:CngInstallDir -Force | Out-Null
    $temporary = "$script:CngStateFile.tmp"

    $State |
        ConvertTo-Json -Depth 10 |
        Set-Content -Path $temporary -Encoding UTF8

    Move-Item $temporary $script:CngStateFile -Force
}


function ConvertTo-CngCommandLineArgument {
    param([AllowEmptyString()][string]$Argument)

    if ($null -eq $Argument -or $Argument.Length -eq 0) {
        return '""'
    }

    if ($Argument -notmatch '[\s"]') {
        return $Argument
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0

    foreach ($character in $Argument.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes++
            continue
        }

        if ($character -eq '"') {
            [void]$builder.Append(('\' * (($backslashes * 2) + 1)))
            [void]$builder.Append('"')
            $backslashes = 0
            continue
        }

        if ($backslashes -gt 0) {
            [void]$builder.Append(('\' * $backslashes))
            $backslashes = 0
        }

        [void]$builder.Append($character)
    }

    if ($backslashes -gt 0) {
        [void]$builder.Append(('\' * ($backslashes * 2)))
    }

    [void]$builder.Append('"')
    return $builder.ToString()
}

function Invoke-CngProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [string[]]$Arguments = @(),

        [int]$TimeoutSeconds = 30,

        [switch]$NoWindow
    )

    $result = [PSCustomObject]@{
        Started = $false
        TimedOut = $false
        ExitCode = -1
        StandardOutput = ""
        StandardError = ""
        Exception = ""
    }

    try {
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $FilePath
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = [bool]$NoWindow
        $startInfo.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden

        $quotedArguments = @(
            foreach ($argument in $Arguments) {
                ConvertTo-CngCommandLineArgument -Argument ([string]$argument)
            }
        )

        $startInfo.Arguments = ($quotedArguments -join " ")

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo

        $result.Started = $process.Start()

        if (-not $result.Started) {
            return $result
        }

        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()

        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            $result.TimedOut = $true

            try {
                $process.Kill()
            }
            catch {
            }

            [void]$process.WaitForExit(3000)
        }

        try {
            $result.StandardOutput = $stdoutTask.GetAwaiter().GetResult()
        }
        catch {
        }

        try {
            $result.StandardError = $stderrTask.GetAwaiter().GetResult()
        }
        catch {
        }

        if (-not $result.TimedOut) {
            $result.ExitCode = $process.ExitCode
        }

        $process.Dispose()
    }
    catch {
        $result.Exception = $_.Exception.Message
    }

    return $result
}

function Ensure-CngProxyNativeType {
    if ("ClashNetworkGuard.ProxyNative31" -as [type]) {
        return
    }

    Add-Type @"
using System;
using System.Runtime.InteropServices;

namespace ClashNetworkGuard
{
    public static class ProxyNative31
    {
        [DllImport("wininet.dll", SetLastError = true)]
        public static extern bool InternetSetOption(
            IntPtr hInternet,
            int dwOption,
            IntPtr lpBuffer,
            int dwBufferLength
        );

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(
            IntPtr hWnd,
            uint Msg,
            UIntPtr wParam,
            string lParam,
            uint fuFlags,
            uint uTimeout,
            out UIntPtr lpdwResult
        );
    }
}
"@
}

function Refresh-CngSystemProxy {
    try {
        Ensure-CngProxyNativeType

        [void][ClashNetworkGuard.ProxyNative31]::InternetSetOption(
            [IntPtr]::Zero, 39, [IntPtr]::Zero, 0
        )

        [void][ClashNetworkGuard.ProxyNative31]::InternetSetOption(
            [IntPtr]::Zero, 37, [IntPtr]::Zero, 0
        )

        $result = [UIntPtr]::Zero

        [void][ClashNetworkGuard.ProxyNative31]::SendMessageTimeout(
            [IntPtr]0xffff,
            0x001A,
            [UIntPtr]::Zero,
            "Software\Microsoft\Windows\CurrentVersion\Internet Settings",
            0x0002,
            1000,
            [ref]$result
        )
    }
    catch {
    }
}

function Get-CngCurrentUserProxy {
    $path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

    if (-not (Test-Path $path)) {
        return $null
    }

    try {
        $value = Get-ItemProperty -Path $path

        return [PSCustomObject]@{
            Enabled = ([int]$value.ProxyEnable -eq 1)
            Server = [string]$value.ProxyServer
        }
    }
    catch {
        return $null
    }
}

function Set-CngCurrentUserProxy {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Enabled,

        [string]$Server = ""
    )

    $path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

    if (-not (Test-Path $path)) {
        return $false
    }

    try {
        if (-not [string]::IsNullOrWhiteSpace($Server)) {
            Set-ItemProperty `
                -Path $path `
                -Name "ProxyServer" `
                -Type String `
                -Value $Server
        }

        Set-ItemProperty `
            -Path $path `
            -Name "ProxyEnable" `
            -Type DWord `
            -Value ([int]$Enabled)

        Refresh-CngSystemProxy
        return $true
    }
    catch {
        return $false
    }
}

function Get-CngLocalProxyEndpoint {
    param([string]$ProxyServer)

    if ([string]::IsNullOrWhiteSpace($ProxyServer)) {
        return $null
    }

    $pattern = "(?i)(?<host>127\.0\.0\.1|localhost|\[::1\]):(?<port>\d{2,5})"

    if ($ProxyServer -match $pattern) {
        $port = [int]$Matches["port"]

        return [PSCustomObject]@{
            Host = "127.0.0.1"
            Port = $port
            CurlAddress = "127.0.0.1:$port"
        }
    }

    return $null
}

function Test-CngHttps {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [string]$ProxyAddress = "",

        [switch]$UseSystemProxy,

        [int]$TimeoutSeconds = 10
    )

    $curl = Join-Path $env:SystemRoot "System32\curl.exe"

    if (-not (Test-Path $curl)) {
        return [PSCustomObject]@{
            Success = $false
            ExitCode = -1
            HttpCode = ""
            Error = "curl.exe was not found."
        }
    }

    $arguments = @(
        "--silent",
        "--show-error",
        "--head",
        "--connect-timeout", "5",
        "--max-time", [string]$TimeoutSeconds,
        "--output", "NUL",
        "--write-out", "%{http_code}"
    )

    if ($UseSystemProxy) {
        # Do not add --proxy or --noproxy. curl uses the current Windows path,
        # including the restored WinINet proxy and/or TUN routing.
    }
    elseif ([string]::IsNullOrWhiteSpace($ProxyAddress)) {
        $arguments += @("--noproxy", "*")
    }
    else {
        $arguments += @("--proxy", "http://$ProxyAddress")
    }

    $arguments += $Url

    $processResult = Invoke-CngProcess `
        -FilePath $curl `
        -Arguments $arguments `
        -TimeoutSeconds ($TimeoutSeconds + 5) `
        -NoWindow

    $httpCode = ([string]$processResult.StandardOutput).Trim()
    $success = (
        $processResult.Started -and
        -not $processResult.TimedOut -and
        $processResult.ExitCode -eq 0 -and
        $httpCode -match "^[234]\d\d$"
    )

    $errorText = ([string]$processResult.StandardError).Trim()

    if ([string]::IsNullOrWhiteSpace($errorText)) {
        $errorText = [string]$processResult.Exception
    }

    return [PSCustomObject]@{
        Success = $success
        ExitCode = $processResult.ExitCode
        HttpCode = $httpCode
        Error = $errorText
    }
}

function Wait-CngHttps {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Urls,

        [string]$ProxyAddress = "",

        [int]$TimeoutSeconds = 120,

        [string]$LogComponent = "NETWORK"
    )

    $started = Get-Date
    $attempt = 0
    $lastResult = $null

    while (((Get-Date) - $started).TotalSeconds -lt $TimeoutSeconds) {
        foreach ($url in $Urls) {
            $attempt++
            $result = Test-CngHttps `
                -Url $url `
                -ProxyAddress $ProxyAddress `
                -TimeoutSeconds 10

            $lastResult = $result

            if ($result.Success) {
                Write-CngLog `
                    -Component $LogComponent `
                    -Message "HTTPS succeeded: $url; proxy=$ProxyAddress; HTTP=$($result.HttpCode); attempt=$attempt"

                return [PSCustomObject]@{
                    Success = $true
                    Url = $url
                    Result = $result
                    Attempts = $attempt
                }
            }

            Write-CngLog `
                -Component $LogComponent `
                -Message "HTTPS failed: $url; proxy=$ProxyAddress; exit=$($result.ExitCode); HTTP=$($result.HttpCode); error=$($result.Error); attempt=$attempt"
        }

        Start-Sleep -Seconds 3
    }

    return [PSCustomObject]@{
        Success = $false
        Url = ""
        Result = $lastResult
        Attempts = $attempt
    }
}

function Get-CngTunAdapters {
    $routeIndexes = @()

    try {
        $routeIndexes = @(
            Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop |
                Where-Object {
                    $_.DestinationPrefix -eq "198.18.0.0/15" -or
                    $_.DestinationPrefix -like "198.18.*" -or
                    $_.DestinationPrefix -like "198.19.*"
                } |
                Select-Object -ExpandProperty InterfaceIndex -Unique
        )
    }
    catch {
    }

    try {
        return @(
            Get-NetAdapter -Name "*" -IncludeHidden -ErrorAction Stop |
                Where-Object {
                    $isVirtual = ($_.HardwareInterface -eq $false)
                    $nameMatch = (
                        $_.Name -match "(?i)clash|mihomo|wintun|meta.*tunnel|meta.*tun|tun.*meta" -or
                        $_.InterfaceDescription -match "(?i)clash|mihomo|wintun|meta.*tunnel|meta.*tun|tun.*meta"
                    )
                    $routeMatch = ($routeIndexes -contains $_.ifIndex)

                    $isVirtual -and ($nameMatch -or $routeMatch)
                }
        )
    }
    catch {
        return @()
    }
}

function Get-CngTunAdapterRecords {
    return @(
        Get-CngTunAdapters |
            ForEach-Object {
                [PSCustomObject]@{
                    Name = [string]$_.Name
                    InterfaceDescription = [string]$_.InterfaceDescription
                    InterfaceIndex = [int]$_.ifIndex
                    Status = [string]$_.Status
                }
            }
    )
}

function Disable-CngTunAdapters {
    $records = @()

    foreach ($adapter in @(Get-CngTunAdapters)) {
        $records += [PSCustomObject]@{
            Name = [string]$adapter.Name
            InterfaceDescription = [string]$adapter.InterfaceDescription
            InterfaceIndex = [int]$adapter.ifIndex
            Status = [string]$adapter.Status
        }

        if ($adapter.Status -eq "Up") {
            try {
                Disable-NetAdapter `
                    -InputObject $adapter `
                    -Confirm:$false `
                    -ErrorAction Stop
            }
            catch {
                Write-CngLog `
                    -Component "SYSTEM-CLEANUP" `
                    -Message "Disable-NetAdapter failed for '$($adapter.Name)': $($_.Exception.Message)"

                $netsh = Join-Path $env:SystemRoot "System32\netsh.exe"

                [void](Invoke-CngProcess `
                    -FilePath $netsh `
                    -Arguments @(
                        "interface", "set", "interface",
                        "name=$($adapter.Name)",
                        "admin=disabled"
                    ) `
                    -TimeoutSeconds 5 `
                    -NoWindow)
            }
        }
    }

    return @($records)
}

function Enable-CngSavedTunAdapters {
    param($Records)

    foreach ($record in @($Records)) {
        $matches = @()

        try {
            $matches = @(
                Get-NetAdapter -Name "*" -IncludeHidden -ErrorAction Stop |
                    Where-Object {
                        $_.Name -eq [string]$record.Name -or
                        $_.InterfaceDescription -eq [string]$record.InterfaceDescription
                    }
            )
        }
        catch {
        }

        foreach ($adapter in $matches) {
            if ($adapter.Status -eq "Disabled") {
                try {
                    Enable-NetAdapter `
                        -InputObject $adapter `
                        -Confirm:$false `
                        -ErrorAction Stop
                }
                catch {
                    $netsh = Join-Path $env:SystemRoot "System32\netsh.exe"

                    [void](Invoke-CngProcess `
                        -FilePath $netsh `
                        -Arguments @(
                            "interface", "set", "interface",
                            "name=$($adapter.Name)",
                            "admin=enabled"
                        ) `
                        -TimeoutSeconds 5 `
                        -NoWindow)
                }
            }
        }
    }
}

function Stop-CngProcesses {
    $names = @(
        "clash-verge",
        "verge-mihomo",
        "verge-mihomo-alpha",
        "mihomo",
        "clash-meta",
        "sysproxy"
    )

    foreach ($name in $names) {
        Get-Process -Name $name -ErrorAction SilentlyContinue |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
}

function Stop-CngServices {
    param($ServiceNames)

    foreach ($name in @($ServiceNames)) {
        if ([string]::IsNullOrWhiteSpace([string]$name)) {
            continue
        }

        try {
            Stop-Service `
                -Name ([string]$name) `
                -Force `
                -ErrorAction SilentlyContinue
        }
        catch {
        }
    }
}

function Start-CngServices {
    param($ServiceNames)

    foreach ($name in @($ServiceNames)) {
        if ([string]::IsNullOrWhiteSpace([string]$name)) {
            continue
        }

        try {
            Start-Service `
                -Name ([string]$name) `
                -ErrorAction SilentlyContinue

            $service = Get-Service -Name ([string]$name) -ErrorAction SilentlyContinue

            if ($null -ne $service) {
                try {
                    $service.WaitForStatus(
                        [System.ServiceProcess.ServiceControllerStatus]::Running,
                        [TimeSpan]::FromSeconds(15)
                    )
                }
                catch {
                }
            }
        }
        catch {
        }
    }
}

function Start-CngApplication {
    param([string]$AppPath)

    if (-not (Test-Path $AppPath)) {
        return $false
    }

    try {
        Start-Process -FilePath $AppPath
        return $true
    }
    catch {
        return $false
    }
}

function Clear-CngDns {
    try {
        Clear-DnsClientCache -ErrorAction SilentlyContinue
    }
    catch {
    }

    $ipconfig = Join-Path $env:SystemRoot "System32\ipconfig.exe"

    [void](Invoke-CngProcess `
        -FilePath $ipconfig `
        -Arguments @("/flushdns") `
        -TimeoutSeconds 8 `
        -NoWindow)
}

function Test-CngIsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}
