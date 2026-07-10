# ClashNetworkGuard

🌍 Available languages:  [简体中文](./README_zh.md) | English

## 1. Purpose

ClashNetworkGuard is designed to reduce startup networking failures on Windows 10/11 systems that use Clash Verge Rev, Mihomo, TUN/virtual adapters, and the Windows system proxy.

Typical issues include:

- After shutdown or sign-out, the Windows system proxy still points to the local Clash proxy port.
- The local Clash port is already listening, but the outbound proxy connection and TUN routes are not actually ready.
- Fake-IP/TUN state remains after shutdown or sign-out.
- Baidu, Google, or all websites become inaccessible after startup.
- Disabling the system proxy and TUN does not restore networking in the current Windows session.
- Networking can only be restored by restarting Windows again with both the system proxy and TUN disabled.

ClashNetworkGuard uses the following strategy:

> Disable the current user's system proxy before sign-out + clean up Clash/TUN with SYSTEM privileges + perform minimal cleanup during final shutdown + verify real HTTPS connectivity and restore networking after sign-in.

The Windows system proxy is restored only after an actual HTTPS test succeeds.

---

## 2. Components

Installation directory:

```text
C:\ProgramData\ClashNetworkGuard
```

| Component | Purpose |
|---|---|
| `ClashNetworkGuardUserAgent.exe` | Disables the current user's HKCU system proxy before the user registry hive is unloaded |
| `ClashNetworkGuardService.exe` | Performs minimal cleanup during the final Windows shutdown stage without relying on CIM/WMI |
| `Clash Network Guard PreShutdown` | Runs as SYSTEM, stops Clash, Mihomo, related services, and cleans up TUN |
| `Clash Network Guard Startup` | Establishes a clean direct-network baseline after sign-in, starts Clash, verifies real HTTPS through the proxy, and restores the system proxy |
| `Repair-ClashNetworkGuard.ps1` | Explicitly sets the desired user state and performs a full recovery |

---

## 3. Supported Environment

Recommended environment:

- Windows 10 or Windows 11
- Windows PowerShell 5.1
- Clash Verge Rev
- Mihomo core
- TUN/virtual adapter mode
- Windows system proxy using `127.0.0.1:<port>`

The tool does not modify subscriptions, proxy nodes, rules, or Clash configuration files.

---

## 4. Preparation Before Installation

1. Keep Clash Verge running normally.
2. Make sure TUN and the system proxy are in the state you want to preserve.
3. Confirm that Baidu and Google are currently accessible. If networking is already broken, you can explicitly specify the desired recovery state through the installer parameters.
4. Disable **Launch at Startup** in Clash Verge.

After installation, Clash should only be started by the `Clash Network Guard Startup` scheduled task.

You may keep **Silent Start** enabled if you want Clash Verge to start in the background without showing its main window.

Recommended Clash Verge settings:

```text
Launch at Startup: Off
Silent Start: On
TUN Mode: On
System Proxy: On
```

---

## 5. Installation or Upgrade

Standard installation:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-ClashNetworkGuard.ps1"
```

If the system is already in a failed test state, the system proxy is disabled, or TUN has been disabled, explicitly restore the desired state to "system proxy on + TUN on":

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-ClashNetworkGuard.ps1" -DesiredSystemProxy On -DesiredTun On
```

Parameters:

| Parameter | Values | Description |
|---|---|---|
| `-DesiredSystemProxy` | `Auto/On/Off` | Desired Windows system proxy state after installation |
| `-DesiredTun` | `Auto/On/Off` | Desired TUN state after installation |
| `-SkipRecovery` | Switch | Skips immediate recovery after installation; normally not recommended |

The installer supports in-place upgrades from v1, v2, v3, v3.1.0, and v3.1.1.

During an upgrade, it will:

- Create `UpgradeBackup-<date-time>`.
- Archive the previous log as `ClashNetworkGuard-history-<date-time>.log`.
- Migrate configuration and state.
- Rebuild the service and scheduled tasks.
- Perform one full recovery by default.

---

