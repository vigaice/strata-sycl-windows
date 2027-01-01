<#
.SYNOPSIS
    在 Windows 上编译 Mistral 5 Nano（NemoChonk-Nano-95B-A7B，strata-nemochonk）的 SYCL 引擎。

.DESCRIPTION
    源码是独立 CMake 工程 engine/src/nemochonk/sycl/ncsy（目标 ncsy，输出名 strata-nemochonk.exe）。
    环境初始化采用“手动设置 INCLUDE/LIB/PATH”的方式，不调用 oneAPI 的 setvars.bat：
    setvars.bat 内部会调用 reg.exe 探测 VS 路径，在受限环境中会被拦截。

    默认配置：
      - AOT 目标 intel_gpu_bmg_g21（Arc B580/B570）；Arc Pro B70 用 intel_gpu_bmg_g31
      - 版本号 NCSY_VERSION 写入 --version 输出

.PARAMETER Targets
    -fsycl-targets 的取值，默认 intel_gpu_bmg_g21。

.PARAMETER Version
    写入 NCSY_VERSION 的版本号，默认 0.1.100。

.PARAMETER Jobs
    并行编译线程数，默认 8。

.PARAMETER OneApiRoot
    oneAPI 根目录。留空用默认安装位置（Program Files (x86)\Intel\oneAPI）。

.PARAMETER OneApiVersion
    组件版本目录名，如 2026.2。留空沿用 latest。

.PARAMETER BuildDir
    构建输出目录名（相对仓库根），默认 build-0.1.100-nemochonk。

.EXAMPLE
    pwsh -NoProfile -File windows-build/build-nemochonk-sycl-windows.ps1
    pwsh -NoProfile -File windows-build/build-nemochonk-sycl-windows.ps1 -Targets intel_gpu_bmg_g31 -Version 0.1.100
#>
param(
    [string]$Targets = "intel_gpu_bmg_g21",
    [string]$Version = "0.1.100",
    [int]$Jobs = 8,
    [string]$OneApiRoot = "",
    [string]$OneApiVersion = "2026.2",
    [string]$BuildDir = "build-0.1.100-nemochonk"
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# 路径定义
# ---------------------------------------------------------------------------
$repoRoot = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $repoRoot "engine\src\nemochonk\sycl\ncsy"
$buildPath = Join-Path $repoRoot $BuildDir
$oneApi = if ($OneApiRoot) { $OneApiRoot } else { Join-Path ${env:ProgramFiles(x86)} "Intel\oneAPI" }

# 解析组件版本目录：指定了 -OneApiVersion 就锁定该版本；否则优先 latest，再取最高版本目录
function Resolve-Component {
    param([string]$Root, [string]$Name)
    $base = Join-Path $Root $Name
    if ($OneApiVersion) {
        $pinned = Join-Path $base $OneApiVersion
        if (Test-Path -LiteralPath $pinned) { return $pinned }
    }
    $latest = Join-Path $base "latest"
    if (Test-Path -LiteralPath $latest) { return $latest }
    if (-not (Test-Path -LiteralPath $base)) { return $null }
    $ver = Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match '^\d+\.\d+' } |
           Sort-Object { [version]($_.Name -replace '[^0-9.].*$', '') } -Descending |
           Select-Object -First 1
    if ($ver) { return $ver.FullName }
    return $null
}

$cmpRoot = Resolve-Component $oneApi "compiler"
$tbbRoot = Resolve-Component $oneApi "tbb"
$oclocRoot = Resolve-Component $oneApi "ocloc"
if (-not $cmpRoot -or -not (Test-Path -LiteralPath $cmpRoot)) { throw "缺少 oneAPI 编译器目录（根：$oneApi）：$cmpRoot" }
$icx = Join-Path $cmpRoot "bin\icx.exe"
if (-not (Test-Path -LiteralPath $icx)) { throw "找不到 icx：$icx" }

# 探测 Visual Studio MSVC 与 Windows SDK
$vsBase = "${env:ProgramFiles}\Microsoft Visual Studio\2022\Community\VC\Tools\MSVC"
$vsVer = (Get-ChildItem -LiteralPath $vsBase -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
$msvc = Join-Path $vsVer "include"
$msvcLib = Join-Path $vsVer "lib\x64"
$sdkBase = "${env:ProgramFiles(x86)}\Windows Kits\10"
$sdkVer = (Get-ChildItem -LiteralPath (Join-Path $sdkBase "Include") -Directory | Sort-Object Name -Descending | Select-Object -First 1).Name
$sdkInc = Join-Path $sdkBase "Include\$sdkVer"
$sdkLib = Join-Path $sdkBase "Lib\$sdkVer"
foreach ($p in @($msvc, $msvcLib, $sdkInc, $sdkLib)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "缺少编译依赖目录：$p" }
}
$ucrtInc = Join-Path $sdkInc "ucrt"
$sharedInc = Join-Path $sdkInc "shared"

