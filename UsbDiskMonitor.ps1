#Requires -Version 5.1
<#
  UsbDiskMonitor.ps1  -  移动硬盘信息（界面版）
  插入移动硬盘自动识别，卡片式展示品牌/型号/SN/容量/通电时间/坏道/健康度，
  同时把排版好的文本写入剪贴板。

  参数：
    -Minimized   启动后只驻留托盘，插盘时自动弹出窗口
    -Demo        无移动硬盘时用本机第一块盘演示界面效果
    -PollSeconds 检测间隔（秒），默认 3
#>
param(
    [switch]$Minimized,
    [switch]$Demo,
    [int]$PollSeconds = 3
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'UsbDiskCore.ps1')

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[void][System.Windows.Forms.Application]::EnableVisualStyles()
[void][System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

# 单实例：避免开机自启与手动双击同时跑出两个窗口
$script:AppMutex = [System.Threading.Mutex]::new($false, 'Local\UsbDiskInfoGui_single')
if (-not $script:AppMutex.WaitOne(0)) {
    [void][System.Windows.Forms.MessageBox]::Show('程序已经在后台运行了，请点击屏幕右下角托盘里的小图标打开窗口。', '移动硬盘信息')
    exit
}

# ================================================================ 配色
$clrBg     = [System.Drawing.Color]::FromArgb(243, 245, 249)
$clrCard   = [System.Drawing.Color]::White
$clrText   = [System.Drawing.Color]::FromArgb(28, 32, 40)
$clrSub    = [System.Drawing.Color]::FromArgb(122, 130, 145)
$clrAccent = [System.Drawing.Color]::FromArgb(42, 105, 235)
$clrOk     = [System.Drawing.Color]::FromArgb(18, 155, 76)
$clrWarn   = [System.Drawing.Color]::FromArgb(212, 130, 20)
$clrBad    = [System.Drawing.Color]::FromArgb(198, 46, 46)
$clrBox    = [System.Drawing.Color]::FromArgb(247, 248, 251)

$fName = 'Microsoft YaHei UI'

# ================================================================ 小工具
function Set-RoundRegion {
    param($Ctrl, [int]$R = 10)
    $w = $Ctrl.Width; $h = $Ctrl.Height
    if ($w -le 6 -or $h -le 6) { return }
    $gp = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $gp.AddArc(0, 0, $R, $R, 180, 90)
    $gp.AddArc($w - $R - 1, 0, $R, $R, 270, 90)
    $gp.AddArc($w - $R - 1, $h - $R - 1, $R, $R, 0, 90)
    $gp.AddArc(0, $h - $R - 1, $R, $R, 90, 90)
    $gp.CloseFigure()
    if ($Ctrl.Region) { $Ctrl.Region.Dispose() }
    $Ctrl.Region = [System.Drawing.Region]::new($gp)
    $gp.Dispose()
}

function New-Label {
    param([string]$Text, [int]$X, [int]$Y, [single]$Size = 9, $Color = $clrText, [switch]$Bold, [switch]$NoAuto)
    $l = [System.Windows.Forms.Label]::new()
    $l.Text = $Text
    $l.Location = [System.Drawing.Point]::new($X, $Y)
    $l.ForeColor = $Color
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    $l.Font = [System.Drawing.Font]::new($fName, $Size, $style)
    $l.AutoSize = (-not $NoAuto)
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

function New-FlatButton {
    param([string]$Text, [int]$W = 88, [switch]$Primary)
    $b = [System.Windows.Forms.Button]::new()
    $b.Text = $Text
    $b.Size = [System.Drawing.Size]::new($W, 32)
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(208, 213, 222)
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(238, 243, 252)
    $b.BackColor = [System.Drawing.Color]::White
    $b.ForeColor = $clrText
    $b.Font = [System.Drawing.Font]::new($fName, 9)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.UseVisualStyleBackColor = $false
    if ($Primary) {
        $b.BackColor = $clrAccent
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
        $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(32, 92, 216)
        $b.Font = [System.Drawing.Font]::new($fName, 9, [System.Drawing.FontStyle]::Bold)
    }
    return $b
}

# ================================================================ 窗体
$form = [System.Windows.Forms.Form]::new()
$form.Text = '移动硬盘信息'
$form.ClientSize = [System.Drawing.Size]::new(980, 680)
$form.MinimumSize = [System.Drawing.Size]::new(880, 560)
$form.BackColor = $clrBg
$form.Font = [System.Drawing.Font]::new($fName, 9)
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.Icon = [System.Drawing.SystemIcons]::Application

$table = [System.Windows.Forms.TableLayoutPanel]::new()
$table.Dock = [System.Windows.Forms.DockStyle]::Fill
$table.ColumnCount = 1
$table.RowCount = 4
$table.BackColor = $clrBg
[void]$table.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 70))
[void]$table.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Percent, 100))
[void]$table.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 96))
[void]$table.RowStyles.Add([System.Windows.Forms.RowStyle]::new([System.Windows.Forms.SizeType]::Absolute, 30))
$form.Controls.Add($table)

# ---- 顶栏
$header = [System.Windows.Forms.Panel]::new()
$header.Dock = [System.Windows.Forms.DockStyle]::Fill
$header.BackColor = [System.Drawing.Color]::White
$header.Margin = [System.Windows.Forms.Padding]::new(0)
$table.Controls.Add($header, 0, 0)

[void]$header.Controls.Add((New-Label '移动硬盘信息' 22 12 15 $clrText -Bold))
[void]$header.Controls.Add((New-Label '插入硬盘后自动读取品牌、序列号、容量、通电时间与坏道状况' 24 42 8.5 $clrSub))

$dot = New-Label '●' 0 21 11 $clrOk
$dot.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
[void]$header.Controls.Add($dot)
$lblState = New-Label '监听中' 0 22 9 $clrSub
$lblState.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
[void]$header.Controls.Add($lblState)

$btnRefresh = New-FlatButton '刷新' 72
$btnOpenAll = New-FlatButton '打开盘符' 88
$btnPrint = New-FlatButton '打印' 72
$btnCopyAll = New-FlatButton '复制到剪贴板' 132 -Primary
foreach ($b in @($btnRefresh, $btnOpenAll, $btnPrint, $btnCopyAll)) {
    $b.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
    $b.Location = [System.Drawing.Point]::new(0, 19)
    [void]$header.Controls.Add($b)
}

# ---- 主体
$flow = [System.Windows.Forms.FlowLayoutPanel]::new()
$flow.Dock = [System.Windows.Forms.DockStyle]::Fill
$flow.AutoScroll = $true
$flow.FlowDirection = [System.Windows.Forms.FlowDirection]::TopDown
$flow.WrapContents = $false
$flow.BackColor = $clrBg
$flow.Padding = [System.Windows.Forms.Padding]::new(16, 14, 16, 14)
$flow.Margin = [System.Windows.Forms.Padding]::new(0)
$table.Controls.Add($flow, 0, 1)

