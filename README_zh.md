# ClashNetworkGuard

🌍 语言切换： 中文 | [English](./README.md)

## 1. 用途

ClashNetworkGuard 用于降低 Windows 10/11 使用 Clash Verge Rev、Mihomo、TUN/虚拟网卡和系统代理时出现启动网络异常的概率。

典型异常包括：

- 关机或注销后，Windows 系统代理仍指向本地 Clash 端口；
- Clash 本地端口已经监听，但节点出站和 TUN 路由尚未真正可用；
- Fake-IP/TUN 状态残留；
- 开机后百度、Google 或全部网站无法访问；
- 关闭系统代理和 TUN 后，当前会话仍无法恢复；
- 必须在系统代理和 TUN 关闭状态下再次重启。

本工具采用：

> 注销前关闭当前用户系统代理 + SYSTEM 权限清理 Clash/TUN + 关机最小兜底 + 登录后真实 HTTPS 验证并恢复。

只有实际 HTTPS 测试成功，才会恢复 Windows 系统代理。

---

## 2. 组件

安装目录：

```text
C:\ProgramData\ClashNetworkGuard
```

| 组件 | 作用 |
|---|---|
| `ClashNetworkGuardUserAgent.exe` | 在用户配置单元卸载前关闭 HKCU 系统代理 |
| `ClashNetworkGuardService.exe` | 在 Windows 最后关机阶段执行不依赖 CIM/WMI 的最小清理 |
| `Clash Network Guard PreShutdown` | 以 SYSTEM 运行，停止 Clash、Mihomo、服务并清理 TUN |
| `Clash Network Guard Startup` | 登录后建立干净直连基线、启动 Clash、测试真实代理 HTTPS、恢复系统代理 |
| `Repair-ClashNetworkGuard.ps1` | 明确设置用户期望状态并执行完整恢复 |

---

## 3. 支持环境

建议：

- Windows 10 / Windows 11；
- Windows PowerShell 5.1；
- Clash Verge Rev；
- Mihomo 内核；
- TUN/虚拟网卡模式；
- Windows 系统代理使用 `127.0.0.1:<端口>`。

工具不会修改订阅、节点、规则或 Clash 配置文件。

---

## 4. 安装前准备

1. 保持 Clash Verge 正常运行。
2. 确认 TUN 和系统代理处于用户期望状态。
3. 确认当前能访问百度和 Google；若当前已经异常，也可以使用安装参数明确指定恢复意图。
4. 在 Clash Verge 中关闭**开机自启**；

安装后 Clash 只应由 `Clash Network Guard Startup` 启动。

建议的Clash Verge设置：

```text
启动时启动：关闭
静音启动：打开
TUN模式：打开
系统代理：打开
```

---

## 5. 安装或升级

普通安装：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-ClashNetworkGuard.ps1"
```

当前系统已经处于测试失败、系统代理关闭或 TUN 被禁用的状态时，明确指定恢复为“代理开启 + TUN开启”：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Install-ClashNetworkGuard.ps1" -DesiredSystemProxy On -DesiredTun On
```

参数：

| 参数 | 值 | 含义 |
|---|---|---|
| `-DesiredSystemProxy` | `Auto/On/Off` | 安装完成后用户期望的系统代理状态 |
| `-DesiredTun` | `Auto/On/Off` | 安装完成后用户期望的 TUN 状态 |
| `-SkipRecovery` | 开关 | 安装后不立即执行恢复；通常不建议使用 |

安装器支持从 v1、v2、v3、v3.1.0、v3.1.1 原地升级。

升级时会：

- 创建 `UpgradeBackup-日期时间`；
- 归档旧日志为 `ClashNetworkGuard-history-日期时间.log`；
- 迁移配置和状态；
- 重建服务及计划任务；
- 默认立即执行一次完整恢复。

---

## 6. 安装后检查

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Check-ClashNetworkGuard.ps1"
```

正常关键状态：

```text
Guard service: Running
Startup task: Ready
Pre-shutdown task: Ready
User agent running: True
Version: 3.1.2
```

检查网络：

```powershell
curl.exe -I https://www.baidu.com --max-time 15
curl.exe -I https://www.google.com --max-time 15
```

---

## 7. 手动测试

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Test-ClashNetworkGuard.ps1"
```

