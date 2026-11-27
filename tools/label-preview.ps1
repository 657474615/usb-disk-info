# 标签预览：60mm 宽 × 40mm 高 @203dpi，输出 PNG（不实际打印）
param([string]$Out = '')

Add-Type -AssemblyName System.Drawing

$W = 60.0
$H = 40.0
$DPI = 203

$brand = 'Western Digital'
$model = 'WDC WD20PURX-78P6ZY0'
$sn = 'WD-WCC4M6LT7TXX'
$fmt = ''
$total = '1.82 TB'
$free = '349.71 GB'
$power = '43,190h'
$badRe = '0 扇区'
$badPe = '0 扇区'
$badUn = '0 扇区'
$health = 'PASSED 27°C'
$note = ''

if (-not $Out) { $Out = Join-Path $PSScriptRoot 'label-preview.png' }

$pxW = [int][Math]::Round($W / 25.4 * $DPI)
$pxH = [int][Math]::Round($H / 25.4 * $DPI)

$bmp = New-Object System.Drawing.Bitmap($pxW, $pxH)
$bmp.SetResolution($DPI, $DPI)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::White)
$g.PageUnit = [System.Drawing.GraphicsUnit]::Millimeter
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

$pad = 3.2
$inner = $W - $pad * 2
$black = [System.Drawing.Brushes]::Black
$linePen = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 0.4)

$fBrand = New-Object System.Drawing.Font('Microsoft YaHei', 3.2, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
$fModel = New-Object System.Drawing.Font('Microsoft YaHei', 2.2, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
$fKey = New-Object System.Drawing.Font('Microsoft YaHei', 2.1, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
$fVal = New-Object System.Drawing.Font('Microsoft YaHei', 2.1, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
$fNote = New-Object System.Drawing.Font('Microsoft YaHei', 2.2, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)
$fStamp = New-Object System.Drawing.Font('Microsoft YaHei', 1.9, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)

$sf = New-Object System.Drawing.StringFormat
$sf.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
$sf.FormatFlags = [System.Drawing.StringFormatFlags]::LineLimit

$sfR = New-Object System.Drawing.StringFormat
$sfR.Alignment = [System.Drawing.StringAlignment]::Far
$sfR.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
$sfR.FormatFlags = [System.Drawing.StringFormatFlags]::LineLimit

$sfNote = New-Object System.Drawing.StringFormat
$sfNote.Trimming = [System.Drawing.StringTrimming]::None

$y = 2.0
$g.DrawString($brand, $fBrand, $black, (New-Object System.Drawing.RectangleF($pad, $y, $inner, 4.6)), $sf)
$y += 4.2

$g.DrawString($model, $fModel, $black, (New-Object System.Drawing.RectangleF($pad, $y, $inner, 3.6)), $sf)
$y += 3.0

$g.DrawLine($linePen, $pad, ($y + 0.2), ($W - $pad), ($y + 0.2))
$y += 1.0

$kw = 7.5
$g.DrawString('SN', $fKey, $black, (New-Object System.Drawing.RectangleF($pad, ($y + 0.3), $kw, 3.6)), $sf)
$g.DrawString($sn, $fVal, $black, (New-Object System.Drawing.RectangleF(($pad + $kw), $y, ($inner - $kw), 3.6)), $sf)
$y += 3.2

$leftK = @('总容量', '可用')
$leftV = @($total, $free)
$rightK = @('通电', '健康')
$rightV = @($power, $health)
#

$kwL = 9.6
$colL = 24.0
$gapC = 3.0
$colR = $inner - $colL - $gapC
$rowH = 3.2
$dxR = $pad + $colL + $gapC
$dy = $y
for ($i = 0; $i -lt 2; $i++) {
    $lf = $sfR
    $g.DrawString($leftK[$i], $fKey, $black, (New-Object System.Drawing.RectangleF($pad, ($dy + 0.3), $kwL, 3.6)), $sf)
    $g.DrawString($leftV[$i], $fVal, $black, (New-Object System.Drawing.RectangleF(($pad + $kwL), $dy, ($colL - $kwL), 3.6)), $lf)
    $g.DrawString($rightK[$i], $fKey, $black, (New-Object System.Drawing.RectangleF($dxR, ($dy + 0.3), $kw, 3.6)), $sf)
    $g.DrawString($rightV[$i], $fVal, $black, (New-Object System.Drawing.RectangleF(($dxR + $kw), $dy, ($colR - $kw), 3.6)), $sf)
    $dy += $rowH
}
$y = $dy
$g.DrawLine($linePen, $pad, ($y + 0.4), ($W - $pad), ($y + 0.4))
$y += 1.4
$badRows = @(
    @('重新分配', $badRe),
    @('待处理',   $badPe),
    @('不可纠正', $badUn)
)
$kColW = 9.6
for ($bi = 0; $bi -lt $badRows.Count; $bi++) {
    if ($bi -eq 0) {
        $g.DrawString('坏道', $fKey, $black, (New-Object System.Drawing.RectangleF($pad, ($y + 0.3), $kwL, 3.6)), $sf)
    }
    $bx = $pad + $kwL
    $g.DrawString($badRows[$bi][0], $fKey, $black, (New-Object System.Drawing.RectangleF($bx, ($y + 0.3), $kColW, 3.6)), $sf)
    $g.DrawString($badRows[$bi][1], $fVal, $black, (New-Object System.Drawing.RectangleF(($bx + $kColW), $y, ($inner - $kwL - $kColW), 3.6)), $sf)
    $y += 3.0
}


if ($note) {
    $g.DrawLine($linePen, $pad, ($y + 0.4), ($W - $pad), ($y + 0.4))
    $y += 1.4
    $g.DrawString('备注', $fKey, $black, (New-Object System.Drawing.RectangleF($pad, ($y + 0.3), $kw, 3.6)), $sf)
    $g.DrawString($note, $fNote, $black, (New-Object System.Drawing.RectangleF(($pad + $kw), $y, ($inner - $kw), ($H - 4.4 - $y))), $sfNote)
}

$stamp = '记录时间 ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')
$g.DrawString($stamp, $fStamp, $black, (New-Object System.Drawing.RectangleF($pad, ($H - 4.2), $inner, 2.6)), $sf)

$g.Dispose()
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
"已生成：$Out  ($pxW x $pxH @ ${DPI}dpi)"