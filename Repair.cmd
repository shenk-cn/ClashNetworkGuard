@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\ClashNetworkGuard\Repair-ClashNetworkGuard.ps1" -DesiredSystemProxy On -DesiredTun On
pause
