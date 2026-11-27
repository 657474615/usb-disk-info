@echo off
chcp 65001 >nul
title UsbDiskInfo - Install smartctl
echo Installing smartmontools into the local tools folder...
"%~dp0tools\smartmontools-setup.exe" /S /D=%~dp0tools
if exist "%~dp0tools\bin\smartctl.exe" (
    echo [OK] smartctl installed.
) else (
    echo [FAIL] install failed. Close any running instance and retry.
)
echo.
pause