手动测试会：

1. 保存用户原始代理/TUN意图；
2. 关闭系统代理；
3. 停止 Clash、Mihomo、服务和 TUN；
4. 调用正式 Startup 流程等待直连网络恢复；
5. 启动 Clash；
6. 通过显式本地代理测试 Google/Cloudflare；
7. 成功后恢复系统代理；
8. 最后使用 Windows 正常网络路径验证 HTTPS，不绕过系统代理。

即使清理阶段发生错误，Startup 恢复仍会执行。

正常结果：

```text
User proxy cleanup result: 0
System/TUN cleanup result: 0
Startup recovery result: 0
MANUAL TEST PASSED.
```

---

## 8. 独立修复

系统处于 Clash、TUN 或代理半完成状态时：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Repair-ClashNetworkGuard.ps1" -DesiredSystemProxy On -DesiredTun On
```

只使用 TUN、不恢复 Windows 系统代理：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Repair-ClashNetworkGuard.ps1" -DesiredSystemProxy Off -DesiredTun On
```

---

## 9. 注销测试

1. 保持系统代理和 TUN 开启。
2. Windows 注销。
3. 重新登录。
4. 不要手动启动 Clash。
5. 测试百度和 Google。
6. 查看日志。

日志应包含：

```text
[USER-CLEANUP:SessionEnding] ... result=True
[SYSTEM-CLEANUP:UserSessionEnding] ... Success=True
[STARTUP] ... completed successfully
```

---

## 10. 重新启动及关机测试

保持系统代理和 TUN 开启，分别测试：

- 重新启动：至少 3 次；
- 正常关机再开机：至少 3 次；
- Windows 快速启动可以保持开启。

登录后：

```powershell
curl.exe -I https://www.baidu.com --max-time 15
curl.exe -I https://www.google.com --max-time 15
```

---

## 11. 日志与状态

当前日志：

```text
C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard.log
```

历史日志：

```text
C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard-history-*.log
```

状态：

```text
C:\ProgramData\ClashNetworkGuard\state.json
```

关键字段：

| 字段 | 含义 |
|---|---|
| `DesiredSystemProxy` | 用户期望的系统代理状态 |
| `DesiredTun` | 用户期望的 TUN 状态 |
| `ShutdownCycleActive` | 注销/测试清理事务是否尚未完成恢复 |
| `ManualTestActive` | 手动测试事务是否尚未完成恢复 |
| `LastUserCleanupSuccess` | 用户代理清理结果 |
| `LastSystemCleanupSuccess` | Clash/TUN 清理结果 |
| `LastStartupRecoverySuccess` | 登录/修复恢复结果 |
| `CurrentNetworkHealthy` | 当前经脚本验证的网络健康状态 |

---

## 12. 卸载

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Uninstall-ClashNetworkGuard.ps1"
```

保留日志：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Uninstall-ClashNetworkGuard.ps1" -KeepLogs
```

卸载器会：

- 删除 Guard 服务；
- 删除 Startup 和 PreShutdown 任务；
- 关闭用户 Agent；
- 恢复 Clash 服务原启动类型；
- 启动 Clash Verge；
- 删除安装目录；
- 为安全起见保持 Windows 系统代理关闭。

卸载后按需重新开启 Clash 自带开机启动和系统代理。

---

## 13. 安全边界

工具不会自动执行：

```text
netsh winsock reset
netsh int ip reset
```

不会：

- 重置物理网卡；
- 删除所有默认路由；
- 卸载 Wintun；
- 删除 Clash 配置；
- 修改订阅、节点和规则。

---

## 14. 故障信息收集

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Check-ClashNetworkGuard.ps1"
Get-Content "C:\ProgramData\ClashNetworkGuard\ClashNetworkGuard.log" -Tail 300
Get-Content "C:\ProgramData\ClashNetworkGuard\state.json" -Raw
Get-ScheduledTaskInfo -TaskName "Clash Network Guard Startup" | Format-List *
```

不需要提交 Clash 订阅、节点或认证信息。
