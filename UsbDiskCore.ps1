#Requires -Version 5.1
# 共用核心：设备枚举 / SMART 读取 / 报告排版 / 剪贴板
# 由 UsbDiskInfo.ps1（命令行版）与 UsbDiskMonitor.ps1（界面版）共同引用
function Get-DisplayWidth {
    param([string]$Text)
    if (-not $Text) { return 0 }
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -ge 0x1100 -and (
                ($code -ge 0x1100 -and $code -le 0x115F) -or
                ($code -ge 0x2E80 -and $code -le 0xA4CF) -or
                ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
                ($code -ge 0xF900 -and $code -le 0xFAFF) -or
                ($code -ge 0xFE00 -and $code -le 0xFE4F) -or
                ($code -ge 0xFF00 -and $code -le 0xFF60) -or
                ($code -ge 0xFFE0 -and $code -le 0xFFE6))) {
            $w += 2
        } else {
            $w += 1
        }
    }
    return $w
}

function Pad-Display {
    param([string]$Text, [int]$Width = 8)
    $pad = $Width - (Get-DisplayWidth $Text)
    if ($pad -lt 0) { $pad = 0 }
    return $Text + (' ' * $pad)
}

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -le 0) { return '0 B' }
    $units = @('B', 'KB', 'MB', 'GB', 'TB', 'PB')
    $i = 0
    $v = $Bytes
    while ($v -ge 1024 -and $i -lt ($units.Count - 1)) { $v = $v / 1024; $i++ }
    if ($i -le 1) { return ('{0:N0} {1}' -f $v, $units[$i]) }
    return ('{0:N2} {1}' -f $v, $units[$i])
}

function Format-Count {
    param($Value)
    if ($null -eq $Value) { return '未知' }
    $n = 0
    if (-not [double]::TryParse([string]$Value, [ref]$n)) { return [string]$Value }
    return ('{0:N0}' -f $n)
}

function ConvertTo-Int {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [bool]) { return $null }
    if ($Value -is [string]) {
        if ($Value.Trim() -eq '') { return $null }
    }
    $n = 0
    if ([double]::TryParse([string]$Value, [ref]$n)) { return [int64]$n }
    return $null
}

function Get-MediaTypeText {
    param([string]$MediaType)
    switch -Regex ($MediaType) {
        '^External hard disk' { return '外接硬盘' }
        '^Fixed hard disk' { return '内置硬盘' }
        'Removable Media' { return '可移动媒体' }
        '^External' { return '外接设备' }
        default { return $MediaType }
    }
}

# ---------------------------------------------------------------- 品牌识别
function Get-BrandName {
    param([string]$Model)
    if (-not $Model) { return '未知' }
    $m = $Model.ToUpper()
    # 先排除桥接芯片/硬盘盒直报的名字，避免把 RTL9201R 当成品牌
    if ($m -match 'RTL[0-9]|ASM1[0-9]|JMICRON|REALTEK|GENERIC|MASS.?STORAGE|SCSI ?DISK|USB ?DEVICE|USB ?DISK|EXTERNAL|MEETIGER|COOLFISH|NOVATEK') {
        return '未识别（硬盘盒直报）'
    }
    $map = @(
        @{ k = 'WDC|WESTERN DIGITAL|WD '; n = 'Western Digital' },
        @{ k = 'SEAGATE|ST[0-9]'; n = 'Seagate' },
        @{ k = 'SAMSUNG|MZ[0-9]'; n = 'Samsung' },
        @{ k = 'TOSHIBA|MK[0-9]|MQ[0-9]|DT01'; n = 'Toshiba' },
        @{ k = 'HGST|HITACHI|HTS[0-9]|HDS[0-9]'; n = 'HGST / Hitachi' },
        @{ k = 'FUJITSU'; n = 'Fujitsu' },
        @{ k = 'LACIE'; n = 'LaCie' },
        @{ k = 'BUFFALO'; n = 'Buffalo' },
        @{ k = 'CRUCIAL|CT[0-9]'; n = 'Crucial' },
        @{ k = 'KINGSTON|SA400'; n = 'Kingston' },
        @{ k = 'SANDISK|SDSS'; n = 'SanDisk' },
        @{ k = 'INTEL|SSDPE'; n = 'Intel' },
        @{ k = 'PLEXTOR|PX-'; n = 'Plextor' },
        @{ k = 'MAXTOR'; n = 'Maxtor' },
        @{ k = 'VERBATIM'; n = 'Verbatim' }
    )
    foreach ($e in $map) {
        if ($m -match $e.k) { return $e.n }
    }
    # 没有匹配到品牌时，取型号第一个词
    $first = ($Model -split '[ _-]')[0]
    if ($first -match '^(Generic|USB|Mass|SCSI|Disk|External)$') { return '未知（桥接芯片直报）' }
    return $first
}