$emptyTip = New-Label "还没有检测到移动硬盘。`n`n请插入 USB 移动硬盘或 U 盘，程序会自动识别，`n把排版好的信息放进剪贴板，并在下方显示一张信息卡片。" 0 0 10 $clrSub -NoAuto
$emptyTip.Size = [System.Drawing.Size]::new(720, 110)
$emptyTip.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$flow.Controls.Add($emptyTip)

# ---- 备注
$noteBox = [System.Windows.Forms.Panel]::new()
$noteBox.Dock = [System.Windows.Forms.DockStyle]::Fill
$noteBox.BackColor = [System.Drawing.Color]::White
$noteBox.Margin = [System.Windows.Forms.Padding]::new(0)
$table.Controls.Add($noteBox, 0, 2)

[void]$noteBox.Controls.Add((New-Label '备注' 22 32 9 $clrSub))
$lblNoteHint = New-Label '打印标签和复制文本时都会带上这段内容，留空则不显示' 72 7 8 $clrSub
[void]$noteBox.Controls.Add($lblNoteHint)

$txtNote = [System.Windows.Forms.TextBox]::new()
$txtNote.Multiline = $true
$txtNote.Location = [System.Drawing.Point]::new(72, 28)
$txtNote.Size = [System.Drawing.Size]::new(800, 60)
$txtNote.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
$txtNote.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtNote.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
$txtNote.Font = [System.Drawing.Font]::new($fName, 9)
$txtNote.BackColor = [System.Drawing.Color]::White
[void]$noteBox.Controls.Add($txtNote)

# ---- 状态栏
$status = [System.Windows.Forms.Panel]::new()
$status.Dock = [System.Windows.Forms.DockStyle]::Fill
$status.BackColor = [System.Drawing.Color]::White
$status.Margin = [System.Windows.Forms.Padding]::new(0)
$table.Controls.Add($status, 0, 3)
$lblStatus = New-Label '' 22 7 8.5 $clrSub -NoAuto
$lblStatus.Size = [System.Drawing.Size]::new(880, 18)
$lblStatus.Text = '就绪'
[void]$status.Controls.Add($lblStatus)

$btnTableCfg = New-FlatButton '记录表设置' 104
$btnTableCfg.Height = 22
$btnTableCfg.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
$btnTableCfg.Location = [System.Drawing.Point]::new(0, 4)
$btnTableCfg.Add_Click({
        try { Show-RecordSettingsDialog }
        catch {
            $log = Join-Path $env:TEMP 'usbdisk-ui-error.log'
            Add-Content -LiteralPath $log -Value ((Get-Date).ToString('s') + ' [记录表设置] ' + $_.Exception.Message + "`r`n" + $_.ScriptStackTrace) -Encoding UTF8
            Set-Status ('打开记录表设置失败：' + $_.Exception.Message)
        }
    })
[void]$status.Controls.Add($btnTableCfg)

$btnRecords = New-FlatButton '打开记录表' 104
$btnRecords.Height = 22
$btnRecords.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
$btnRecords.Location = [System.Drawing.Point]::new(0, 4)
$btnRecords.Add_Click({
        try {
            $x = Get-RecordXlsxPath
            $list = @(Read-RecordStore)
            [void](Export-RecordXlsx -Records $list)
            if (Test-Path $x) {
                Start-Process -FilePath $x
                if ($list.Count -eq 0) { Set-Status '记录表为空（只含表头），插入移动硬盘后会自动记录' }
                else { Set-Status ('记录表共 ' + $list.Count + ' 块硬盘') }
            } else {
                Set-Status '记录表生成失败，可能正被 Excel 占用'
            }
        } catch {
            Set-Status ('打开记录表失败：' + $_.Exception.Message)
        }
    })
[void]$status.Controls.Add($btnRecords)

# ================================================================ 记录表设置
function Set-DlgMsg {
    param([string]$Text, $Color = $clrSub)
    if (-not $script:dLblMsg) { return }
    $script:dLblMsg.ForeColor = $Color
    $script:dLblMsg.Text = $Text
}
function Sync-DlgPath {
    if (-not $script:dTxtPath) { return }
    $script:dTxtPath.Text = Get-RecordXlsxPath
}

