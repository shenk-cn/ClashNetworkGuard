param(
    [string]$Reason = "Shutdown"
)

$ErrorActionPreference = "SilentlyContinue"

$installDir = Join-Path $env:ProgramData "ClashNetworkGuard"
$configFile = Join-Path $installDir "config.xml"
$stateFile = Join-Path $installDir "state.json"
$logFile = Join-Path $installDir "ClashNetworkGuard.log"

function Write-MinimalLog {
    param([string]$Message)

    try {
        $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

        Add-Content `
            -Path $logFile `
            -Value "[$stamp] [MINIMAL-SHUTDOWN:$Reason] $Message" `
            -Encoding UTF8
    }
    catch {
    }
}

Write-MinimalLog "Minimal shutdown cleanup started."

foreach ($image in @(
    "clash-verge.exe",
    "verge-mihomo.exe",
    "verge-mihomo-alpha.exe",
    "mihomo.exe",
    "clash-meta.exe",
    "sysproxy.exe"
)) {
    & taskkill.exe /F /IM $image /T *> $null
}

$config = $null

if (Test-Path $configFile) {
    try {
        $config = Import-Clixml $configFile
    }
    catch {
    }
}

if ($null -ne $config) {
    foreach ($serviceName in @($config.ClashServiceNames)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$serviceName)) {
            & sc.exe stop ([string]$serviceName) *> $null
        }
    }
}

$adapterNames = @()

if (Test-Path $stateFile) {
    try {
        $state = Get-Content $stateFile -Raw | ConvertFrom-Json

        foreach ($adapter in @($state.TunAdapters)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$adapter.Name)) {
                $adapterNames += [string]$adapter.Name
            }
        }
    }
    catch {
    }
}

foreach ($name in ($adapterNames | Select-Object -Unique)) {
    & netsh.exe interface set interface "name=$name" admin=disabled *> $null
}

Write-MinimalLog "Minimal shutdown cleanup finished."
exit 0
