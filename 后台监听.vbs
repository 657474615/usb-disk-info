' 移动硬盘信息 - 后台监听（开机自启用，常驻托盘）
Option Explicit
Dim sh, appDir
Set sh = CreateObject("WScript.Shell")
appDir = "C:\Users\yangc\Doubao\chats\2026-11-27\new-chat\UsbDiskInfo"
sh.CurrentDirectory = appDir
sh.Run "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & appDir & "\UsbDiskMonitor.ps1"" -Minimized", 0, False
