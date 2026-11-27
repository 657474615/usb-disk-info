@echo off
chcp 65001 >nul
title UsbDiskInfo - Realtime Watch
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0UsbDiskInfo.ps1" -Watch
pause
