# TP732 一键修复：端口指向修复 + 清队列 + 清脱机标志 + 重启打印服务
# 需要管理员权限（用 修复TP732.bat 双击启动会自动提权）
param([switch]$NoRestart)

$ErrorCode = 0
function Info($m) { Write-Host $m }

$prnName = 'Gojise TP732'

# ---- 1. 找设备
$dev = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VID_1A86&PID_C200' } | Select-Object -First 1
if (-not $dev) {
    $bad = Get-PnpDevice -PresentOnly | Where-Object { $_.FriendlyName -match '描述符请求失败' -or $_.InstanceId -match 'VID_0000&PID_0002' }
    if ($bad) {
        Info '硬件层没握手成功（USB 设备描述符请求失败），软件修不了。'
        Info '请：1) 拔掉打印机电源和 USB；2) 等 10 秒；3) 先插电源再插 USB（换一根线/换主板后面的 USB 口再试）。'
    } else {
        Info '没有检测到打印机 USB 设备，确认打印机电源和 USB 线。'
    }
    exit 1
}
Info ('找到设备：' + $dev.InstanceId)

# ---- 2. 找匹配的 USB 打印端口
$mapDir = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors\USB Monitor\Ports'
$devShort = ($dev.InstanceId -replace '^USB\\', '').ToLowerInvariant()
$found = $null
foreach ($p in (Get-ChildItem $mapDir -ErrorAction SilentlyContinue).PSChildName) {
    $pp = Join-Path $mapDir "$p\$p"
    if (Test-Path $pp) {
        $dp = ([string](Get-ItemProperty $pp).'Device Path').ToLowerInvariant()
        if ($dp -like "*$devShort*") { $found = $p; break }
    }
}
if (-not $found) {
    Info '没有任何 USB00x 端口绑定当前设备实例（需要重新插拔一次让系统自动建端口）。'
    exit 1
}
Info ('设备对应端口：' + $found)

$curPort = (Get-Printer -Name $prnName -ErrorAction SilentlyContinue).PortName
Info ('打印机当前端口：' + $curPort)
if ($curPort -ne $found) {
    Set-Printer -Name $prnName -PortName $found
    Info ('已切换端口：' + $curPort + ' -> ' + $found)
}

# ---- 3. 清队列
$jobs = Get-PrintJob -PrinterName $prnName -ErrorAction SilentlyContinue
if ($jobs) { $jobs | Remove-PrintJob -ErrorAction SilentlyContinue; Info ('已清除 ' + @($jobs).Count + ' 个卡住的任务') }

# ---- 4. 清脱机/暂停标志并重启打印服务
$regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers\$prnName"
$attr = (Get-ItemProperty $regPath).Attributes
if ($attr -band 0x400 -or $attr -band 0x1) {
    Info ('发现脱机/暂停标志 0x{0:X}，处理中…' -f $attr)
    if (-not $NoRestart) {
        Stop-Service Spooler -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    Set-ItemProperty $regPath -Name Attributes -Value ($attr -band (-bnot 0x401)) -Type DWord
    if (-not $NoRestart) {
        Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        Start-Service Spooler
        Start-Sleep -Seconds 2
    }
    Info '脱机/暂停标志已清除'
} else {
    Info '没有脱机/暂停标志'
}

# ---- 5. 结果
$p = Get-Printer -Name $prnName
$wo = (Get-CimInstance Win32_Printer -Filter "Name like '%TP732%'").WorkOffline
Info ('状态：' + $p.PrinterStatus + ' / WorkOffline=' + $wo + ' / 端口=' + $p.PortName)
if ($wo -eq $false -and $p.PrinterStatus -ne 'Error') { Info '修复完成，可以试打一张标签。' } else { Info '端口层面已处理，但打印机仍报错，多半是缺纸/开盖/USB 线接触不良。' }
