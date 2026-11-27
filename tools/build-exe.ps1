# 构建 移动硬盘信息.exe（ps2exe 单文件打包 + 自动提权 + 内嵌 smartctl）
# 用法：pwsh -File tools\build-exe.ps1
param(
    [string]$OutputFile = (Join-Path ([Environment]::GetFolderPath('Desktop')) '移动硬盘信息.exe'),
    [string]$IconFile
)
$ErrorActionPreference = 'Stop'
Import-Module ps2exe

$src  = Split-Path -Parent (Split-Path -Parent $PSCommandPath)   # tools 目录的上一级 = 程序根目录
$core = Get-Content -LiteralPath (Join-Path $src 'UsbDiskCore.ps1') -Raw
$main = Get-Content -LiteralPath (Join-Path $src 'UsbDiskMonitor.ps1') -Raw

# 1) smartctl 查找：优先使用 exe 自解压目录（%LOCALAPPDATA%\UsbDiskInfo\tools\bin）
$core = $core.Replace('$cands = @(', "`$cands = @(`r`n        (Join-Path `$env:LOCALAPPDATA 'UsbDiskInfo\tools\bin\smartctl.exe'),")

# 2) 脚本根目录：exe 版的 $PSScriptRoot 不可靠，统一换成 $script:BaseDir
$core = $core.Replace('$PSScriptRoot', '$script:BaseDir')

# 3) 以 dot-source 行为界，把 core 内联进主脚本
$lines = $main -split "\r?\n"
$idx = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match 'UsbDiskCore\.ps1') { $idx = $i; break } }
if ($idx -lt 0) { throw '未能在 UsbDiskMonitor.ps1 中找到 UsbDiskCore.ps1 的加载行' }
$head = ($lines[0..($idx - 1)]) -join "`r`n"
$tail = ($lines[($idx + 1)..($lines.Count - 1)]) -join "`r`n"

$baseDirBlock = @'
# ---- 运行目录（exe 版）----
$script:BaseDir = $PSScriptRoot
try {
    $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($exePath) { $script:BaseDir = Split-Path -Parent $exePath }
} catch { }
if (-not $script:BaseDir) { $script:BaseDir = $PWD.Path }
'@

$catchBlock = @'

} catch {
    $logDir = Join-Path $env:TEMP 'usbdisk-exe'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $msg = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + "`r`n" + $_.Exception.ToString() + "`r`n" + $_.ScriptStackTrace
    Add-Content -LiteralPath (Join-Path $logDir 'error.log') -Value $msg -Encoding UTF8
}
'@

$combined = $head + "`r`n`r`n" + $baseDirBlock + "`r`n" + $core + "`r`n`r`ntry {`r`n" + $tail + "`r`n" + $catchBlock

# 4) 落盘并做语法校验
$work = Join-Path $env:TEMP 'usbdisk-exe'
if (-not (Test-Path $work)) { New-Item -ItemType Directory -Path $work -Force | Out-Null }
$combinedPath = Join-Path $work 'UsbDiskInfo.exe.ps1'
[IO.File]::WriteAllText($combinedPath, $combined, (New-Object System.Text.UTF8Encoding($true)))

$errs = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($combinedPath, [ref]$null, [ref]$errs)
if ($errs.Count -gt 0) {
    $errs | Select-Object -First 5 | ForEach-Object { "语法错误: $($_.Extent.StartLineNumber): $($_.Message)" }
    throw '合成脚本存在语法错误，已中止'
}

# 5) 编译
$embed = @{ '%LOCALAPPDATA%\UsbDiskInfo\tools\bin\smartctl.exe' = (Join-Path $src 'tools\bin\smartctl.exe') }
$params = @{
    inputFile        = $combinedPath
    outputFile       = $OutputFile
    embedFiles       = $embed
    requireAdmin     = $true
    noConsole        = $true
    STA              = $true
    winFormsDPIAware = $true
    x64              = $true
    title            = '移动硬盘信息'
    description      = '移动硬盘信息读取与 60×40 标签打印工具'
    company          = 'yangc'
    product          = 'UsbDiskInfo'
    version          = '1.0.0.0'
}
if ($IconFile -and (Test-Path -LiteralPath $IconFile)) { $params.iconFile = $IconFile }
Invoke-ps2exe @params | Out-Null

if (-not (Test-Path -LiteralPath $OutputFile)) { throw '编译失败：未生成 exe' }
$f = Get-Item -LiteralPath $OutputFile
"已生成：$($f.FullName)"
"大小：$([math]::Round($f.Length / 1MB, 2)) MB"
