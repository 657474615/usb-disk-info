# 标尺页：页面按纸实测 60x40mm 开，画满宽边框 + 50mm 横标尺 + 30mm 竖标尺
param([string]$PrinterName = 'Gojise TP732')

Add-Type -AssemblyName System.Drawing

$ok = $false
try { $ok = [bool](Get-Printer -Name $PrinterName -ErrorAction Stop) } catch { $ok = $false }
if (-not $ok) { "找不到打印机：$PrinterName"; exit 1 }

$pd = [System.Drawing.Printing.PrintDocument]::new()
$pd.DocumentName = '标尺页'
$pd.PrinterSettings.PrinterName = $PrinterName
$pd.DefaultPageSettings.PaperSize = [System.Drawing.Printing.PaperSize]::new('Ruler60x40', 236, 157)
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
        $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 0.9)

        # 满宽边框（1:1 时应正好贴住纸的四边）
        $g.DrawRectangle($pen, 0.5, 0.5, 59.0, 39.0)
        $g.FillRectangle($black, 0, 0, 4, 4)
        $g.FillRectangle($black, 56, 0, 4, 4)
        $g.FillRectangle($black, 0, 36, 4, 4)
        $g.FillRectangle($black, 56, 36, 4, 4)

        $f1 = [System.Drawing.Font]::new('Microsoft YaHei', 3.2, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Millimeter)
        $f2 = [System.Drawing.Font]::new('Microsoft YaHei', 2.4, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Millimeter)

        # 50mm 横标尺：从 x=5 到 x=55
        $g.DrawLine($pen, 5, 20, 55, 20)
        for ($i = 0; $i -le 5; $i++) {
            $xx = 5 + $i * 10
            $g.DrawLine($pen, $xx, 17.5, $xx, 22.5)
            $g.DrawString([string]($i * 10), $f2, $black, [System.Drawing.RectangleF]::new([single]($xx - 1.6), 22.8, 10, 3.4))
        }
        # 30mm 竖标尺：从 y=5 到 y=35
        $g.DrawLine($pen, 52, 5, 52, 35)
        for ($i = 0; $i -le 3; $i++) {
            $yy = 5 + $i * 10
            $g.DrawLine($pen, 50.5, $yy, 53.5, $yy)
        }

        $g.DrawString('两条线分别应是 50mm 和 30mm', $f1, $black, [System.Drawing.RectangleF]::new(6, 5, 50, 5.4))
        $g.DrawString('外框应正好贴住纸的四边', $f2, $black, [System.Drawing.RectangleF]::new(6, 11, 50, 3.6))
        $g.DrawString((Get-Date -Format 'HH:mm:ss'), $f2, $black, [System.Drawing.RectangleF]::new(6, 31, 40, 3.6))

        $e.HasMorePages = $false
    })

try { $pd.Print(); '已发送标尺页（页面 60x40mm）' } catch { '打印失败：' + $_.Exception.Message }