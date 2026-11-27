#Requires -Version 5.1
<#
  UsbDiskInfo.ps1  -  移动硬盘信息（命令行版）
  读取逻辑在 UsbDiskCore.ps1；带界面的版本请用 UsbDiskMonitor.ps1。

  用法：
    -Watch       常驻监听（无界面，结果写剪贴板 + 气泡提示）
    -InstallTask 注册开机自启（启动界面版）
    -RemoveTask  卸载
    -TestDisk 0  对指定物理盘做完整读取测试
#>[CmdletBinding()]
param(
    [switch]$Watch,
    [switch]$InstallTask,
    [switch]$RemoveTask,
    [int]$TestDisk = -1,
    [switch]$NoNotify,
    [switch]$AllDisks,
    [switch]$SkipExisting,
    [int]$PollSeconds = 5
)


$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$TaskName = 'UsbDiskInfoWatcher'
$ScriptPath = $PSCommandPath

. (Join-Path $PSScriptRoot 'UsbDiskCore.ps1')
# ---------------------------------------------------------------- 入口
Write-Host ("smartctl : " + $(if ($script:SmartCtl) { $script:SmartCtl } else { '未找到（通电时间/坏道将无法读取）' }))
if (-not $script:SmartCtl) { Write-Host '提示：运行「安装SMART工具.bat」可自动下载免安装版 smartctl。' -ForegroundColor Yellow }

if ($false) { }

if ($RemoveTask) { Uninstall-WatcherTask; return }
if ($InstallTask) { [void](Install-WatcherTask); return }
if ($TestDisk -ge 0) { Test-SingleDisk -Index $TestDisk; return }

$script:Known = @{}

if ($Watch) {
    Write-Host '-- 监听模式已启动，等待移动硬盘接入（Ctrl+C 退出）--' -ForegroundColor Cyan
    # 首次扫描：把已在位的设备也报一次
    [void](Scan-Once -Initial)
    $srcId = 'UsbDiskInfoVolChange'
    try {
        Register-CimIndicationEvent -Query 'SELECT * FROM Win32_VolumeChangeEvent' -SourceIdentifier $srcId -ErrorAction Stop | Out-Null
    } catch { Write-Host 'WMI 事件订阅失败，切换到纯轮询模式' -ForegroundColor Yellow }

    while ($true) {
        $ev = $null
        try {
            $ev = Wait-Event -SourceIdentifier $srcId -Timeout $PollSeconds -ErrorAction SilentlyContinue
        } catch { Start-Sleep -Seconds $PollSeconds }
        if ($ev) {
            try { Remove-Event -EventIdentifier $ev.EventIdentifier -ErrorAction SilentlyContinue } catch { }
            Start-Sleep -Milliseconds 900
        }
        try { [void](Scan-Once) } catch { Write-Host ("扫描异常：$($_.Exception.Message)") -ForegroundColor Yellow }
    }
} else {
    # 单次模式
    [void](Scan-Once -Initial)
    $found = (Get-UsbDiskList -IncludeAll:$AllDisks).Count
    if ($found -eq 0) {
        Write-Host '当前没有检测到移动硬盘/U盘。' -ForegroundColor Yellow
        Write-Host '如需读取本机内置盘做效果测试，可用：-TestDisk 0' -ForegroundColor DarkGray
    }
}
