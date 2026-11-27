# 直接向打印机发送 RAW 指令（绕开 GDI 驱动渲染），用于测试 TSPL 兼容性
param(
    [string]$PrinterName = 'Gojise TP732',
    [string]$CmdFile = ''
)

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class RawPrn {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
    public struct DOCINFOA {
        [MarshalAs(UnmanagedType.LPStr)] public string pDocName;
        [MarshalAs(UnmanagedType.LPStr)] public string pOutputFile;
        [MarshalAs(UnmanagedType.LPStr)] public string pDataType;
    }
    [DllImport("winspool.drv", SetLastError=true, CharSet=CharSet.Ansi)]
    public static extern bool OpenPrinter(string szPrinter, out IntPtr hPrinter, IntPtr pd);
    [DllImport("winspool.drv", SetLastError=true)]
    public static extern bool ClosePrinter(IntPtr hPrinter);
    [DllImport("winspool.drv", SetLastError=true, CharSet=CharSet.Ansi)]
    public static extern bool StartDocPrinter(IntPtr hPrinter, int level, ref DOCINFOA di);
    [DllImport("winspool.drv", SetLastError=true)]
    public static extern bool EndDocPrinter(IntPtr hPrinter);
    [DllImport("winspool.drv", SetLastError=true)]
    public static extern bool StartPagePrinter(IntPtr hPrinter);
    [DllImport("winspool.drv", SetLastError=true)]
    public static extern bool EndPagePrinter(IntPtr hPrinter);
    [DllImport("winspool.drv", SetLastError=true)]
    public static extern bool WritePrinter(IntPtr hPrinter, byte[] pBytes, int dwCount, out int dwWritten);
}
"@

if (-not $CmdFile) { $CmdFile = Join-Path $PSScriptRoot 'tspl-test.txt' }
if (-not (Test-Path $CmdFile)) { "找不到指令文件：$CmdFile"; exit 1 }

$bytes = [IO.File]::ReadAllBytes($CmdFile)
"发送 $($bytes.Length) 字节到 [$PrinterName]"

$h = [IntPtr]::Zero
if (-not [RawPrn]::OpenPrinter($PrinterName, [ref]$h, [IntPtr]::Zero)) {
    "打开打印机失败，错误码 $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    exit 1
}

$di = New-Object RawPrn+DOCINFOA
$di.pDocName = 'TSPL Test'
$di.pDataType = 'RAW'
$di.pOutputFile = $null

$ok = $false
try {
    if ([RawPrn]::StartDocPrinter($h, 1, [ref]$di)) {
        [void][RawPrn]::StartPagePrinter($h)
        $written = 0
        $ok = [RawPrn]::WritePrinter($h, $bytes, $bytes.Length, [ref]$written)
        [void][RawPrn]::EndPagePrinter($h)
        [void][RawPrn]::EndDocPrinter($h)
        if ($ok) { "已发送，写入 $written 字节" } else { "WritePrinter 失败，错误码 $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    } else {
        "StartDocPrinter 失败，错误码 $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
} finally {
    [void][RawPrn]::ClosePrinter($h)
}
