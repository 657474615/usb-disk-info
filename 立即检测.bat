@echo off
chcp 65001 >nul
title UsbDiskInfo - Scan Now
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0UsbDiskInfo.ps1" %*
echo.
pause