function Show-RecordSettingsDialog {
    if ($script:dDlg -and -not $script:dDlg.IsDisposed) { [void]$script:dDlg.Activate(); return }

    $dlg = [System.Windows.Forms.Form]::new()
    $dlg.Text = '记录表设置'
    $dlg.ClientSize = [System.Drawing.Size]::new(680, 330)
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $clrBg
    $dlg.Font = [System.Drawing.Font]::new($fName, 9)
    $script:dDlg = $dlg

    [void]$dlg.Controls.Add((New-Label '硬盘记录.xlsx 位置' 22 16 11 $clrText -Bold))
    [void]$dlg.Controls.Add((New-Label '记录表可以放在任意目录，比如放在移动硬盘、网盘同步目录或 D 盘备份文件夹' 22 44 8.5 $clrSub))

    $script:dTxtPath = [System.Windows.Forms.TextBox]::new()
    $script:dTxtPath.Location = [System.Drawing.Point]::new(22, 68)
    $script:dTxtPath.Size = [System.Drawing.Size]::new(636, 25)
    $script:dTxtPath.ReadOnly = $true
    $script:dTxtPath.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:dTxtPath.BackColor = [System.Drawing.Color]::White
    $script:dTxtPath.Font = [System.Drawing.Font]::new($fName, 9)
    [void]$dlg.Controls.Add($script:dTxtPath)

    [void]$dlg.Controls.Add((New-Label '不指定时用默认位置（%LOCALAPPDATA%\UsbDiskInfo），指定后重启程序仍然生效' 22 100 8.5 $clrSub))
    [void]$dlg.Controls.Add((New-Label '导入 / 导出' 22 134 10 $clrText -Bold))
    $lblImp = New-Label '导入：把旧备份或别的电脑上的硬盘记录.xlsx 合并进来（同序列号只补空字段，不覆盖本机数据）' 22 158 8.5 $clrSub -NoAuto
    $lblImp.Size = [System.Drawing.Size]::new(636, 18)
    [void]$dlg.Controls.Add($lblImp)
    $lblExp = New-Label '导出：把当前台账另存一份副本，用来备份或发给别人' 22 178 8.5 $clrSub -NoAuto
    $lblExp.Size = [System.Drawing.Size]::new(636, 18)
    [void]$dlg.Controls.Add($lblExp)

    $script:dBtnPick = New-FlatButton '更换位置' 96
    $script:dBtnPick.Height = 26
    $script:dBtnPick.Location = [System.Drawing.Point]::new(22, 206)
    [void]$dlg.Controls.Add($script:dBtnPick)

    $script:dBtnImport = New-FlatButton '导入' 76
    $script:dBtnImport.Height = 26
    $script:dBtnImport.Location = [System.Drawing.Point]::new(126, 206)
    [void]$dlg.Controls.Add($script:dBtnImport)

    $script:dBtnExport = New-FlatButton '导出副本' 96
    $script:dBtnExport.Height = 26
    $script:dBtnExport.Location = [System.Drawing.Point]::new(210, 206)
    [void]$dlg.Controls.Add($script:dBtnExport)

    $script:dBtnOpenXlsx = New-FlatButton '打开表格' 96
    $script:dBtnOpenXlsx.Height = 26
    $script:dBtnOpenXlsx.Location = [System.Drawing.Point]::new(314, 206)
    [void]$dlg.Controls.Add($script:dBtnOpenXlsx)

    $script:dBtnResetPath = New-FlatButton '恢复默认' 96
    $script:dBtnResetPath.Height = 26
    $script:dBtnResetPath.Location = [System.Drawing.Point]::new(418, 206)
    [void]$dlg.Controls.Add($script:dBtnResetPath)

    $btnClose = New-FlatButton '关闭' 76
    $btnClose.Height = 26
    $btnClose.Location = [System.Drawing.Point]::new(582, 206)
    [void]$dlg.Controls.Add($btnClose)
    $btnClose.Add_Click({ $script:dDlg.Close() })

    $script:dLblMsg = New-Label '' 22 246 8.5 $clrSub -NoAuto
    $script:dLblMsg.Size = [System.Drawing.Size]::new(636, 60)
    $script:dLblMsg.TextAlign = [System.Drawing.ContentAlignment]::TopLeft
    [void]$dlg.Controls.Add($script:dLblMsg)

    # ---- 更换位置
    $script:dBtnPick.Add_Click({
            $cur = Get-RecordXlsxPath
            $sfd = New-Object System.Windows.Forms.SaveFileDialog
            $sfd.Title = '选择硬盘记录.xlsx 的位置'
            $sfd.Filter = 'Excel 工作簿 (*.xlsx)|*.xlsx'
            $sfd.DefaultExt = 'xlsx'
            $sfd.FileName = [IO.Path]::GetFileName($cur)
            $sfd.InitialDirectory = [IO.Path]::GetDirectoryName($cur)
            $sfd.OverwritePrompt = $true
            if ($sfd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            $target = $sfd.FileName
            $exists = (Test-Path -LiteralPath $target) -and ((Get-Item -LiteralPath $target).Length -gt 0)
            if ($exists -and ($target -ne $cur)) {
                $r = [System.Windows.Forms.MessageBox]::Show(("目标文件已存在：`r`n$target`r`n`r`n是：把它设为记录表位置，并把当前台账写进去（覆盖该文件）`r`n否：不覆盖，改为把这个文件里的记录导入到当前台账"), '记录表位置', [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($r -eq [System.Windows.Forms.DialogResult]::No) {
                    try {
                        $m = Import-RecordXlsx -Path $target
                        Set-DlgMsg $m $clrOk
                        Set-Status $m
                        Sync-DlgPath
                    } catch { Set-DlgMsg ('导入失败：' + $_.Exception.Message) $clrBad }
                    return
                } elseif ($r -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
            }
            try {
                $p = Set-RecordXlsxPath -Path $target
                Sync-DlgPath
                Set-DlgMsg ("已切换记录表位置：`r`n$p") $clrOk
                Set-Status ('记录表位置已切换：' + [IO.Path]::GetFileName($p))
            } catch {
                Set-DlgMsg ('切换失败：' + $_.Exception.Message) $clrBad
            }
        })

    # ---- 导入
    $script:dBtnImport.Add_Click({
            $ofd = New-Object System.Windows.Forms.OpenFileDialog
            $ofd.Title = '选择要导入的硬盘记录.xlsx'
            $ofd.Filter = 'Excel 工作簿 (*.xlsx)|*.xlsx'
            $ofd.InitialDirectory = [IO.Path]::GetDirectoryName((Get-RecordXlsxPath))
            if ($ofd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            try {
                $m = Import-RecordXlsx -Path $ofd.FileName
                Set-DlgMsg ($m + "`r`n来源：" + $ofd.FileName) $clrOk
                Set-Status $m
                Sync-DlgPath
            } catch {
                Set-DlgMsg ('导入失败：' + $_.Exception.Message) $clrBad
            }
        })

    # ---- 导出副本
    $script:dBtnExport.Add_Click({
            $cur = Get-RecordXlsxPath
            $sfd = New-Object System.Windows.Forms.SaveFileDialog
            $sfd.Title = '导出台账副本'
            $sfd.Filter = 'Excel 工作簿 (*.xlsx)|*.xlsx'
            $sfd.DefaultExt = 'xlsx'
            $sfd.InitialDirectory = [IO.Path]::GetDirectoryName($cur)
            $sfd.FileName = ('硬盘记录_副本_' + (Get-Date -Format 'yyyyMMdd_HHmm') + '.xlsx')
            $sfd.OverwritePrompt = $true
            if ($sfd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            try {
                $list = @(Read-RecordStore)
                $ok = Export-RecordXlsx -Records $list -Path $sfd.FileName
                if ($ok) {
                    Set-DlgMsg ("已导出 $($list.Count) 条记录：`r`n" + $sfd.FileName) $clrOk
                    Set-Status ('已导出副本 ' + $list.Count + ' 条')
                } else {
                    Set-DlgMsg '导出失败：目标文件被占用（可能正在 Excel 中打开）' $clrBad
                }
            } catch {
                Set-DlgMsg ('导出失败：' + $_.Exception.Message) $clrBad
            }
        })

    # ---- 打开表格
    $script:dBtnOpenXlsx.Add_Click({
            try {
                $x = Get-RecordXlsxPath
                $list = @(Read-RecordStore)
                [void](Export-RecordXlsx -Records $list)
                if (Test-Path -LiteralPath $x) {
                    Start-Process -FilePath $x
                    Set-DlgMsg ('已打开：' + $x) $clrOk
                } else { Set-DlgMsg '记录表生成失败，可能正被 Excel 占用' $clrBad }
            } catch {
                Set-DlgMsg ('打开失败：' + $_.Exception.Message) $clrBad
            }
        })

    # ---- 恢复默认位置
    $script:dBtnResetPath.Add_Click({
            try {
                $p = Set-RecordXlsxPath -Path ''
                Sync-DlgPath
                Set-DlgMsg ("已恢复默认位置：`r`n$p") $clrOk
                Set-Status '记录表已恢复到默认位置'
            } catch {
                Set-DlgMsg ('恢复失败：' + $_.Exception.Message) $clrBad
            }
        })

    Sync-DlgPath
    Set-DlgMsg '提示：更换位置时会把现有台账整体写到新文件；导入只补空字段，不会覆盖本机已有数据。'
    [void]$dlg.ShowDialog($form)
    $script:dDlg = $null
    $script:dTxtPath = $null
    $script:dLblMsg = $null
    $dlg.Dispose()
}

function Set-Status {
    param([string]$Text)
    $lblStatus.Text = ('{0}   ·   {1}' -f $Text, (Get-Date -Format 'HH:mm:ss'))
}

# ================================================================ 布局自适应
function Update-Layout {
    $cardW = [Math]::Max(700, $flow.ClientSize.Width - $flow.Padding.Horizontal - 6)
    foreach ($c in $flow.Controls) {
        if ($c -is [System.Windows.Forms.Panel]) {
            $c.Width = $cardW
            Set-RoundRegion -Ctrl $c -R 10
        }
    }
    $w = $header.Width
    $right = $w - 20
    $btnCopyAll.Location = [System.Drawing.Point]::new(($right - 132), 19)
    $btnPrint.Location = [System.Drawing.Point]::new(($right - 132 - 8 - 72), 19)
    $btnOpenAll.Location = [System.Drawing.Point]::new(($right - 132 - 8 - 72 - 8 - 88), 19)
    $btnRefresh.Location = [System.Drawing.Point]::new(($right - 132 - 8 - 72 - 8 - 88 - 8 - 72), 19)
    $dot.Location = [System.Drawing.Point]::new(($right - 132 - 8 - 72 - 8 - 88 - 8 - 72 - 8 - 68), 21)
    $lblState.Location = [System.Drawing.Point]::new(($right - 132 - 8 - 72 - 8 - 88 - 8 - 72 - 8 - 50), 22)
    $lblStatus.Width = $status.Width - 44 - 116 - 112
    if ($btnRecords) { $btnRecords.Location = [System.Drawing.Point]::new(($status.Width - 20 - 104), 4) }
    if ($btnTableCfg) { $btnTableCfg.Location = [System.Drawing.Point]::new(($status.Width - 20 - 104 - 8 - 104), 4) }
}

$flow.Add_Resize({ Update-Layout })
$form.Add_Resize({ Update-Layout })

# ================================================================ 卡片
$script:cards = @{}

function New-ProgressBar {
    param([int]$X, [int]$Y, [int]$W, [int]$Pct, $Color)
    $wrap = [System.Windows.Forms.Panel]::new()
    $wrap.Location = [System.Drawing.Point]::new($X, $Y)
    $wrap.Size = [System.Drawing.Size]::new($W, 6)
    $wrap.BackColor = [System.Drawing.Color]::FromArgb(232, 235, 241)
    Set-RoundRegion -Ctrl $wrap -R 3
    $fillW = [int][Math]::Round($W * ([Math]::Min(100, [Math]::Max(0, $Pct))) / 100.0)
    if ($fillW -gt 0) {
        $fill = [System.Windows.Forms.Panel]::new()
        $fill.Location = [System.Drawing.Point]::new(0, 0)
        $fill.Size = [System.Drawing.Size]::new($fillW, 6)
        $fill.BackColor = $Color
        [void]$wrap.Controls.Add($fill)
        Set-RoundRegion -Ctrl $fill -R 3
    }
    return $wrap
}

function New-MetricBox {
    param([string]$Title, [string]$Value, $ValColor, [int]$X, [int]$Y, [int]$W, [string]$Sub = '')
    $p = [System.Windows.Forms.Panel]::new()
    $p.Location = [System.Drawing.Point]::new($X, $Y)
    $p.Size = [System.Drawing.Size]::new($W, 62)
    $p.BackColor = $clrBox
    [void]$p.Controls.Add((New-Label $Title 12 7 8 $clrSub))
    if ($Sub) {
        [void]$p.Controls.Add((New-Label $Value 12 22 11 $ValColor -Bold))
        $lblSub = New-Label $Sub 12 41 7 $clrSub -NoAuto
        $lblSub.Size = [System.Drawing.Size]::new(($W - 16), 15)
        [void]$p.Controls.Add($lblSub)
    } else {
        [void]$p.Controls.Add((New-Label $Value 12 25 11.5 $ValColor -Bold))
    }
    Set-RoundRegion -Ctrl $p -R 8
    return $p
}

function Add-Card {
    param($Disk, $Report, $Info)

    $cardW = [Math]::Max(700, $flow.ClientSize.Width - $flow.Padding.Horizontal - 6)

    $card = [System.Windows.Forms.Panel]::new()
    $card.Width = $cardW
    $card.Height = 196
    $card.BackColor = $clrCard
    $card.Margin = [System.Windows.Forms.Padding]::new(0, 0, 0, 14)
    $card.Tag = @{ Kind = $(if ($Info.IsInternal) { 'INTERNAL' } else { 'USB' }); Info = $Info }

    $bar = [System.Windows.Forms.Panel]::new()
    $bar.Location = [System.Drawing.Point]::new(0, 0)
    $bar.Size = [System.Drawing.Size]::new(4, 196)
    $bar.BackColor = $Info.AccentColor
    [void]$card.Controls.Add($bar)

    [void]$card.Controls.Add((New-Label ($Info.Brand + '   ' + $Info.Model) 22 12 12.5 $clrText -Bold))

    $lblVol = New-Label $Info.VolumeText ($cardW - 300 - 22) 14 10 $clrAccent -Bold -NoAuto
    $lblVol.Size = [System.Drawing.Size]::new(300, 22)
    $lblVol.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $lblVol.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
    [void]$card.Controls.Add($lblVol)

    [void]$card.Controls.Add((New-Label $Info.SubText 22 40 8.5 $clrSub))

    $boxW = 142
    $gap = 10
    $x0 = 22
    $y0 = 68
    [void]$card.Controls.Add((New-MetricBox '通电时间' $Info.PowerText $clrText $x0 $y0 $boxW))
    [void]$card.Controls.Add((New-MetricBox '坏道状况' $Info.BadText $Info.BadColor ($x0 + $boxW + $gap) $y0 $boxW $Info.BadSub))
    [void]$card.Controls.Add((New-MetricBox '健康状态' $Info.HealthText $Info.HealthColor ($x0 + 2 * ($boxW + $gap)) $y0 $boxW))
    [void]$card.Controls.Add((New-MetricBox '温度/类型' $Info.TempText $clrText ($x0 + 3 * ($boxW + $gap)) $y0 $boxW))

    [void]$card.Controls.Add((New-ProgressBar 22 136 376 $Info.UsedPercent $Info.BarColor))

    $capText = New-Label $Info.CapacityText ($cardW - 340 - 22) 128 8.5 $clrSub -NoAuto
    $capText.Size = [System.Drawing.Size]::new(340, 20)
    $capText.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $capText.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
    [void]$card.Controls.Add($capText)

    $btnCopy = New-FlatButton '复制' 78
    $btnCopy.Height = 28
    $btnCopy.Location = [System.Drawing.Point]::new(22, 158)
    $btnCopy.Tag = $Report
    $btnCopy.Add_Click({
            param($s, $e)
            [void](Set-TextClipboard -Text (((New-ReportTitle -Count 1) + [string]$s.Tag).TrimEnd()))
            Set-Status '已复制到剪贴板'
        })
    [void]$card.Controls.Add($btnCopy)

    $btnOpen = New-FlatButton '打开磁盘' 88
    $btnOpen.Height = 28
    $btnOpen.Location = [System.Drawing.Point]::new((22 + 78 + 8), 158)
    $btnOpen.Tag = $Info.Letter
    $btnOpen.Add_Click({
            param($s, $e)
            $lt = [string]$s.Tag
            if ($lt) {
                try { Start-Process explorer.exe -ArgumentList ($lt + ':\') } catch { }
            } else {
                Set-Status '该设备没有可打开的盘符'
            }
        })
    [void]$card.Controls.Add($btnOpen)

    $tip = New-Label '信息会自动复制到剪贴板，也可点上方蓝色按钮一次复制全部设备' (22 + 78 + 8 + 88 + 14) 168 8 $clrSub
    [void]$card.Controls.Add($tip)

    Set-RoundRegion -Ctrl $card -R 10
    $card.Add_Resize({ param($s, $e) Set-RoundRegion -Ctrl $s -R 10 })
    $flow.Controls.Add($card)

    $script:cards[$Info.Key] = $card
    return $card
}

# ================================================================ 数据整理
function Get-DeviceInfo {
    param($Disk)
    $vols = Get-DiskVolumeInfo -DiskNumber $Disk.Index
    $smart = Get-SmartInfo -Index $Disk.Index -Exe $script:SmartCtl
    $report = New-DiskReport -Disk $Disk -Smart $smart -Volumes $vols

    $model = $Disk.Model
    if ($smart -and $smart.Ok -and $smart.Model) { $model = $smart.Model }
    $brand = Get-BrandName -Model $model

    $sn = $Disk.Serial
    if ($smart -and $smart.Ok -and $smart.Serial) { $sn = $smart.Serial }
    $subParts = @()
    if ($sn) { $subParts += 'SN ' + $sn.Trim() }
    if ($smart -and $smart.Firmware) { $subParts += '固件 ' + $smart.Firmware }
    $busText = 'USB'
    if ($Disk.BusType) { $busText = [string]$Disk.BusType }
    $subParts += (Get-MediaTypeText -MediaType ([string]$Disk.MediaType)) + ' · ' + $busText

    $totalB = [double]$Disk.Size
    $freeB = 0
    foreach ($v in $vols) { $freeB += [double]$v.Free }
    $usedPct = 0
    if ($totalB -gt 0) { $usedPct = 100 - (100 * $freeB / $totalB) }

    $capText = '总 {0} · 可用 {1}' -f (Format-Bytes $totalB), (Format-Bytes $freeB)

    $letter = ''
    $volText = '未挂载'
    if ($vols.Count -gt 0) {
        $letter = $vols[0].Letter
        $fmts = @()
        foreach ($v in $vols) {
            if ($v.Format -and -not ($fmts -contains $v.Format)) { $fmts += $v.Format }
        }
        $volText = ($fmts -join ' / ')
        if ($vols[0].Label) { $volText = $vols[0].Label + '  ·  ' + $volText }
    }

    $powerText = '无法读取'
    if ($smart -and $smart.Ok -and $smart.Hours -ne $null) {
        $days = ([double]$smart.Hours) / 24.0
        $powerText = '{0:N0} 天' -f $days
    }

    $badText = '无法检测'
    $badSub = ''
    $badDetail = ''
    $badReText = '—'
    $badPeText = '—'
    $badUnText = '—'
    $badColor = $clrSub
    if ($smart -and $smart.Ok) {
        $r = ConvertTo-Int $smart.Realloc
        $p = ConvertTo-Int $smart.Pending
        $u = ConvertTo-Int $smart.Uncorrect
        $rt = $(if ($r -ne $null) { [string]$r } else { '?' })
        $pt = $(if ($p -ne $null) { [string]$p } else { '?' })
        $ut = $(if ($u -ne $null) { [string]$u } else { '?' })
        $isBad = (($r -ne $null -and $r -gt 0) -or ($p -ne $null -and $p -gt 0) -or ($u -ne $null -and $u -gt 0))
        $badText = '重映射 ' + $rt
        $badSub = '待处理 ' + $pt + ' · 不可纠正 ' + $ut
        $badReText = $rt + ' 扇区'
        $badPeText = $pt + ' 扇区'
        $badUnText = $ut + ' 扇区'
        if ($isBad) {
            $badDetail = '异常 · 重新分配 ' + $rt + ' · 待处理 ' + $pt + ' · 不可纠正 ' + $ut
            $badColor = $clrBad
        } else {
            $badDetail = '重新分配 ' + $rt + ' · 待处理 ' + $pt + ' · 不可纠正 ' + $ut
            $badColor = $clrOk
        }
    } elseif ($smart -and -not $smart.Ok) {
        $badText = '不支持 SMART'
        $badSub = ''
        $badDetail = '无法检测'
    }

    $healthText = '未知'
    $healthColor = $clrSub
    if ($smart -and $smart.Ok) {
        if ($smart.Passed -eq $true) { $healthText = 'PASSED'; $healthColor = $clrOk }
        elseif ($smart.Passed -eq $false) { $healthText = 'FAILED'; $healthColor = $clrBad }
        else { $healthText = '无结论' }
    }

    $tempText = '—'
    if ($smart -and $smart.Ok) {
        $tt = @()
        if ($smart.Temp -ne $null) { $tt += ('{0}°C' -f $smart.Temp) }
        if ($smart.Rotation -ne $null) {
            if ([int]$smart.Rotation -eq 0) { $tt += 'SSD' } else { $tt += ('{0}转' -f $smart.Rotation) }
        }
        if ($tt.Count -eq 0) { $tt += '—' }
        $tempText = ($tt -join ' / ')
    }

    $isInternal = -not (($Disk.BusType -in @('USB', 'Thunderbolt', '1394', 'SD', 'Fibre')) -or ($Disk.PnP -like 'USBSTOR*') -or ($Disk.PnP -like 'USB\*'))

    # ---- 写入硬盘台账（去重后追加/更新，重复的盘只更新不新增）
    $recordStatus = ''
    try {
        $recordStatus = Save-DiskRecordFromDisk -Disk $Disk -Smart $smart -Volumes $vols
    } catch {
        $recordStatus = '记录失败：' + $_.Exception.Message
        try { Add-Content -Path (Join-Path $env:TEMP 'usbdisk-exe\record-error.log') -Value ((Get-Date).ToString('HH:mm:ss') + '  ' + $_.Exception.ToString()) -Encoding UTF8 } catch { }
    }
    $totalText = Format-Bytes $totalB
    $freeText = Format-Bytes $freeB
    $fmtText = ''
    $labelText = ''
    if ($vols.Count -gt 0) {
        $ff = @()
        foreach ($v in $vols) { if ($v.Format -and -not ($ff -contains $v.Format)) { $ff += [string]$v.Format } }
        $fmtText = ($ff -join '/')
        if ($vols[0].Label) { $labelText = [string]$vols[0].Label }
    }

    $labelPowerText = $powerText
    if ($smart -and $smart.Ok -and $smart.Hours -ne $null) {
        $labelPowerText = ('{0:N0}h' -f $smart.Hours)
    }
    $labelHealthText = $healthText
    if ($smart -and $smart.Ok -and $smart.Temp -ne $null) {
        $labelHealthText = ($healthText + ' ' + ('{0}°C' -f $smart.Temp))
    }

    $accent = $clrAccent
    if ($badColor -eq $clrBad -or $healthColor -eq $clrBad) { $accent = $clrBad }
    elseif ($badColor -eq $clrOk -and $healthColor -eq $clrOk) { $accent = $clrOk }

    $barColor = $clrAccent
    if ($badColor -eq $clrBad -or $healthColor -eq $clrBad) { $barColor = $clrBad }
    elseif ($badColor -eq $clrOk -and $healthColor -eq $clrOk) { $barColor = $clrOk }

    return [pscustomobject]@{
        Key          = $Disk.PnP + '|' + $Disk.Size
        Brand        = $brand
        Model        = $(if ($model) { $model } else { '未知设备' })
        SubText      = ($subParts -join '   ·   ')
        VolumeText   = $volText
        Letter       = $letter
        CapacityText = $capText
        UsedPercent  = [Math]::Round($usedPct, 0)
        PowerText    = $powerText
        BadText      = $badText
        BadSub       = $badSub
        BadDetail    = $badDetail
        BadReText    = $badReText
        BadPeText    = $badPeText
        BadUnText    = $badUnText
        BadColor     = $badColor
        HealthText   = $healthText
        HealthColor  = $healthColor
        TempText     = $tempText
        AccentColor  = $accent
        BarColor     = $barColor
        IsInternal   = $isInternal
        TotalText    = $totalText
        FreeText     = $freeText
        FmtText      = $fmtText
        LabelText    = $labelText
        SnText       = $sn
        LabelPowerText  = $labelPowerText
        LabelHealthText = $labelHealthText
        RecordStatus = $recordStatus
        Report       = $report
    }
}

# ================================================================ 扫描
$script:busy = $false

function Update-Devices {
    if ($script:busy) { return }
    $script:busy = $true
    try {
        $disks = @(Get-UsbDiskList -IncludeAll:$true)

        if ($Demo -and $disks.Count -eq 0) {
            $phys = Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($phys) {
                $disks = @([pscustomobject]@{
                        Index     = [int]$phys.Index
                        Model     = [string]$phys.Model
                        Serial    = [string]$phys.SerialNumber
                        Size      = [uint64]$phys.Size
                        PnP       = [string]$phys.PNPDeviceID
                        BusType   = ''
                        MediaType = [string]$phys.MediaType
                    })
            }
        }

        $present = @{}
        foreach ($d in $disks) { $present[$d.PnP + '|' + $d.Size] = $d }

        $gone = @()
        foreach ($k in $script:cards.Keys) { if (-not $present.ContainsKey($k)) { $gone += $k } }
        foreach ($k in $gone) {
            $c = $script:cards[$k]
            $flow.Controls.Remove($c)
            $c.Dispose()
            $script:cards.Remove($k)
        }

        $newOnes = @()
        foreach ($k in $present.Keys) { if (-not $script:cards.ContainsKey($k)) { $newOnes += $present[$k] } }

        if ($newOnes.Count -gt 0) {
            if ($flow.Controls.Contains($emptyTip)) { $flow.Controls.Remove($emptyTip) }
            $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            foreach ($d in $newOnes) {
                Set-Status ('正在读取 ' + $d.Model + ' …')
                [System.Windows.Forms.Application]::DoEvents()
                try {
                    $info = Get-DeviceInfo -Disk $d
                    [void](Add-Card -Disk $d -Report $info.Report -Info $info)
                    [void](Set-TextClipboard -Text $info.Report)
                    $stMsg = '已识别 ' + $info.Brand + '，信息已复制到剪贴板'
                    if ($info.RecordStatus) { $stMsg = $stMsg + '   ·   ' + $info.RecordStatus }
                    Set-Status $stMsg
                    if (-not $form.Visible) {
                        $form.Show()
                        $form.ShowInTaskbar = $true
                        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
                        $form.Activate()
                    }
                } catch {
                    Set-Status ('读取失败：' + $_.Exception.Message)
                }
            }
            $form.Cursor = [System.Windows.Forms.Cursors]::Default
            Update-Layout
        } else {
            if ($script:cards.Count -eq 0 -and -not $flow.Controls.Contains($emptyTip)) {
                $flow.Controls.Add($emptyTip)
                Update-Layout
            }
        }
    } finally {
        $script:busy = $false
    }
}

# ================================================================ 按钮行为
$btnRefresh.Add_Click({
        Update-Devices
        Set-Status '已刷新'
    })

function Get-RawReports {
    $parts = @()
    foreach ($c in $flow.Controls) {
        if ($c -is [System.Windows.Forms.Panel] -and $c.Tag -and [string]$c.Tag.Kind -eq 'USB') {
            foreach ($child in $c.Controls) {
                if ($child -is [System.Windows.Forms.Button] -and $child.Text -eq '复制') {
                    $parts += [string]$child.Tag
                }
            }
        }
    }
    return $parts
}

function Get-AllReports {
    $raw = @(Get-RawReports)
    if ($raw.Count -eq 0) { return @() }
    $out = @()
    for ($i = 0; $i -lt $raw.Count; $i++) {
        $out += ((New-ReportTitle -Count $raw.Count -Index ($i + 1)) + $raw[$i])
    }
    return $out
}

$btnCopyAll.Add_Click({
        $parts = @(Get-AllReports)
        if ($parts.Count -eq 0) { Set-Status '没有可复制的移动硬盘'; return }
        $text = ($parts -join "`r`n").TrimEnd()
        $note = ([string]$txtNote.Text).Trim()
        if ($note) { $text = $text + "`r`n`r`n备注：" + $note }
        $ok = Set-TextClipboard -Text $text
        if ($ok) {
            Set-Status ('已复制 ' + $parts.Count + ' 块移动硬盘的信息到剪贴板')
        } else {
            Set-Status '复制失败，剪贴板被其他程序占用'
        }
    })

# ================================================================ 标签打印（60mm 宽 × 40mm 高）
$script:labelNote = ''
$script:labelCards = @()
$script:labelIndex = 0
$script:labelPrinter = 'Gojise TP732'
# 纸的实际尺寸：宽 60mm × 高 40mm（横版，横向 6cm、纵向 4cm）
$script:labelW = 60.0
$script:labelH = 40.0
# 实测：页宽开到「标签宽 + 13.5mm」时，打印坐标与纸面 1:1 对齐（内容不平移）；
$script:labelOffX = 0.0
$script:labelOffY = 0.0


function Test-PrinterExists {
    param([string]$Name)
    if (-not $Name) { return $false }
    try { return [bool](Get-Printer -Name $Name -ErrorAction Stop) } catch { return $false }
}

function Get-CardInfos {
    $out = @()
    foreach ($c in $flow.Controls) {
        if ($c -is [System.Windows.Forms.Panel] -and $c.Tag -and [string]$c.Tag.Kind -eq 'USB' -and $c.Tag.Info) {
            $out += $c.Tag.Info
        }
    }
    return $out
}

function Draw-Label {
    param($g, $Info, $Note)

    $g.PageUnit = [System.Drawing.GraphicsUnit]::Millimeter
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    if ($script:labelOffX -ne 0 -or $script:labelOffY -ne 0) {
        $g.TranslateTransform([single]$script:labelOffX, [single]$script:labelOffY)
    }

    $W = $script:labelW
    $H = $script:labelH
    $pad = 3.2
    $inner = $W - $pad * 2
    $black = [System.Drawing.Brushes]::Black
    $linePen = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 0.4)

    $fBrand = [System.Drawing.Font]::new('Microsoft YaHei', 3.2, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
    $fModel = [System.Drawing.Font]::new('Microsoft YaHei', 2.2, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
    $fKey = [System.Drawing.Font]::new('Microsoft YaHei', 2.1, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
    $fVal = [System.Drawing.Font]::new('Microsoft YaHei', 2.1, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
    $fNote = [System.Drawing.Font]::new('Microsoft YaHei', 2.2, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)

    $sf = [System.Drawing.StringFormat]::new()
    $sf.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
    $sf.FormatFlags = [System.Drawing.StringFormatFlags]::LineLimit

    $sfR = [System.Drawing.StringFormat]::new()
    $sfR.Alignment = [System.Drawing.StringAlignment]::Far
    $sfR.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
    $sfR.FormatFlags = [System.Drawing.StringFormatFlags]::LineLimit
    $sfNote = [System.Drawing.StringFormat]::new()
    $sfNote.Trimming = [System.Drawing.StringTrimming]::None

    # ---- 品牌（去掉括号别名）
    $y = 2.0
    $brandDisp = [string]$Info.Brand
    $lp = $brandDisp.IndexOf('（')
    if ($lp -lt 1) { $lp = $brandDisp.IndexOf('(') }
    if ($lp -gt 0) { $brandDisp = $brandDisp.Substring(0, $lp).Trim() }
    $g.DrawString($brandDisp, $fBrand, $black, [System.Drawing.RectangleF]::new($pad, $y, $inner, 4.6), $sf)
    $y += 4.2

    # ---- 型号（一行，超长自动省略）
    if ($Info.Model) {
        $g.DrawString([string]$Info.Model, $fModel, $black, [System.Drawing.RectangleF]::new($pad, $y, $inner, 3.6), $sf)
        $y += 3.0
    }

    $g.DrawLine($linePen, $pad, ($y + 0.2), ($W - $pad), ($y + 0.2))
    $y += 1.0

    $fmtParts = @()
    if ($Info.FmtText) { $fmtParts += [string]$Info.FmtText }
    if ($Info.LabelText) { $fmtParts += [string]$Info.LabelText }
    $fmtVal = ($fmtParts -join ' · ')
    $pv = [string]$Info.LabelPowerText
    if (-not $pv) { $pv = [string]$Info.PowerText }
    $hv = [string]$Info.LabelHealthText
    if (-not $hv) { $hv = [string]$Info.HealthText }

    # ---- SN 独占一行
    $kw = 7.5
    $g.DrawString('SN', $fKey, $black, [System.Drawing.RectangleF]::new($pad, ($y + 0.3), $kw, 3.6), $sf)
    $g.DrawString([string]$Info.SnText, $fVal, $black, [System.Drawing.RectangleF]::new([single]($pad + $kw), $y, [single]($inner - $kw), 3.6), $sf)
    $y += 3.2

    # ---- 左右两栏，各 3 行
    $leftK = @('总容量', '可用')
    if (-not $fmtVal) { $fmtVal = '—' }
    $leftV = @([string]$Info.TotalText, [string]$Info.FreeText)
    $rightK = @('通电', '健康')
    $badV = ([string]$Info.BadDetail).Replace('不支持 SMART','不支持').Replace('不支持SMART','不支持')
    $rightV = @($pv, $hv)

    $rightV = $rightV | ForEach-Object { ([string]$_).Replace('不支持 SMART','不支持').Replace('不支持SMART','不支持') }
    $kwL = 9.6
    $colL = 24.0
    $gapC = 3.0
    $colR = [single]($inner - $colL - $gapC)
    $rowH = 3.2
    $xL = $pad
    $xR = [single]($pad + $colL + $gapC)

    for ($i = 0; $i -lt 2; $i++) {
        if ($leftV[$i]) {
            $g.DrawString($leftK[$i], $fKey, $black, [System.Drawing.RectangleF]::new($xL, ($y + 0.3), $kwL, 3.6), $sf)
            $lf = $sfR
            $g.DrawString($leftV[$i], $fVal, $black, [System.Drawing.RectangleF]::new([single]($xL + $kwL), $y, [single]($colL - $kwL), 3.6), $lf)
        }
        if ($rightV[$i]) {
            $g.DrawString($rightK[$i], $fKey, $black, [System.Drawing.RectangleF]::new($xR, ($y + 0.3), $kw, 3.6), $sf)
            $g.DrawString($rightV[$i], $fVal, $black, [System.Drawing.RectangleF]::new([single]($xR + $kw), $y, [single]($colR - $kw), 3.6), $sf)
        }
        $y += $rowH
    }

    # ---- 坏道（三项各占一行，最下方）
    $g.DrawLine($linePen, $pad, ($y + 0.4), ($W - $pad), ($y + 0.4))
    $y += 1.4
    $badRows = @(
        @('重新分配', [string]$Info.BadReText),
        @('待处理',   [string]$Info.BadPeText),
        @('不可纠正', [string]$Info.BadUnText)
    )
    $kColW = 9.6
    for ($bi = 0; $bi -lt $badRows.Count; $bi++) {
        if ($bi -eq 0) {
            $g.DrawString('坏道', $fKey, $black, [System.Drawing.RectangleF]::new($pad, ($y + 0.3), $kwL, 3.6), $sf)
        }
        $bx = [single]($pad + $kwL)
        $g.DrawString($badRows[$bi][0], $fKey, $black, [System.Drawing.RectangleF]::new($bx, ($y + 0.3), $kColW, 3.6), $sf)
        $g.DrawString($badRows[$bi][1], $fVal, $black, [System.Drawing.RectangleF]::new([single]($bx + $kColW), $y, [single]($inner - $kwL - $kColW), 3.6), $sf)
        $y += 3.0
    }

    # ---- 备注
    if ($Note) {
        $g.DrawLine($linePen, $pad, ($y + 0.4), ($W - $pad), ($y + 0.4))
        $y += 1.4
        $g.DrawString('备注', $fKey, $black, [System.Drawing.RectangleF]::new($pad, ($y + 0.3), $kw, 3.6), $sf)
        $avail = $H - 4.4 - $y
        if ($avail -gt 2.4) {
            $g.DrawString($Note, $fNote, $black, [System.Drawing.RectangleF]::new([single]($pad + $kw), $y, [single]($inner - $kw), $avail), $sfNote)
        }
    }

    $stamp = '记录时间 ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')
    $fStamp = [System.Drawing.Font]::new('Microsoft YaHei', 1.9, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
    $g.DrawString($stamp, $fStamp, $black, [System.Drawing.RectangleF]::new($pad, ($H - 4.2), $inner, 2.6), $sf)
}
$btnPrint.Add_Click({
        $cards = @(Get-CardInfos)
        if ($cards.Count -eq 0) { Set-Status '没有可打印的移动硬盘'; return }

        $script:labelCards = $cards
        $script:labelIndex = 0
        $script:labelNote = ([string]$txtNote.Text).Trim()

        $pd = [System.Drawing.Printing.PrintDocument]::new()
        $pd.DocumentName = '移动硬盘标签 60x40'
        # 页面开大到「偏移 + 标签尺寸」，内容从偏移量处开始画，抵消机械偏移
        $pw = [int][Math]::Round(($script:labelW + 13.5) / 25.4 * 100)
        $ph = [int][Math]::Round(($script:labelOffY + $script:labelH + 0.6) / 25.4 * 100)
        $paper = [System.Drawing.Printing.PaperSize]::new('Label 60x40mm', $pw, $ph)
        $pd.DefaultPageSettings.PaperSize = $paper
        $pd.DefaultPageSettings.Margins = [System.Drawing.Printing.Margins]::new(0, 0, 0, 0)
        $pd.DefaultPageSettings.Landscape = $false

        if (Test-PrinterExists $script:labelPrinter) {
            $pd.PrinterSettings.PrinterName = $script:labelPrinter
        }
        $pd.PrintController = [System.Drawing.Printing.StandardPrintController]::new()

        $pd.Add_PrintPage({
                param($s, $e)
                if ($script:labelIndex -ge $script:labelCards.Count) {
                    $e.HasMorePages = $false
                    return
                }
                try {
                    Draw-Label $e.Graphics $script:labelCards[$script:labelIndex] $script:labelNote
                } catch {
                }
                $script:labelIndex = $script:labelIndex + 1
                $e.HasMorePages = ($script:labelIndex -lt $script:labelCards.Count)
            })

        if (-not (Test-PrinterExists $script:labelPrinter)) {
            $dlg = [System.Windows.Forms.PrintDialog]::new()
            $dlg.Document = $pd
            $dlg.UseEXDialog = $true
            if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        }

        try {
            $pd.Print()
            Set-Status ('已按 40×60mm 标签纸打印 ' + $cards.Count + ' 张')
        } catch {
            Set-Status ('打印失败：' + $_.Exception.Message)
        }
    })

$btnOpenAll.Add_Click({
        $opened = 0
        foreach ($c in $flow.Controls) {
            if ($c -is [System.Windows.Forms.Panel]) {
                foreach ($child in $c.Controls) {
                    if ($child -is [System.Windows.Forms.Button] -and $child.Text -eq '打开磁盘') {
                        $lt = [string]$child.Tag
                        if ($lt) { try { Start-Process explorer.exe -ArgumentList ($lt + ':\'); $opened++ } catch { } }
                    }
                }
            }
        }
        if ($opened -eq 0) { Set-Status '没有可打开的盘符' } else { Set-Status ('已打开 ' + $opened + ' 个窗口') }
    })

# ================================================================ 托盘
$ni = [System.Windows.Forms.NotifyIcon]::new()
$ni.Icon = [System.Drawing.SystemIcons]::Application
$ni.Text = '移动硬盘信息'
$ni.Visible = $true
$menu = [System.Windows.Forms.ContextMenuStrip]::new()
[void]$menu.Items.Add('显示窗口').Add_Click({
        $form.Show()
        $form.ShowInTaskbar = $true
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        $form.Activate()
    })
[void]$menu.Items.Add('立即刷新').Add_Click({ Update-Devices; Set-Status '已刷新' })
[void]$menu.Items.Add('退出').Add_Click({
        $ni.Visible = $false
        $form.Close()
    })
$ni.ContextMenuStrip = $menu
$ni.Add_DoubleClick({
        $form.Show()
        $form.ShowInTaskbar = $true
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        $form.Activate()
    })

$form.Add_Resize({
        if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
            $form.Hide()
            $form.ShowInTaskbar = $false
        }
    })

# ================================================================ 启动
$timer = [System.Windows.Forms.Timer]::new()
$timer.Interval = [Math]::Max(1500, $PollSeconds * 1000)
$timer.Add_Tick({ Update-Devices })

$form.Add_Shown({
        Update-Layout
        Update-Devices
        $timer.Start()
        Set-Status '监听中，插入移动硬盘会自动识别'
    })

if ($Minimized) {
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized
    $form.ShowInTaskbar = $false
}

[void][System.Windows.Forms.Application]::Run($form)

$timer.Stop()
$ni.Visible = $false
$ni.Dispose()