# ---------------------------------------------------------------- smartctl
function Find-SmartCtl {
    $cands = @(
        (Join-Path $PSScriptRoot 'tools\bin\smartctl.exe'),
        (Join-Path $PSScriptRoot 'tools\smartctl.exe'),
        (Join-Path $env:ProgramFiles 'smartmontools\bin\smartctl.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'smartmontools\bin\smartctl.exe'),
        (Join-Path $env:ProgramData 'chocolatey\bin\smartctl.exe')
    )
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    $cmd = Get-Command smartctl.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Invoke-SmartCtl {
    param([string]$Exe, [int]$Index, [string]$DeviceType, [int]$TimeoutMs = 5000)
    $outFile = Join-Path ([IO.Path]::GetTempPath()) ("usbdi_{0}_{1}.json" -f $PID, [guid]::NewGuid().ToString('N').Substring(0, 6))
    $argList = @('-j', '-a')
    if ($DeviceType) { $argList += @('-d', $DeviceType) }
    $argList += "/dev/pd$Index"
    $stdout = ''
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $argList -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $outFile -RedirectStandardError ($outFile + '.err') -ErrorAction Stop
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill() } catch {}
            return @{ Ok = $false; Text = ''; Reason = 'smartctl 无响应（硬盘盒未透传 SMART）' }
        }
        $stdout = Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue
    } catch {
        return @{ Ok = $false; Text = ''; Reason = "smartctl 启动失败：$($_.Exception.Message)" }
    } finally {
        Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath ($outFile + '.err') -Force -ErrorAction SilentlyContinue
    }
    if (-not $stdout) { return @{ Ok = $false; Text = ''; Reason = 'smartctl 无输出' } }
    return @{ Ok = $true; Text = $stdout; Reason = '' }
}

function ConvertFrom-SmartJson {
    param([string]$Text)
    $result = [ordered]@{
        Ok          = $false
        Reason      = ''
        Model       = $null
        Serial      = $null
        Hours       = $null
        Cycles      = $null
        Temp        = $null
        Realloc     = $null
        Pending     = $null
        Uncorrect   = $null
        Passed      = $null
        Firmware    = $null
        Rotation    = $null
        CapacityB   = $null
        SmartDev    = $null
    }
    $json = $null
    try { $json = $Text | ConvertFrom-Json } catch { return $result }

    if ($json.model_name) { $result.Model = [string]$json.model_name }
    elseif ($json.device -and $json.device.model) { $result.Model = [string]$json.device.model }
    if ($json.serial_number) { $result.Serial = [string]$json.serial_number }
    if ($json.firmware_version) { $result.Firmware = [string]$json.firmware_version }
    if ($json.rotation_rate) { $result.Rotation = [int]$json.rotation_rate }
    if ($json.user_capacity -and $json.user_capacity.bytes) { $result.CapacityB = $json.user_capacity.bytes }
    if ($json.device -and $json.device.type) { $result.SmartDev = [string]$json.device.type }
    if ($json.smart_status -and $json.smart_status.passed -ne $null) { $result.Passed = [bool]$json.smart_status.passed }

    $support = $null
    if ($json.smart_support -and $json.smart_support.available -ne $null) { $support = [bool]$json.smart_support.available }

    if ($json.ata_smart_attributes -and $json.ata_smart_attributes.table) {
        foreach ($a in $json.ata_smart_attributes.table) {
            $id = [int]$a.id
            $raw = $a.raw.value
            switch ($id) {
                5 { $result.Realloc = ConvertTo-Int $raw }
                9 { $result.Hours = ConvertTo-Int $raw }
                12 { $result.Cycles = ConvertTo-Int $raw }
                194 { $result.Temp = ConvertTo-Int $raw }
                197 { $result.Pending = ConvertTo-Int $raw }
                198 { $result.Uncorrect = ConvertTo-Int $raw }
            }
        }
        $result.Ok = $true
    }

    if ($json.nvme_smart_health_information_log) {
        $n = $json.nvme_smart_health_information_log
        if ($n.power_on_hours -ne $null) { $result.Hours = ConvertTo-Int $n.power_on_hours }
        if ($n.power_cycles -ne $null) { $result.Cycles = ConvertTo-Int $n.power_cycles }
        if ($n.temperature -ne $null) { $result.Temp = ConvertTo-Int $n.temperature }
        if ($n.media_errors -ne $null) {
            $result.Uncorrect = ConvertTo-Int $n.media_errors
            $result.Realloc = 0
            $result.Pending = 0
        }
        $result.Ok = $true
    }

    if (-not $result.Ok -and $support -eq $false) {
        $result.Reason = '该设备报告不支持 SMART'
    }
    if (-not $result.Ok -and -not $result.Reason) {
        $result.Reason = '未解析到 SMART 数据'
    }
    return [pscustomobject]$result
}

