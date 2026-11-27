' 移动硬盘信息 - 管理员启动器（读 SMART 需要管理员权限）
Option Explicit
Dim appDir, exePath, args
appDir = "C:\Users\yangc\Doubao\chats\2026-11-27\new-chat\UsbDiskInfo"
exePath = "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
args = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & appDir & "\UsbDiskMonitor.ps1"""
CreateObject("Shell.Application").ShellExecute exePath, args, appDir, "runas", 0