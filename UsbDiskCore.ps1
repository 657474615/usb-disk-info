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

function Get-SmartAttributeValue {
    param($Attr, $Pref)
    if ($Pref -ne $null) { return (ConvertTo-Int $Pref) }
    if ($Attr -eq $null) { return $null }
    $s = ''
    if ($Attr.raw -and $Attr.raw.string -ne $null) { $s = [string]$Attr.raw.string }
    if ($s -match '^\s*(-?\d+)') { return (ConvertTo-Int $matches[1]) }
    if ($Attr.raw -and $Attr.raw.value -ne $null) {
        $n = ConvertTo-Int $Attr.raw.value
        if ($n -ne $null -and $n -ge 0 -and $n -le 4294967295) { return $n }
    }
    return $null
}

function ConvertFrom-SmartJson {    param([string]$Text)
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

    # 顶层汇总字段最准（smartctl 已按盘厂商规则解析好）
    if ($json.power_on_time -and $json.power_on_time.hours -ne $null) { $result.Hours = ConvertTo-Int $json.power_on_time.hours }
    if ($json.power_cycle_count -ne $null) { $result.Cycles = ConvertTo-Int $json.power_cycle_count }
    if ($json.temperature -and $json.temperature.current -ne $null) { $result.Temp = ConvertTo-Int $json.temperature.current }

    if ($json.ata_smart_attributes -and $json.ata_smart_attributes.table) {
        $tempAttr = $null
        foreach ($a in $json.ata_smart_attributes.table) {
            switch ([int]$a.id) {
                5 { $result.Realloc = Get-SmartAttributeValue -Attr $a -Pref $result.Realloc }
                9 { $result.Hours = Get-SmartAttributeValue -Attr $a -Pref $result.Hours }
                12 { $result.Cycles = Get-SmartAttributeValue -Attr $a -Pref $result.Cycles }
                190 { $tempAttr = $a }
                194 { $result.Temp = Get-SmartAttributeValue -Attr $a -Pref $result.Temp }
                197 { $result.Pending = Get-SmartAttributeValue -Attr $a -Pref $result.Pending }
                198 { $result.Uncorrect = Get-SmartAttributeValue -Attr $a -Pref $result.Uncorrect }
            }
        }
        if ($result.Temp -eq $null -and $tempAttr -ne $null) {
            $result.Temp = Get-SmartAttributeValue -Attr $tempAttr -Pref $null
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



# ---------------------------------------------------------------- 硬盘台账（Excel 记录表）
function Get-RecordDir {
    $d = Join-Path $env:LOCALAPPDATA 'UsbDiskInfo'
    if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    return $d
}

function Get-RecordStorePath { Join-Path (Get-RecordDir) 'records.jsonl' }

# ---------------------------------------------------------------- 台账位置设置
function Get-RecordSettingsPath { Join-Path (Get-RecordDir) 'settings.json' }
function Get-DefaultRecordXlsxPath { Join-Path (Get-RecordDir) '硬盘记录.xlsx' }

function Read-RecordSettings {
    $o = [ordered]@{ XlsxPath = '' }
    $p = Get-RecordSettingsPath
    if (Test-Path -LiteralPath $p) {
        try {
            $j = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($j -and $j.PSObject.Properties['XlsxPath']) { $o.XlsxPath = [string]$j.XlsxPath }
        } catch { }
    }
    return [pscustomobject]$o
}

function Save-RecordSettings {
    param($Settings)
    $p = Get-RecordSettingsPath
    try {
        $json = $Settings | ConvertTo-Json -Depth 3
        [IO.File]::WriteAllText($p, $json, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch { return $false }
}

function Get-RecordXlsxPath {
    $s = Read-RecordSettings
    $p = ''
    if ($s) { $p = ([string]$s.XlsxPath).Trim() }
    if (-not $p) { return (Get-DefaultRecordXlsxPath) }
    $dir = Split-Path -Parent $p
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        try { [void](New-Item -ItemType Directory -Path $dir -Force) } catch { }
    }
    return $p
}

# 设置记录表位置（空字符串=回到默认位置），并把当前台账写过去
function Set-RecordXlsxPath {
    param([string]$Path, [switch]$NoWrite)
    $s = Read-RecordSettings
    $new = ([string]$Path).Trim()
    if ($new) {
        if ($new -notmatch '\.xlsx$') { throw '记录表必须是 .xlsx 文件' }
        $dir = Split-Path -Parent $new
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    }
    $s.XlsxPath = $new
    [void](Save-RecordSettings -Settings $s)
    if (-not $NoWrite) {
        $list = @(Read-RecordStore)
        [void](Export-RecordXlsx -Records $list -Path (Get-RecordXlsxPath))
    }
    return (Get-RecordXlsxPath)
}

function Read-RecordStore {
    $p = Get-RecordStorePath
    $out = @()
    if (-not (Test-Path $p)) { return $out }
    foreach ($line in [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if (-not $t) { continue }
        try { $out += [pscustomobject]($t | ConvertFrom-Json) } catch { }
    }
    return $out
}

function Write-RecordStore {
    param($Records)
    $p = Get-RecordStorePath
    $sb = New-Object System.Text.StringBuilder
    foreach ($r in $Records) {
        [void]$sb.AppendLine(($r | ConvertTo-Json -Compress -Depth 4))
    }
    [IO.File]::WriteAllText($p, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
}

function Get-RecordKey {
    param($Rec)
    $sn = ([string]$Rec.Sn).Trim()
    $isPlaceholder = ($sn.Length -lt 4) -or ($sn -match '^0+$') -or ($sn -match '^0*2222$')
    if (-not $isPlaceholder) { return 'SN:' + $sn.ToUpperInvariant() }
    $hw = ([string]$Rec.HardwareId).Trim()
    if ($hw) { return 'HW:' + $hw.ToUpperInvariant() }
    return 'MDL:' + ([string]$Rec.Model).ToUpperInvariant() + '|' + [string]$Rec.CapacityGB
}

function ConvertTo-XmlText {
    param([string]$s)
    $t = [string]$s
    $t = $t.Replace('&', '&amp;')
    $t = $t.Replace('<', '&lt;')
    $t = $t.Replace('>', '&gt;')
    return $t
}

function Write-ZipPackage {
    param([hashtable]$Files, [string]$OutPath)
    if (-not ('System.IO.Compression.ZipArchive' -as [type])) {
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
    }
    $fs = [IO.File]::Create($OutPath)
    $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $Files.Keys) {
            $entry = $zip.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
            $s = $entry.Open()
            $bytes = [Text.Encoding]::UTF8.GetBytes([string]$Files[$name])
            $s.Write($bytes, 0, $bytes.Length)
            $s.Dispose()
        }
    } finally {
        $zip.Dispose()
        $fs.Dispose()
    }
}

function Get-RecordColumns {
    return @(
        @{ H = '品牌';          K = 'Brand' },
        @{ H = '型号';          K = 'Model' },
        @{ H = '容量(GB)';      K = 'CapacityGB'; Num = $true; Fmt = 3 },
        @{ H = '当前可用(GB)';  K = 'FreeGB';     Num = $true; Fmt = 3 },
        @{ H = '可用占比%';     K = 'UsedPct';    Num = $true; Fmt = 4 },
        @{ H = '序列号';        K = 'Sn' },
        @{ H = '固件';          K = 'Firmware' },
        @{ H = '通电小时';      K = 'Hours';      Num = $true },
        @{ H = '通电次数';      K = 'Cycles';     Num = $true },
        @{ H = '重新分配扇区';  K = 'Realloc';    Num = $true },
        @{ H = '待处理扇区';    K = 'Pending';    Num = $true },
        @{ H = '不可纠正扇区';  K = 'Uncorrect';  Num = $true },
        @{ H = '健康状态';      K = 'Health' },
        @{ H = '温度(°C)';      K = 'Temp';       Num = $true },
        @{ H = '转速/介质';     K = 'MediaText' },
        @{ H = '首次记录';      K = 'FirstSeen' },
        @{ H = '最近读取';      K = 'LastSeen' },
        @{ H = '读取次数';      K = 'ReadCount';  Num = $true }
    )
}

function Get-RecordWidths {
    return @{ '品牌' = 14; '型号' = 26; '容量(GB)' = 12; '当前可用(GB)' = 13; '可用占比%' = 10; '序列号' = 22; '固件' = 10; '通电小时' = 11; '通电次数' = 11; '重新分配扇区' = 14; '待处理扇区' = 12; '不可纠正扇区' = 14; '健康状态' = 11; '温度(°C)' = 10; '转速/介质' = 12; '首次记录' = 19; '最近读取' = 19; '读取次数' = 10 }
}

function Export-RecordXlsx {
    param($Records, [string]$Path)
    $path = if (($Path -as [string]) -and ([string]$Path).Trim()) { ([string]$Path).Trim() } else { Get-RecordXlsxPath }
    $cols = @(Get-RecordColumns)
    $widths = Get-RecordWidths

    $colLetters = @()
    for ($i = 0; $i -lt $cols.Count; $i++) {
        $n = $i + 1
        $letters = ''
        while ($n -gt 0) {
            $m = ($n - 1) % 26
            $letters = [string][char](65 + $m) + $letters
            $n = [int][Math]::Floor(($n - 1) / 26)
        }
        $colLetters += $letters
    }

    $recList = @($Records)
    $lastRef = $colLetters[$cols.Count - 1] + [string]($recList.Count + 1)

    $sheet = New-Object System.Text.StringBuilder
    [void]$sheet.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    [void]$sheet.Append('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">')
    [void]$sheet.Append(('<dimension ref="A1:{0}"/>' -f $lastRef))
    [void]$sheet.Append('<sheetViews><sheetView tabSelected="1" workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews>')
    [void]$sheet.Append('<sheetFormatPr defaultRowHeight="16"/><cols>')
    for ($i = 0; $i -lt $cols.Count; $i++) {
        $w = 14
        if ($widths.ContainsKey($cols[$i].H)) { $w = $widths[$cols[$i].H] }
        [void]$sheet.Append(('<col min="{0}" max="{0}" width="{1}" customWidth="1"/>' -f ($i + 1), $w))
    }
    [void]$sheet.Append('</cols><sheetData>')

    [void]$sheet.Append('<row r="1" ht="21" customHeight="1">')
    for ($i = 0; $i -lt $cols.Count; $i++) {
        [void]$sheet.Append(('<c r="{0}1" s="1" t="inlineStr"><is><t>{1}</t></is></c>' -f $colLetters[$i], (ConvertTo-XmlText $cols[$i].H)))
    }
    [void]$sheet.Append('</row>')

    $rn = 1
    foreach ($r in $recList) {
        $rn++
        [void]$sheet.Append(('<row r="{0}">' -f $rn))
        for ($i = 0; $i -lt $cols.Count; $i++) {
            $k = $cols[$i].K
            $v = $r.$k
            if ($v -eq $null) { continue }
            $s = ([string]$v).Trim()
            if ($s -eq '') { continue }
            $ref = $colLetters[$i] + [string]$rn
            if ($cols[$i].Num -and ($s -match '^-?\d+(\.\d+)?$')) {
                $st = 2
                if ($cols[$i].Fmt -eq 3) { $st = 3 }
                if ($cols[$i].Fmt -eq 4) { $st = 4 }
                [void]$sheet.Append(('<c r="{0}" s="{1}"><v>{2}</v></c>' -f $ref, $st, $s))
            } else {
                [void]$sheet.Append(('<c r="{0}" t="inlineStr"><is><t>{1}</t></is></c>' -f $ref, (ConvertTo-XmlText $s)))
            }
        }
        [void]$sheet.Append('</row>')
    }
    [void]$sheet.Append('</sheetData>')
    [void]$sheet.Append(('<autoFilter ref="A1:{0}"/>' -f $lastRef))
    [void]$sheet.Append('</worksheet>')

    $ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>'
    $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'
    $wb = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="硬盘记录" sheetId="1" r:id="rId1"/></sheets></workbook>'
    $wbRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>'
    $styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="3"><numFmt numFmtId="164" formatCode="#,##0"/><numFmt numFmtId="165" formatCode="#,##0.00"/><numFmt numFmtId="166" formatCode="0.0"/></numFmts><fonts count="2"><font><sz val="10"/><color theme="1"/><name val="微软雅黑"/><family val="2"/></font><font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="微软雅黑"/><family val="2"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF2F5597"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="5"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center"/></xf><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="166" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>'

    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { try { [void](New-Item -ItemType Directory -Path $dir -Force) } catch { } }
    $tmp = $path + '.tmp'
    try {
        Write-ZipPackage -Files @{
            '[Content_Types].xml'          = $ct
            '_rels/.rels'                  = $rels
            'xl/workbook.xml'              = $wb
            'xl/_rels/workbook.xml.rels'   = $wbRels
            'xl/styles.xml'                = $styles
            'xl/worksheets/sheet1.xml'     = $sheet.ToString()
        } -OutPath $tmp
        if (Test-Path $path) {
            try { [IO.File]::Delete($path) } catch { throw '记录表被占用（可能正在 Excel 中打开），请关闭后重试' }
        }
        [IO.File]::Move($tmp, $path)
        return $true
    } catch {
        if (Test-Path $tmp) { try { [IO.File]::Delete($tmp) } catch { } }
        return $false
    }
}

# ---------------------------------------------------------------- 台账导入
function Read-ZipEntryText {
    param($Zip, [string]$Name)
    $e = $Zip.GetEntry($Name)
    if (-not $e) { return '' }
    $s = $e.Open()
    try {
        $sr = New-Object System.IO.StreamReader($s, [Text.Encoding]::UTF8)
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $s.Dispose() }
}

function Get-XlsxColumnIndex {
    param([string]$Letters)
    $n = 0
    foreach ($ch in $Letters.ToUpperInvariant().ToCharArray()) {
        if ([int][char]$ch -lt 65 -or [int][char]$ch -gt 90) { continue }
        $n = $n * 26 + ([int][char]$ch - 64)
    }
    return $n
}

function Format-RecordHeader {
    param([string]$Text)
    $t = ([string]$Text).Trim()
    $t = $t.Replace(' ', '').Replace([string][char]0x3000, '')
    $t = $t.Replace('（', '(').Replace('）', ')').Replace('％', '%').Replace('°', '°')
    return $t
}

# 读取任意一份“硬盘记录”格式的 xlsx，返回记录对象数组
function Read-RecordXlsx {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw ('找不到文件：' + $Path) }
    if (-not ('System.IO.Compression.ZipFile' -as [type])) {
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
    }
    $cols = @(Get-RecordColumns)
    $headers = @{}
    foreach ($c in $cols) { $headers[(Format-RecordHeader $c.H)] = $c }
    $alias = @{
        'SN' = '序列号'; '序列号SN' = '序列号'; '容量GB' = '容量(GB)'; '容量' = '容量(GB)';
        '可用GB' = '当前可用(GB)'; '当前可用GB' = '当前可用(GB)'; '剩余GB' = '当前可用(GB)';
        '可用占比' = '可用占比%'; '使用率' = '可用占比%'; '通电时间' = '通电小时';
        '温度' = '温度(°C)'; '介质' = '转速/介质'; '记录时间' = '最近读取'
    }
    $numKeys = @{ CapacityGB = 1; FreeGB = 1; UsedPct = 1; Hours = 1; Cycles = 1; Realloc = 1; Pending = 1; Uncorrect = 1; Temp = 1; ReadCount = 1 }
    $dblKeys = @{ CapacityGB = 1; FreeGB = 1; UsedPct = 1 }

    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $shared = @()
        $sst = Read-ZipEntryText -Zip $zip -Name 'xl/sharedStrings.xml'
        if ($sst) {
            $sd = New-Object System.Xml.XmlDocument
            $sd.LoadXml($sst)
            $sns = New-Object System.Xml.XmlNamespaceManager($sd.NameTable)
            $sns.AddNamespace('m', 'http://schemas.openxmlformats.org/spreadsheetml/2006/main')
            foreach ($si in $sd.SelectNodes('//m:si', $sns)) {
                $tn = $si.SelectSingleNode('m:t', $sns)
                if ($tn) { $shared += $tn.InnerText }
                else {
                    $t = ''
                    foreach ($rn in $si.SelectNodes('m:r/m:t', $sns)) { $t += $rn.InnerText }
                    $shared += $t
                }
            }
        }

        $sheetXml = ''
        foreach ($nm in @('xl/worksheets/sheet1.xml', 'xl/worksheets/sheet2.xml')) {
            $txt = Read-ZipEntryText -Zip $zip -Name $nm
            if ($txt) { $sheetXml = $txt; break }
        }
        if (-not $sheetXml) { throw '这个 xlsx 里没有找到工作表' }
    } finally {
        $zip.Dispose()
    }

    $doc = New-Object System.Xml.XmlDocument
    $doc.LoadXml($sheetXml)
    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace('m', 'http://schemas.openxmlformats.org/spreadsheetml/2006/main')

    $out = @()
    $colKey = $null
    foreach ($row in $doc.SelectNodes('//m:sheetData/m:row', $ns)) {
        $cells = @{}
        foreach ($c in $row.SelectNodes('m:c', $ns)) {
            $ref = [string]$c.GetAttribute('r')
            if (-not $ref) { continue }
            $letters = ($ref -replace '\d', '')
            $t = [string]$c.GetAttribute('t')
            $v = ''
            if ($t -eq 'inlineStr') {
                $tNode = $c.SelectSingleNode('m:is/m:t', $ns)
                if ($tNode) { $v = $tNode.InnerText }
                else { foreach ($rn in $c.SelectNodes('m:is/m:r/m:t', $ns)) { $v += $rn.InnerText } }
            } elseif ($t -eq 's') {
                $vn = $c.SelectSingleNode('m:v', $ns)
                if ($vn) {
                    $idx = -1
                    if ([int]::TryParse($vn.InnerText.Trim(), [ref]$idx) -and $idx -ge 0 -and $idx -lt $shared.Count) { $v = $shared[$idx] }
                }
            } else {
                $vn = $c.SelectSingleNode('m:v', $ns)
                if ($vn) { $v = $vn.InnerText }
                if ($t -eq 'b') { $v = $(if ($v -eq '1') { '是' } else { '否' }) }
            }
            if ($v) { $cells[(Get-XlsxColumnIndex $letters)] = $v }
        }
        if ($cells.Count -eq 0) { continue }

        if ($null -eq $colKey) {
            $probe = @{}
            foreach ($ci in $cells.Keys) {
                $h = Format-RecordHeader ([string]$cells[$ci])
                if ($headers.ContainsKey($h)) { $probe[$ci] = $headers[$h].K }
                elseif ($alias.ContainsKey($h)) { $probe[$ci] = $headers[(Format-RecordHeader $alias[$h])].K }
            }
            if ($probe.Count -ge 3) { $colKey = $probe }
            continue
        }

        $rec = [ordered]@{
            Brand = ''; Model = ''; CapacityGB = $null; FreeGB = $null; UsedPct = $null; Sn = ''; Firmware = ''
            Hours = $null; Cycles = $null; Realloc = $null; Pending = $null; Uncorrect = $null; Health = ''
            Temp = $null; MediaText = ''; HardwareId = ''; FirstSeen = ''; LastSeen = ''; ReadCount = $null
        }
        foreach ($ci in $colKey.Keys) {
            $key = $colKey[$ci]
            if (-not $cells.ContainsKey($ci)) { continue }
            $raw = ([string]$cells[$ci]).Trim()
            if (-not $raw -or $raw -eq '—' -or $raw -eq '-') { continue }
            if ($numKeys.ContainsKey($key)) {
                $clean = ($raw -replace ',', '' -replace '\s', '' -replace '%', '')
                $d = 0.0
                if ([double]::TryParse($clean, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
                    if ($dblKeys.ContainsKey($key)) { $rec[$key] = [Math]::Round($d, 2) }
                    else { $rec[$key] = (ConvertTo-RecordInt $d) }
                }
            } else {
                $rec[$key] = $raw
            }
        }

        if (-not ($rec.Sn -or $rec.Model -or $rec.Brand)) { continue }
        $now = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        if (-not $rec.LastSeen) { $rec.LastSeen = $now }
        if (-not $rec.FirstSeen) { $rec.FirstSeen = $rec.LastSeen }
        if ($null -eq $rec.ReadCount -or $rec.ReadCount -lt 1) { $rec.ReadCount = 1 }
        $out += [pscustomobject]$rec
    }
    return $out
}

function Get-RecordMatchKeys {
    param($Rec)
    $keys = @()
    $sn = ([string]$Rec.Sn).Trim()
    $isPlaceholder = ($sn.Length -lt 4) -or ($sn -match '^0+$') -or ($sn -match '^0*2222$')
    if (-not $isPlaceholder) { $keys += ('SN:' + $sn.ToUpperInvariant()) }
    $hw = ([string]$Rec.HardwareId).Trim()
    if ($hw) { $keys += ('HW:' + $hw.ToUpperInvariant()) }
    $mdl = ([string]$Rec.Model).Trim()
    if ($mdl) { $keys += ('MDL:' + $mdl.ToUpperInvariant() + '|' + [string]$Rec.CapacityGB) }
    return $keys
}

# 把一份 xlsx 里的记录合并进本地台账（同序列号/同硬件只补空字段，不覆盖本地值）
function Import-RecordXlsx {
    param([string]$Path)
    $incoming = @(Read-RecordXlsx -Path $Path)
    if ($incoming.Count -eq 0) { return '文件里没有可用的记录（需要“硬盘记录”表头）' }
    $list = @(Read-RecordStore)
    $idx = @{}
    foreach ($x in $list) {
        foreach ($k in @(Get-RecordMatchKeys $x)) { if (-not $idx.ContainsKey($k)) { $idx[$k] = $x } }
    }
    $added = 0; $merged = 0; $skipped = 0
    $textKeys = @('Brand', 'Model', 'Sn', 'Firmware', 'Health', 'MediaText', 'HardwareId')
    $numKeys = @('CapacityGB', 'FreeGB', 'UsedPct', 'Hours', 'Cycles', 'Realloc', 'Pending', 'Uncorrect', 'Temp', 'ReadCount')
    foreach ($r in $incoming) {
        $hit = $null
        foreach ($k in @(Get-RecordMatchKeys $r)) { if ($idx.ContainsKey($k)) { $hit = $idx[$k]; break } }
        if ($hit) {
            foreach ($k in $textKeys) { if ((-not ([string]$hit.$k).Trim()) -and ([string]$r.$k).Trim()) { $hit.$k = [string]$r.$k } }
            foreach ($k in $numKeys) { if ($null -eq $hit.$k -and $null -ne $r.$k) { $hit.$k = $r.$k } }
            $merged++
        } else {
            $list = @($list) + @($r)
            foreach ($k in @(Get-RecordMatchKeys $r)) { if (-not $idx.ContainsKey($k)) { $idx[$k] = $r } }
            $added++
        }
    }
    Write-RecordStore -Records $list
    $ok = Export-RecordXlsx -Records $list
    $tail = $(if ($ok) { '' } else { '（记录表被占用，稍后刷新会重写）' })
    return ('导入完成：新增 ' + $added + ' 条，补充 ' + $merged + ' 条，跳过 ' + $skipped + ' 条，台账共 ' + $list.Count + ' 块' + $tail)
}

function ConvertTo-RecordInt {
    param($Value)
    if ($null -eq $Value) { return $null }
    $n = 0.0
    if (-not [double]::TryParse([string]$Value, [ref]$n)) { return $null }
    while ($n -gt 4294967295.0) { $n -= 4294967296.0 }
    while ($n -lt -4294967296.0) { $n += 4294967296.0 }
    if ($n -gt 2147483647.0) { return $null }
    return [int][Math]::Round($n)
}

function Save-DiskRecordFromDisk {
    param($Disk, $Smart, $Volumes)
    $model = [string]$Disk.Model
    if ($Smart -and $Smart.Ok -and $Smart.Model) { $model = [string]$Smart.Model }
    $sn = [string]$Disk.Serial
    if ($Smart -and $Smart.Ok -and $Smart.Serial) { $sn = [string]$Smart.Serial }

    $totalB = [double]$Disk.Size
    $freeB = 0.0
    foreach ($v in $Volumes) { $freeB += [double]$v.Free }
    $usedPct = 0
    if ($totalB -gt 0) { $usedPct = [Math]::Round(100 - (100 * $freeB / $totalB), 1) }

    $health = '未知'
    if ($Smart -and $Smart.Ok) {
        if ($Smart.Passed -eq $true) { $health = 'PASSED' }
        elseif ($Smart.Passed -eq $false) { $health = 'FAILED' }
        else { $health = '无结论' }
    }

    $mediaText = ''
    if ($Smart -and $Smart.Ok -and $Smart.Rotation -ne $null) {
        if ([int]$Smart.Rotation -eq 0) { $mediaText = 'SSD' } else { $mediaText = ('{0} 转' -f [int]$Smart.Rotation) }
    } else {
        $mediaText = Get-MediaTypeText -MediaType ([string]$Disk.MediaType)
    }

    $rec = [pscustomobject]@{
        Brand      = Get-BrandName -Model $model
        Model      = $model
        CapacityGB = [Math]::Round($totalB / 1GB, 2)
        FreeGB     = [Math]::Round($freeB / 1GB, 2)
        UsedPct    = $usedPct
        Sn         = $sn
        Firmware   = $(if ($Smart -and $Smart.Firmware) { [string]$Smart.Firmware } else { '' })
        Hours      = ConvertTo-RecordInt $Smart.Hours
        Cycles     = ConvertTo-RecordInt $Smart.Cycles
        Realloc    = ConvertTo-RecordInt $Smart.Realloc
        Pending    = ConvertTo-RecordInt $Smart.Pending
        Uncorrect  = ConvertTo-RecordInt $Smart.Uncorrect
        Health     = $health
        Temp       = ConvertTo-RecordInt $Smart.Temp
        MediaText  = $mediaText
        HardwareId = ([string]$Disk.PnP + '|' + [string]$Disk.Size)
        FirstSeen  = ''
        LastSeen   = ''
        ReadCount  = 0
    }
    return (Save-DiskRecord -Rec $rec)
}

function Save-DiskRecord {
    param($Rec)
    $list = @(Read-RecordStore)
    $key = Get-RecordKey $Rec
    $now = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $hit = $null
    foreach ($r in $list) {
        if ((Get-RecordKey $r) -eq $key) { $hit = $r; break }
    }
    if ($hit -ne $null) {
        $hit.Brand = $Rec.Brand
        $hit.Model = $Rec.Model
        $hit.CapacityGB = $Rec.CapacityGB
        $hit.FreeGB = $Rec.FreeGB
        $hit.UsedPct = $Rec.UsedPct
        $hit.Sn = $Rec.Sn
        $hit.Firmware = $Rec.Firmware
        $hit.Hours = $Rec.Hours
        $hit.Cycles = $Rec.Cycles
        $hit.Realloc = $Rec.Realloc
        $hit.Pending = $Rec.Pending
        $hit.Uncorrect = $Rec.Uncorrect
        $hit.Health = $Rec.Health
        $hit.Temp = $Rec.Temp
        $hit.MediaText = $Rec.MediaText
        if ($Rec.HardwareId) { $hit.HardwareId = $Rec.HardwareId }
        $hit.LastSeen = $now
        $hit.ReadCount = [int]$hit.ReadCount + 1
        $state = '已存在，更新'
    } else {
        $Rec.FirstSeen = $now
        $Rec.LastSeen = $now
        $Rec.ReadCount = 1
        $list = @($list) + @($Rec)
        $state = '新增'
    }
    Write-RecordStore -Records $list
    $ok = Export-RecordXlsx -Records $list
    $tail = $(if ($ok) { '' } else { '（Excel 被占用，稍后刷新会重写）' })
    return ('记录表' + $state + '，共 ' + $list.Count + ' 块' + $tail)
}