function Get-SmartInfo {
    param([int]$Index, [string]$Exe)
    $blank = [pscustomobject]@{
        Ok = $false; Reason = '未找到 smartctl（可运行「安装SMART工具.bat」）'
        Model = $null; Serial = $null; Hours = $null; Cycles = $null; Temp = $null
        Realloc = $null; Pending = $null; Uncorrect = $null; Passed = $null
        Firmware = $null; Rotation = $null; CapacityB = $null; SmartDev = $null
    }
    if (-not $Exe) { return $blank }

    $types = @('sat', 'usbjmicron', 'usbasm1352r', 'usbsunplus', 'nvme', 'auto', '')
    $last = $null
    foreach ($t in $types) {
        $r = Invoke-SmartCtl -Exe $Exe -Index $Index -DeviceType $t
        if (-not $r.Ok) { $last = $blank; $last.Reason = $r.Reason; continue }
        $info = ConvertFrom-SmartJson -Text $r.Text
        if ($info.Ok) { return $info }
        if (-not $info.Reason) { $info.Reason = '未解析到 SMART 数据' }
        $last = $info
    }
    if ($last) { return $last }
    return $blank
}

# ---------------------------------------------------------------- 磁盘枚举
function Get-DiskVolumeInfo {
    param([int]$DiskNumber)
    $vols = @()
    try {
        $parts = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction Stop)
        foreach ($part in $parts) {
            if (-not $part.DriveLetter) { continue }
            try {
                $v = Get-Volume -DriveLetter $part.DriveLetter -ErrorAction Stop
                $vols += [pscustomobject]@{
                    Letter = [string]$part.DriveLetter
                    Label  = [string]$v.FileSystemLabel
                    Format = [string]$v.FileSystem
                    Size   = [uint64]$v.Size
                    Free   = [uint64]$v.SizeRemaining
                }
            } catch { }
        }
    } catch { }
    return $vols
}

function Get-UsbDiskList {
    param([switch]$IncludeAll)
    $list = @()
    $phys = @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction SilentlyContinue)
    $gd = @{}
    try {
        foreach ($x in @(Get-Disk -ErrorAction Stop)) { $gd[[int]$x.Number] = $x }
    } catch { }

    foreach ($d in $phys) {
        $idx = [int]$d.Index
        $bus = ''
        if ($gd.ContainsKey($idx) -and $gd[$idx].BusType) { $bus = [string]$gd[$idx].BusType }
        if ($IgnoreIdx -and $IgnoreIdx -contains $idx) { continue }

        $pnp = [string]$d.PNPDeviceID
        $isExternal = ($bus -eq 'USB') -or ($d.InterfaceType -eq 'USB') -or ($pnp -like 'USBSTOR*') -or ($pnp -like 'USB\*')
        if (-not $isExternal -and $IncludeAll) {
            $isExternal = ($bus -in @('Thunderbolt', '1394', 'SD', 'Fibre')) -or ($d.InterfaceType -in @('1394', 'USB'))
        }
        if (-not $isExternal) { continue }
        if ([uint64]$d.Size -le 0) { continue }

        $list += [pscustomobject]@{
            Index     = $idx
            Model     = [string]$d.Model
            Serial    = [string]$d.SerialNumber
            Size      = [uint64]$d.Size
            PnP       = $pnp
            BusType   = $bus
            MediaType = [string]$d.MediaType
        }
    }
    return $list
}