## 6. Post-Installation Check

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Check-ClashNetworkGuard.ps1"
```

Expected key status values:

```text
Guard service: Running
Startup task: Ready
Pre-shutdown task: Ready
User agent running: True
Version: 3.1.2
```

Test networking:

```powershell
curl.exe -I https://www.baidu.com --max-time 15
curl.exe -I https://www.google.com --max-time 15
```

---

## 7. Manual Test

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Test-ClashNetworkGuard.ps1"
```

The manual test will:

1. Save the user's original system proxy and TUN intent.
2. Disable the system proxy.
3. Stop Clash, Mihomo, related services, and TUN.
4. Call the production Startup flow and wait for direct networking to recover.
5. Start Clash.
6. Test Google/Cloudflare through the explicit local proxy.
7. Restore the system proxy after successful verification.
8. Verify HTTPS one final time through the normal Windows network path without bypassing the system proxy.

The Startup recovery phase will still run even if the cleanup phase reports an error.

Expected result:

```text
User proxy cleanup result: 0
System/TUN cleanup result: 0
Startup recovery result: 0
MANUAL TEST PASSED.
```

---

## 8. Standalone Repair

If the system is left in a partial Clash, TUN, or proxy state:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Repair-ClashNetworkGuard.ps1" -DesiredSystemProxy On -DesiredTun On
```

To use TUN without restoring the Windows system proxy:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Repair-ClashNetworkGuard.ps1" -DesiredSystemProxy Off -DesiredTun On
```

---

## 9. Sign-Out Test

1. Keep the system proxy and TUN enabled.
2. Sign out of Windows.
3. Sign in again.
4. Do not start Clash manually.
5. Test Baidu and Google.
6. Review the log.

The log should include:

```text
[USER-CLEANUP:SessionEnding] ... result=True
[SYSTEM-CLEANUP:UserSessionEnding] ... Success=True
[STARTUP] ... completed successfully
```

---

## 10. Restart and Shutdown Tests

Keep the system proxy and TUN enabled, then test:

- Restart: at least 3 times
- Normal shutdown and power-on: at least 3 times
- Windows Fast Startup may remain enabled

After signing in:

```powershell
curl.exe -I https://www.baidu.com --max-time 15
curl.exe -I https://www.google.com --max-time 15
```

---

## 11. Logs and State

Current log:

```text
C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard.log
```

Archived logs:

```text
C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard-history-*.log
```

State file:

```text
C:\ProgramData\ClashNetworkGuard\state.json
```

Key fields:

| Field | Meaning |
|---|---|
| `DesiredSystemProxy` | Desired Windows system proxy state |
| `DesiredTun` | Desired TUN state |
| `ShutdownCycleActive` | Whether a sign-out/test cleanup transaction is still waiting for recovery |
| `ManualTestActive` | Whether a manual-test transaction is still waiting for recovery |
| `LastUserCleanupSuccess` | Result of the current-user proxy cleanup |
| `LastSystemCleanupSuccess` | Result of the Clash/TUN cleanup |
| `LastStartupRecoverySuccess` | Result of the latest sign-in or repair recovery |
| `CurrentNetworkHealthy` | Whether the current network state has been verified as healthy by the tool |

---

## 12. Uninstallation

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Uninstall-ClashNetworkGuard.ps1"
```

Keep a copy of the logs:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Uninstall-ClashNetworkGuard.ps1" -KeepLogs
```

The uninstaller will:

- Remove the Guard service.
- Remove the Startup and PreShutdown scheduled tasks.
- Stop the user agent.
- Restore the original Clash service startup type.
- Start Clash Verge.
- Delete the installation directory.
- Leave the Windows system proxy disabled for safety.

After uninstallation, re-enable Clash Verge's built-in startup and system proxy settings as needed.

---

## 13. Safety Boundaries

The tool does not automatically run:

```text
netsh winsock reset
netsh int ip reset
```

It does not:

- Reset physical network adapters.
- Delete all default routes.
- Uninstall Wintun.
- Delete Clash configuration files.
- Modify subscriptions, nodes, or rules.

---

## 14. Troubleshooting Data Collection

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Check-ClashNetworkGuard.ps1"
Get-Content "C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard.log" -Tail 300
Get-Content "C:\ProgramData\ClashNetworkGuard\state.json" -Raw
Get-ScheduledTaskInfo -TaskName "Clash Network Guard Startup" | Format-List *
```

You do not need to provide Clash subscriptions, proxy node details, or authentication information.
