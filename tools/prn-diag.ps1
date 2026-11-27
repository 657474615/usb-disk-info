Add-Type -AssemblyName System.Drawing
$p = 'Gojise TP732'
$pd = [System.Drawing.Printing.PrintDocument]::new()
$pd.PrinterSettings.PrinterName = $p
"== 驱动注册的纸型 =="
foreach ($ps in $pd.PrinterSettings.PaperSizes) {
    "  {0}  {1} x {2} (1/100in)  = {3:N1} x {4:N1} mm" -f $ps.PaperName, $ps.Width, $ps.Height, ($ps.Width * 0.254), ($ps.Height * 0.254)
}
"== 设置自定义 61x41mm 之后 =="
$pd.DefaultPageSettings.PaperSize = [System.Drawing.Printing.PaperSize]::new('LabelCal', 240, 161)
$ds = $pd.DefaultPageSettings
"  PaperSize: Kind={0} Name={1} {2}x{3} (1/100in) = {4:N1}x{5:N1} mm" -f $ds.PaperSize.Kind, $ds.PaperSize.PaperName, $ds.PaperSize.Width, $ds.PaperSize.Height, ($ds.PaperSize.Width*0.254), ($ds.PaperSize.Height*0.254)
"  PrintableArea: {0:N1} x {1:N1} mm" -f ($ds.PrintableArea.Width*0.254), ($ds.PrintableArea.Height*0.254)
"  HardMargin: X={0:N1} Y={1:N1} mm" -f ($ds.HardMarginX*0.254), ($ds.HardMarginY*0.254)
"== 打印机信息 =="
Get-Printer -Name $p | Select-Object Name,DriverName,PortName,PrinterStatus,Default | Format-List | Out-String