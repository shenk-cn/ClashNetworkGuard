$ErrorActionPreference = "SilentlyContinue"

$installDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$configFile = Join-Path $installDir "config.xml"
$stateFile = Join-Path $installDir "state.json"
$logFile = Join-Path $installDir "ClashNetworkGuard.log"

$serviceName = "ClashNetworkGuard"
$startupTask = "Clash Network Guard Startup"
$preShutdownTask = "Clash Network Guard PreShutdown"

Write-Host ""
Write-Host "========== ClashNetworkGuard v3.1.2 Status ==========" -ForegroundColor Cyan

$service = Get-CimInstance Win32_Service -Filter "Name='$serviceName'"
$startup = Get-ScheduledTask -TaskName $startupTask
$startupInfo = Get-ScheduledTaskInfo -TaskName $startupTask
$preShutdown = Get-ScheduledTask -TaskName $preShutdownTask
$agent = Get-Process -Name "ClashNetworkGuardUserAgent"

Write-Host "Guard service: $($service.State)"
Write-Host "Guard start mode: $($service.StartMode)"
Write-Host "Startup task: $($startup.State)"
Write-Host "Startup last run: $($startupInfo.LastRunTime)"
Write-Host "Startup last result: $($startupInfo.LastTaskResult)"
Write-Host "Pre-shutdown task: $($preShutdown.State)"
Write-Host "User agent running: $([bool]($null -ne $agent))"

Write-Host ""

if (Test-Path $configFile) {
    $config = Import-Clixml $configFile

    Write-Host "Version: $($config.Version)"
    Write-Host "User: $($config.UserName)"
    Write-Host "Application: $($config.AppPath)"
    Write-Host "Configured proxy: $($config.ProxyServer)"
    Write-Host "Clash services: $($config.ClashServiceNames -join ', ')"

    foreach ($name in @($config.ClashServiceNames)) {
        $clashService = Get-CimInstance `
            Win32_Service `
            -Filter "Name='$name'"

        if ($null -ne $clashService) {
            Write-Host "  $name state=$($clashService.State), start=$($clashService.StartMode)"
        }
    }
}

Write-Host ""

$proxyPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

if (Test-Path $proxyPath) {
    $proxy = Get-ItemProperty $proxyPath

    Write-Host "ProxyEnable: $([int]$proxy.ProxyEnable)"
    Write-Host "ProxyServer: $([string]$proxy.ProxyServer)"
}

Write-Host ""
Write-Host "Clash processes:"

Get-Process `
    -Name "clash-verge", "verge-mihomo", "verge-mihomo-alpha", "mihomo", "clash-meta" |
    Select-Object ProcessName, Id, StartTime, Path |
    Format-Table -AutoSize

Write-Host "Candidate Clash TUN adapters:"

$routeIndexes = @(
    Get-NetRoute -AddressFamily IPv4 |
        Where-Object {
            $_.DestinationPrefix -eq "198.18.0.0/15" -or
            $_.DestinationPrefix -like "198.18.*" -or
            $_.DestinationPrefix -like "198.19.*"
        } |
        Select-Object -ExpandProperty InterfaceIndex -Unique
)

Get-NetAdapter -Name "*" -IncludeHidden |
    Where-Object {
        $_.HardwareInterface -eq $false -and
        (
            $_.Name -match "(?i)clash|mihomo|wintun|meta.*tunnel|meta.*tun|tun.*meta" -or
            $_.InterfaceDescription -match "(?i)clash|mihomo|wintun|meta.*tunnel|meta.*tun|tun.*meta" -or
            $routeIndexes -contains $_.ifIndex
        )
    } |
    Select-Object Name, InterfaceDescription, Status, ifIndex |
    Format-Table -AutoSize

Write-Host "Fake-IP routes:"

Get-NetRoute -AddressFamily IPv4 |
    Where-Object {
        $_.DestinationPrefix -eq "198.18.0.0/15" -or
        $_.DestinationPrefix -like "198.18.*" -or
        $_.DestinationPrefix -like "198.19.*"
    } |
    Select-Object DestinationPrefix, InterfaceAlias, InterfaceIndex, NextHop, RouteMetric |
    Format-Table -AutoSize

Write-Host "Saved state:"

if (Test-Path $stateFile) {
    Get-Content $stateFile -Raw
}
else {
    Write-Host "State file not found."
}

Write-Host ""
Write-Host "Recent log:"

if (Test-Path $logFile) {
    Get-Content $logFile -Tail 120
}
else {
    Write-Host "No log has been created."
}
