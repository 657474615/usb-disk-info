# 打印位置校准页：纸 60mm 宽 × 40mm 高（横版）
# 页面与内容 1:1，画 60×40 边框 + 5mm 网格 + 四角块 + 10mm 刻度
param(
    [string]$PrinterName = 'Gojise TP732',
    [double]$OffX = 0.0,
    [double]$OffY = 0.0,
    [double]$LabelW = 60.0,
    [double]$LabelH = 40.0
)

Add-Type -AssemblyName System.Drawing

$ok = $false
try { $ok = [bool](Get-Printer -Name $PrinterName -ErrorAction Stop) } catch { $ok = $false }
if (-not $ok) {
    "找不到打印机：$PrinterName"
    exit 1
}

$pageW = $LabelW + 11.5
$pageH = $LabelH + 0.6
$pw = [int][Math]::Round($pageW / 25.4 * 100)
$ph = [int][Math]::Round($pageH / 25.4 * 100)

$pd = [System.Drawing.Printing.PrintDocument]::new()
$pd.DocumentName = '标签校准页'
$pd.PrinterSettings.PrinterName = $PrinterName
$pd.DefaultPageSettings.PaperSize = [System.Drawing.Printing.PaperSize]::new('LabelCal', $pw, $ph)
$pd.DefaultPageSettings.Margins = [System.Drawing.Printing.Margins]::new(0, 0, 0, 0)
$pd.DefaultPageSettings.Landscape = $false
$pd.PrintController = [System.Drawing.Printing.StandardPrintController]::new()

$pd.Add_PrintPage({
        param($s, $e)
        $g = $e.Graphics
        $g.PageUnit = [System.Drawing.GraphicsUnit]::Millimeter
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $g.Clear([System.Drawing.Color]::White)

        $black = [System.Drawing.Brushes]::Black
        $penMid = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 0.8)
        $penGrid = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(170, 170, 170), 0.2)

        $x0 = [single]$OffX
        $y0 = [single]$OffY
        $w = [single]$LabelW
        $h = [single]$LabelH

        for ($gx = 0; $gx -le $w; $gx += 5) { $g.DrawLine($penGrid, ($x0 + $gx), $y0, ($x0 + $gx), ($y0 + $h)) }
        for ($gy = 0; $gy -le $h; $gy += 5) { $g.DrawLine($penGrid, $x0, ($y0 + $gy), ($x0 + $w), ($y0 + $gy)) }

        $g.DrawRectangle($penMid, $x0, $y0, $w, $h)

        $g.FillRectangle($black, $x0, $y0, 4, 4)
        $g.FillRectangle($black, ($x0 + $w - 4), $y0, 4, 4)
        $g.FillRectangle($black, $x0, ($y0 + $h - 4), 4, 4)
        $g.FillRectangle($black, ($x0 + $w - 4), ($y0 + $h - 4), 4, 4)

        $cx = [single]($x0 + $w / 2)
        $cy = [single]($y0 + $h / 2)
        $g.DrawLine($penMid, $cx, ($cy - 4), $cx, ($cy + 4))
        $g.DrawLine($penMid, ($cx - 4), $cy, ($cx + 4), $cy)

        $f1 = [System.Drawing.Font]::new('Microsoft YaHei', 3.6, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
        $f2 = [System.Drawing.Font]::new('Microsoft YaHei', 2.2, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)

        $g.DrawString('60 x 40 横版', $f1, $black, [System.Drawing.RectangleF]::new([single]($x0 + 8), [single]($y0 + 8), 40, 6))
        $g.DrawString('黑框应贴满纸的四周', $f2, $black, [System.Drawing.RectangleF]::new([single]($x0 + 8), [single]($y0 + 15), 40, 3))
        $g.DrawString(('偏移 X{0} Y{1}mm' -f $OffX, $OffY), $f2, $black, [System.Drawing.RectangleF]::new([single]($x0 + 8), [single]($y0 + 19), 40, 3))

        for ($i = 1; $i -le 5; $i++) {
            $xx = $i * 10
            $g.DrawLine($penMid, ($x0 + $xx), $y0, ($x0 + $xx), ($y0 + 2.6))
            $g.DrawString([string]$xx, $f2, $black, [System.Drawing.RectangleF]::new([single]($x0 + $xx - 1.8), [single]($y0 + 2.8), 8, 3))
        }
        for ($i = 1; $i -le 3; $i++) {
            $yy = $i * 10
            $g.DrawLine($penMid, $x0, ($y0 + $yy), ($x0 + 2.6), ($y0 + $yy))
            $g.DrawString([string]$yy, $f2, $black, [System.Drawing.RectangleF]::new([single]($x0 + 3), [single]($y0 + $yy - 1.4), 8, 3))
        }

        $g.DrawString((Get-Date -Format 'HH:mm:ss'), $f2, $black, [System.Drawing.RectangleF]::new([single]($x0 + 8), [single]($y0 + $h - 7), 40, 3))

        $e.HasMorePages = $false
    })

try {
    $pd.Print()
    "已发送校准页：页面 {0}x{1}mm，内容 {2}x{3}mm 起点 ({4},{5})" -f $pageW, $pageH, $LabelW, $LabelH, $OffX, $OffY
} catch {
    "打印失败：" + $_.Exception.Message
}