# ---------------------------------------------------------------- 报告排版
function New-ReportTitle {
    param([int]$Count = 1, [int]$Index = 0, [string]$Title = '移 动 硬 盘 信 息 报 告')
    $W = 66
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine(('=' * $W))
    $sw = Get-DisplayWidth $Title
    $pad = [Math]::Floor(($W - $sw) / 2)
    if ($pad -lt 0) { $pad = 0 }
    [void]$sb.AppendLine((' ' * $pad) + $Title)
    $sub = '记录时间 ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    if ($Count -gt 1) {
        if ($Index -gt 0) { $sub = $sub + ('      第 {0}/{1} 块' -f $Index, $Count) }
        else { $sub = $sub + ('      共 {0} 块设备' -f $Count) }
    }
    $sw2 = Get-DisplayWidth $sub
    $pad2 = [Math]::Floor(($W - $sw2) / 2)
    if ($pad2 -lt 0) { $pad2 = 0 }
    [void]$sb.AppendLine((' ' * $pad2) + $sub)
    [void]$sb.AppendLine(('=' * $W))
    return $sb.ToString()
}

function New-DiskReport {
    param($Disk, $Smart, $Volumes)

    $W = 66
    $sep = ('-' * $W)
    $sb = New-Object System.Text.StringBuilder

    function RL($label, $value) {
        return '  ' + (Pad-Display $label 8) + '：' + $value
    }

    [void]$sb.AppendLine($sep)

    $model = $Disk.Model
    if ($Smart -and $Smart.Ok -and $Smart.Model) { $model = $Smart.Model }
    if (-not $model) { $model = '未知设备' }
    $brand = Get-BrandName -Model $model
    $titleText = $brand + '  ' + $model
    if ($Smart -and $Smart.Firmware) { $titleText = $titleText + '（固件 ' + $Smart.Firmware + '）' }
    [void]$sb.AppendLine((RL '品牌型号' $titleText))

    $sn = ''
    if ($Smart -and $Smart.Ok -and $Smart.Serial) { $sn = $Smart.Serial.Trim() }
    elseif ($Disk.Serial) { $sn = $Disk.Serial.Trim() }
    if ($sn) {
        $snText = $sn
        if ($Smart -and $Smart.Ok -and $Smart.Serial -and $Disk.Serial -and ($Disk.Serial.Trim() -ne $sn)) {
            $snText = $snText + '（系统SN ' + $Disk.Serial.Trim() + '）'
        }
        [void]$sb.AppendLine((RL '序列号' $snText))
    } else {
        [void]$sb.AppendLine((RL '序列号' '设备未上报（部分硬盘盒不写入 SN）'))
    }

    $fmtText = '未挂载'
    if ($Volumes -and $Volumes.Count -gt 0) {
        $fmts = @()
        foreach ($v in $Volumes) {
            if ($v.Format -and -not ($fmts -contains $v.Format)) { $fmts += $v.Format }
        }
        if ($fmts.Count -gt 0) { $fmtText = ($fmts -join ' / ') }
        if ($Volumes[0].Label) { $fmtText = $fmtText + '（卷标 ' + $Volumes[0].Label + '）' }
    }
    [void]$sb.AppendLine((RL '磁盘格式' $fmtText))

    if ($Smart -and $Smart.Ok -and $Smart.Model -and $Disk.Model -and ($Disk.Model -ne $Smart.Model)) {
        [void]$sb.AppendLine((RL '硬盘盒' ([string]$Disk.Model)))
    }

    $totalB = [double]$Disk.Size
    $capText = (Format-Bytes $totalB) + '（' + ('{0:N0}' -f $totalB) + ' 字节）'
    [void]$sb.AppendLine((RL '总容量' $capText))

    $freeB = 0.0
    foreach ($v in $Volumes) { $freeB += [double]$v.Free }
    if ($freeB -gt 0 -and $totalB -gt 0) {
        $pct = 100 * $freeB / $totalB
        $freeText = (Format-Bytes $freeB) + '（' + ('{0:N1}% 可用' -f $pct) + '）'
        [void]$sb.AppendLine((RL '可用容量' $freeText))
    } else {
        [void]$sb.AppendLine((RL '可用容量' '无法读取（未挂载或文件系统异常）'))
    }

    if ($Smart -and $Smart.Ok -and $Smart.Hours -ne $null) {
        $days = ([double]$Smart.Hours) / 24.0
        $tText = (Format-Count $Smart.Hours) + ' 小时（约 ' + ('{0:N1}' -f $days) + ' 天）'
        if ($Smart.Cycles -ne $null) { $tText = $tText + '  ·  通电 ' + (Format-Count $Smart.Cycles) + ' 次' }
        [void]$sb.AppendLine((RL '通电时间' $tText))
    } elseif ($Smart -and -not $Smart.Ok) {
        [void]$sb.AppendLine((RL '通电时间' ('无法读取（' + $Smart.Reason + '）')))
    } else {
        [void]$sb.AppendLine((RL '通电时间' '无法读取'))
    }

    if ($Smart -and $Smart.Ok) {
        $r = ConvertTo-Int $Smart.Realloc
        $p = ConvertTo-Int $Smart.Pending
        $u = ConvertTo-Int $Smart.Uncorrect
        $isBad = (($r -ne $null -and $r -gt 0) -or ($p -ne $null -and $p -gt 0) -or ($u -ne $null -and $u -gt 0))
        if ($isBad) {
            [void]$sb.AppendLine((RL '坏道' '发现异常扇区'))
        } else {
            [void]$sb.AppendLine((RL '坏道' '未发现坏道'))
        }
        [void]$sb.AppendLine((RL '重映射' ((Format-Count $r) + '（重新分配扇区计数）')))
        [void]$sb.AppendLine((RL '待处理' ((Format-Count $p) + '（当前待处理扇区）')))
        [void]$sb.AppendLine((RL '不可纠正' ((Format-Count $u) + '（离线不可纠正扇区）')))
    } elseif ($Smart -and -not $Smart.Ok) {
        [void]$sb.AppendLine((RL '坏道' ('无法检测（' + $Smart.Reason + '）')))
    } else {
        [void]$sb.AppendLine((RL '坏道' '无法检测'))
    }

    if ($Smart -and $Smart.Ok) {
        $hText = '未知'
        if ($Smart.Passed -eq $true) { $hText = 'PASSED（正常）' }
        elseif ($Smart.Passed -eq $false) { $hText = 'FAILED（异常，建议立即备份）' }
        if ($Smart.Temp -ne $null) { $hText = $hText + '  ·  温度 ' + $Smart.Temp + '°C' }
        if ($Smart.Rotation -ne $null) {
            if ([int]$Smart.Rotation -eq 0) { $hText = $hText + '  ·  SSD' }
            else { $hText = $hText + '  ·  ' + $Smart.Rotation + ' RPM 机械盘' }
        }
        [void]$sb.AppendLine((RL '健康状态' $hText))
    }

    [void]$sb.AppendLine($sep)
    return $sb.ToString()
}
# ---------------------------------------------------------------- 剪贴板 / 提示
function Set-TextClipboard {
    param([string]$Text)
    try {
        Set-Clipboard -Value $Text -ErrorAction Stop
        return $true
    } catch { }
    try {
        $Text | clip.exe
        return $true
    } catch { }
    return $false
}

