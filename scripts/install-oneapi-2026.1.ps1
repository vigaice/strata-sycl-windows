<#
.SYNOPSIS
    单独安装 Intel oneAPI Toolkit 2026.1（编译 Strata SYCL 引擎的对照版本）。

.DESCRIPTION
    背景：官方 0.1.57 的 Windows SYCL 包（BUILD.json）是用 oneAPI 2026.1 编出来的，
    在同一台 B580 机器上能正常推理；用 2026.2 编出来的 0.1.68 在 decode 首个
    verify window 卡死。因此需要并存一份 2026.1，用于对照编译。

    要点：
      * 装到独立根目录（默认 D:\Intel\oneAPI-2026.1），不改动现有 2026.2 的默认安装，
        两者的 compiler\latest 互不影响。
      * 静默安装、跳过 Visual Studio 集成（编译只用命令行 icx）。
      * 安装器必须管理员权限；脚本自动提权（UAC 需要人工点“是”）。
      * 全过程写入日志文件，安装器自身的 stdout/stderr 也落盘，便于定位“秒退”原因。

.PARAMETER Installer
    离线安装包路径。默认取 _setup 下的 2026.1.0.191 包。

.PARAMETER InstallDir
    安装根目录。默认 D:\Intel\oneAPI-2026.1。

.PARAMETER Log
    日志文件路径。默认 D:\Desktop\strata\_setup\install-2026.1.log。

.PARAMETER NoElevate
    内部参数：已是管理员时由提权后的子进程带上，避免重复提权。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File install-oneapi-2026.1.ps1
#>
param(
    [string]$Installer = "D:\Desktop\strata\_setup\intel-oneapi-toolkit-2026.1.0.191_offline.exe",
    [string]$InstallDir = "D:\Intel\oneAPI-2026.1",
    [string]$Log = "D:\Desktop\strata\_setup\install-2026.1.log",
    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'

# 统一输出：同时写屏幕与日志文件（提权后父进程看不到子进程屏幕，只能靠日志）
function Say {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    try { Add-Content -LiteralPath $Log -Value $Message -Encoding UTF8 } catch { }
}

# 日志目录兜底
$logDir = Split-Path -Parent $Log
if ($logDir -and -not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }

# ---------------------------------------------------------------------------
# 权限自检：非管理员则提权重启（带 -NoElevate，防止递归提权）
# ---------------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    if (Test-Path -LiteralPath $Log) { Remove-Item -LiteralPath $Log -Force }
    Say "当前非管理员权限，正在请求 UAC 提权（请在弹出的窗口点“是”）..." 'Yellow'
    $self = $MyInvocation.MyCommand.Path
    $argList = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$self`"",
        '-Installer', "`"$Installer`"",
        '-InstallDir', "`"$InstallDir`"",
        '-Log', "`"$Log`"",
        '-NoElevate'
    )
    try {
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru
        Say ("已提权启动子进程 PID " + $child.Id)
        $child.WaitForExit()
        Say ("提权子进程退出码：" + $child.ExitCode) 'Yellow'
    } catch {
        Say ("提权失败或被取消：" + $_.Exception.Message) 'Red'
        Say "请手动操作：右键“以管理员身份运行” $Installer ，安装目录填 $InstallDir" 'Red'
        exit 1
    }
    Write-Host ""
    Write-Host "=== 安装日志（提权进程写入）===" -ForegroundColor Cyan
    if (Test-Path -LiteralPath $Log) { Get-Content -LiteralPath $Log } else { Write-Host '(无日志，说明提权进程未启动)' -ForegroundColor Red }
    exit
}

# ---------------------------------------------------------------------------
# 以下是管理员分支
# ---------------------------------------------------------------------------
Say "=== Intel oneAPI Toolkit 2026.1 并存安装 ===" 'Cyan'
Say ("时间：" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Say "安装包：$Installer"
Say "安装目录：$InstallDir"

if (-not (Test-Path -LiteralPath $Installer)) { Say "找不到安装包：$Installer" 'Red'; exit 1 }

# 装机前状态快照，用于判断安装器究竟做了事没有
$pkgCache = 'C:\ProgramData\Intel\Package Cache'
Say ("安装前 Package Cache 条目数：" + (@(Get-ChildItem -LiteralPath $pkgCache -ErrorAction SilentlyContinue).Count))
Say ("安装前目标目录存在：" + (Test-Path -LiteralPath $InstallDir))

# ---------------------------------------------------------------------------
# 静默安装
#   注意：--install-dir 不加额外引号。Start-Process 的 ArgumentList 已是字符串数组，
#   再加引号会把引号当字面量传给安装器，导致参数解析失败后静默退出（曾踩过）。
# ---------------------------------------------------------------------------
Say ""
Say "[1/1] 静默安装（default 组件集），约 10-25 分钟..." 'Cyan'
$outLog = "$Log.installer.out"
$errLog = "$Log.installer.err"
$installArgs = @(
    '-s'
    '-a'
    '--silent'
    '--eula', 'accept'
    '--components', 'default'
    '--install-dir', $InstallDir
    '-p=NEED_VS2022_INTEGRATION=0'
)

$sw = [Diagnostics.Stopwatch]::StartNew()
$proc = Start-Process -FilePath $Installer -ArgumentList $installArgs -Wait -PassThru `
                      -RedirectStandardOutput $outLog -RedirectStandardError $errLog -NoNewWindow
$sw.Stop()
Say ("安装器退出码：" + $proc.ExitCode + "，耗时 " + [math]::Round($sw.Elapsed.TotalMinutes, 1) + " 分钟")

Say ""
Say "--- 安装器 stdout（末尾 40 行）---"
if (Test-Path -LiteralPath $outLog) { Get-Content -LiteralPath $outLog -Tail 40 | ForEach-Object { Say $_ } } else { Say '(空)' }
Say "--- 安装器 stderr（末尾 40 行）---"
if (Test-Path -LiteralPath $errLog) { Get-Content -LiteralPath $errLog -Tail 40 | ForEach-Object { Say $_ } } else { Say '(空)' }

Say ""
Say ("安装后 Package Cache 条目数：" + (@(Get-ChildItem -LiteralPath $pkgCache -ErrorAction SilentlyContinue).Count))
Say ("安装后目标目录存在：" + (Test-Path -LiteralPath $InstallDir))

# ---------------------------------------------------------------------------
# 校验
# ---------------------------------------------------------------------------
Say ""
Say "[校验] 查找 icx..." 'Cyan'
$icx = Join-Path $InstallDir "compiler\latest\bin\icx.exe"
if (-not (Test-Path -LiteralPath $icx)) {
    $ver = Get-ChildItem -LiteralPath (Join-Path $InstallDir "compiler") -Directory -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match '^\d+\.\d+' } | Sort-Object Name -Descending | Select-Object -First 1
    if ($ver) { $icx = Join-Path $ver.FullName "bin\icx.exe" }
}
if (Test-Path -LiteralPath $icx) {
    Say "icx 就位：$icx" 'Green'
    (& $icx --version 2>&1 | Select-Object -First 3) | ForEach-Object { Say $_ }
    Say ""
    Say "下一步：用 2026.1 编译（新构建目录，互不干扰）" 'Green'
    Say "  .\build-sycl-windows.ps1 -OneApiRoot `"$InstallDir`" -BuildDir `"build-sycl-2026.1`""
} else {
    Say "未找到 icx，安装未完成：$InstallDir" 'Red'
    exit 1
}