# ---------------------------------------------------------------------------
# 设置环境变量（等效于 setvars + vcvars64，但绕开 reg.exe）
# ---------------------------------------------------------------------------
$incDirs = @(
    $msvc,
    $ucrtInc,
    $sharedInc,
    (Join-Path $sdkInc "um"),
    (Join-Path $sdkInc "winrt"),
    (Join-Path $cmpRoot "include")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
$env:INCLUDE = ($incDirs -join ';')

$libDirs = @(
    $msvcLib,
    (Join-Path $sdkLib "ucrt\x64"),
    (Join-Path $sdkLib "um\x64"),
    (Join-Path $cmpRoot "lib")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
$env:LIB = ($libDirs -join ';')

# 探测 CMake / Ninja
$cmakeCmd = Get-Command cmake -ErrorAction SilentlyContinue
if ($cmakeCmd) {
    $cmakeExe = $cmakeCmd.Source
} else {
    $winget = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Kitware.CMake_*\cmake-*\bin\cmake.exe" -File -Recurse -ErrorAction SilentlyContinue |
              Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $winget) { throw "找不到 cmake，请确认已安装。" }
    $cmakeExe = $winget.FullName
}
$cmakeBin = Split-Path -Parent $cmakeExe
$ninjaCmd = Get-Command ninja -ErrorAction SilentlyContinue
if ($ninjaCmd) {
    $ninjaExe = $ninjaCmd.Source
} else {
    $pyScripts = Join-Path $env:LOCALAPPDATA "Programs\Python\Python314\Scripts"
    $ninjaCandidate = Join-Path $pyScripts "ninja.exe"
    if (-not (Test-Path -LiteralPath $ninjaCandidate)) { throw "找不到 ninja，请确认已安装。" }
    $ninjaExe = $ninjaCandidate
}
$ninjaBin = Split-Path -Parent $ninjaExe

$pathDirs = @(
    (Join-Path $cmpRoot "bin"),
    ($tbbRoot ? (Join-Path $tbbRoot "bin") : $null),
    ($oclocRoot ? (Join-Path $oclocRoot "bin") : $null),
    (Join-Path $vsVer "bin\Hostx64\x64"),
    (Join-Path $sdkBase "bin\$sdkVer\x64"),
    $cmakeBin,
    $ninjaBin,
    $env:PATH
) | Where-Object { $_ } | Select-Object -Unique
$env:PATH = ($pathDirs -join ';')

$env:ONEAPI_ROOT = $oneApi
$env:CMPLR_ROOT = $cmpRoot

Write-Host "icx: $icx"
Write-Host "compiler = $cmpRoot"
Write-Host "MSVC: $vsVer"
Write-Host "Windows SDK: $sdkVer"
Write-Host "ocloc: $oclocRoot"
Write-Host "源码: $srcDir"

# ---------------------------------------------------------------------------
# CMake 配置与编译
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[1/2] CMake 配置（Targets=$Targets，Version=$Version）..."
$cmakeArgs = @(
    "-S", "$srcDir",
    "-B", "$buildPath",
    "-G", "Ninja",
    "-DCMAKE_MAKE_PROGRAM=$ninjaExe",
    "-DCMAKE_C_COMPILER=$icx",
    "-DCMAKE_CXX_COMPILER=$icx",
    "-DCMAKE_BUILD_TYPE=Release",
    "-DNCSY_TARGETS=$Targets",
    "-DNCSY_VERSION=$Version"
)
& $cmakeExe @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake 配置失败（退出码 $LASTEXITCODE）。" }

Write-Host ""
Write-Host "[2/2] 编译 strata-nemochonk（Jobs=$Jobs）..."
& $cmakeExe --build $buildPath --target ncsy --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw "编译失败（退出码 $LASTEXITCODE）。" }

Write-Host ""
Write-Host "=== 编译完成 ==="
Get-ChildItem -LiteralPath $buildPath -Filter "strata-nemochonk*.exe" | ForEach-Object {
    Write-Host ("{0}  ({1:N1} MB)" -f $_.FullName, ($_.Length / 1MB))
}