function Show-Balloon {
    param([string]$Title, [string]$Message, [string]$Kind = 'Info')
    if ($NoNotify) { return }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $ni = New-Object System.Windows.Forms.NotifyIcon
        $ni.Icon = [System.Drawing.SystemIcons]::Information
        $ni.Visible = $true
        $tip = switch ($Kind) { 'Warning' { 'Warning' } default { 'Info' } }
        $ni.ShowBalloonTip(4000, $Title, $Message, $tip)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt 3200) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 80
        }
        $ni.Visible = $false
        $ni.Dispose()
    } catch { }
}

# ---------------------------------------------------------------- 主处理逻辑
$script:SmartCtl = Find-SmartCtl

function Process-Disk {
    param($Disk)
    $vols = Get-DiskVolumeInfo -DiskNumber $Disk.Index
    $smart = Get-SmartInfo -Index $Disk.Index -Exe $script:SmartCtl
    $report = New-DiskReport -Disk $Disk -Smart $smart -Volumes $vols
    $copied = Set-TextClipboard -Text $report
    Write-Host $report
    if ($copied) {
        $sizeText = Format-Bytes ([double]$Disk.Size)
        Show-Balloon -Title '移动硬盘已识别' -Message ("信息已复制到剪贴板`n" + $sizeText)
    } else {
        Show-Balloon -Title '剪贴板写入失败' -Message '已打印到窗口，请手动复制' -Kind 'Warning'
    }
    return $report
}

