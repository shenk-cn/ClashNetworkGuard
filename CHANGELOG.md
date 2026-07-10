# Changelog

## 3.1.2

- 修复读取 `state.json` 时只保留少数字段、导致健康状态和事务状态被重置的问题。
- 手动测试不再进行一次性百度检测；统一交由启动恢复脚本等待直连网络。
- 手动测试无论清理阶段是否报错，都会执行启动恢复。
- 最终 HTTPS 检查改为使用 Windows 正常路径，不再错误地加入 `--noproxy *`。
- 未完成的手动测试事务在注销时继续保护原始代理意图。
- 重复手动测试不会把临时关闭的系统代理误保存为用户意图。
- 增加 `Repair-ClashNetworkGuard.ps1`，可明确指定恢复系统代理和 TUN。
- 安装器增加 `-DesiredSystemProxy`、`-DesiredTun` 和 `-SkipRecovery` 参数。
- 安装器默认在升级后立即执行一次完整恢复。
- 安装器可从健康的升级备份中恢复用户代理/TUN意图。
- 旧日志在升级时归档为 `ClashNetworkGuard-history-*.log`，新版本使用新日志。
- 保留 v3.1.1 的 SYSTEM PreShutdown、用户 Agent 和无 CIM 最小关机清理。


## 3.1.1

- 修复 Windows PowerShell 5.1 中 `Register-ScheduledTask` 参数集冲突。
- PreShutdown 任务不再组合使用 `-InputObject` 与 `-Description`。
- 安装器支持修复在任务注册阶段中断的 v3.1.0 部分安装。
- 检测到 Clash Verge 内置自启时默认停止安装，防止双重启动竞争。
- 可使用 `-Force` 显式覆盖自启检查，但不建议普通用户使用。

## 3.1.0

- 增加当前用户会话 Agent。
- 在用户配置单元卸载前关闭 HKCU 系统代理。
- 增加提权的 PreShutdown 计划任务。
- 将 Windows 服务的 OnShutdown 改为无 CIM/WMI 依赖的最小清理。
- 重写 curl 调用，独立捕获退出码、标准输出和标准错误。
- curl 网络错误不再绕过重试逻辑。
- 重构状态字段，区分历史清理结果、启动恢复结果和当前健康状态。
- 支持从 v1、v2、v3 原地升级。
- 安装时创建升级备份。
- 增加完整 README、测试和卸载说明。

- 兼容 Windows PowerShell 5.1 / .NET Framework，不使用 ProcessStartInfo.ArgumentList。
- 用户 Agent 改为隐藏顶层窗口，并增加 SystemEvents.SessionEnding 兜底。
- PreShutdown 任务改为 SYSTEM 身份运行。