function Scan-Once {
    param([switch]$Initial)
    $disks = @(Get-UsbDiskList -IncludeAll:$AllDisks)
    $current = @{}
    foreach ($d in $disks) { $current[$d.PnP + '|' + $d.Size] = $d }

    # 移除已拔出的设备记录，便于再次插入时重新识别
    $gone = @()
    foreach ($k in $script:Known.Keys) { if (-not $current.ContainsKey($k)) { $gone += $k } }
    foreach ($k in $gone) { $script:Known.Remove($k) }

    $new = @()
    foreach ($k in $current.Keys) {
        if (-not $script:Known.ContainsKey($k)) { $new += $current[$k] }
    }

    if ($new.Count -eq 0) { return 0 }

    foreach ($d in $new) {
        $script:Known[$d.PnP + '|' + $d.Size] = (Get-Date)
    }

    if ($Initial -and $SkipExisting) {
        foreach ($d in $new) { Write-Host ("已跳过（启动前已在位）：{0}" -f $d.Model) }
        return 0
    }

    # 等待卷分配与设备就绪
    Start-Sleep -Milliseconds 1200
    foreach ($d in $new) {
        try { [void](Process-Disk -Disk $d) } catch { Write-Host ("处理失败：$($_.Exception.Message)") }
    }
    return $new.Count
}

# ---------------------------------------------------------------- 任务注册
function Get-StartupShortcut {
    return (Join-Path ([Environment]::GetFolderPath('Startup')) '移动硬盘信息.lnk')
}

function Install-WatcherTask {
    $dir = $PSScriptRoot
    $vbs = Join-Path $dir '后台监听.vbs'
    if (-not (Test-Path $vbs)) {
        Write-Host "缺少启动器：$vbs" -ForegroundColor Red
        return $false
    }
    $lnk = Get-StartupShortcut
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = (Join-Path $env:SystemRoot 'System32\wscript.exe')
    $sc.Arguments = '"' + $vbs + '"'
    $sc.WorkingDirectory = $dir
    $sc.WindowStyle = 7
    $sc.Description = '移动硬盘接入自动识别（界面常驻托盘）'
    $sc.Save()
    try {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wscript.exe') -ArgumentList ('"' + $vbs + '"')
    } catch { }
    Write-Host '已设置开机自启（登录后自动运行，无黑窗，无需 UAC）' -ForegroundColor Green
    return $true
}

function Uninstall-WatcherTask {
    $lnk = Get-StartupShortcut
    if (Test-Path $lnk) {
        Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
        Write-Host '已取消开机自启' -ForegroundColor Green
    } else {
        Write-Host '未找到开机自启项' -ForegroundColor Yellow
    }
    try { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop; Write-Host "已删除旧计划任务：$TaskName" -ForegroundColor Green } catch { }
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and (($_.CommandLine -like '*UsbDiskMonitor.ps1*') -or ($_.CommandLine -like '*UsbDiskInfo.ps1*')) })
    foreach ($p in $procs) {
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop; Write-Host ("已结束监听进程 PID {0}" -f $p.ProcessId) -ForegroundColor Green } catch { }
    }
}

# ---------------------------------------------------------------- 单次测试模式
function Test-SingleDisk {
    param([int]$Index)
    $phys = Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction SilentlyContinue | Where-Object { [int]$_.Index -eq $Index }
    if (-not $phys) { Write-Host "找不到物理磁盘 $Index" -ForegroundColor Red; return }
    $bus = ''
    try { $g = Get-Disk -Number $Index -ErrorAction Stop; $bus = [string]$g.BusType } catch { }
    $disk = [pscustomobject]@{
        Index = $Index; Model = [string]$phys.Model; Serial = [string]$phys.SerialNumber
        Size = [uint64]$phys.Size; PnP = [string]$phys.PNPDeviceID; BusType = $bus; MediaType = [string]$phys.MediaType
    }
    [void](Process-Disk -Disk $disk)
}

