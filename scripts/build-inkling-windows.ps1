<#
.SYNOPSIS
    在 Windows 上编译 strata-inkling.exe（Inkling-2-Mini 专用引擎，Intel Arc SYCL 后端）。

.DESCRIPTION
    依赖：Intel oneAPI Toolkit 2026.1+（含 DPC++/C++）、CMake 3.24+、Ninja、
    Visual Studio C++ 桌面工具、Windows SDK。

    入口是 engine/src/inkling2 这个独立 CMake 工程（standalone：CMAKE_SOURCE_DIR
    等于该目录），不是 engine/ 根，也不是 engine/sycl。这样只构建 Inkling 所需的
    core + quant + zstd + SYCL 插件，不会把 qwen 引擎（strata.exe）一起拉进来。

    环境初始化沿用 build-sycl-windows.ps1 的做法：手动设置 INCLUDE/LIB/PATH，
    不调用 oneAPI 的 setvars.bat（它内部调 reg.exe，在受限环境会被拦截）。

    默认配置：
      - STRATA_ENABLE_SYCL=ON        启用 src/inkling2/sycl 后端插件
      - STRATA_SYCL_NO_ONEMKL=ON     零 oneMKL（原生 SG16 joint_matrix XMX）
      - STRATA_SYCL_TARGETS=spir64   只做 JIT；要 AOT 用 -SyclTargets 指定

.PARAMETER SyclTargets
    -fsycl-targets 的取值。默认 spir64（JIT，首次运行编译内核）。
    AOT 例：spir64,intel_gpu_bmg_g21  或  spir64,intel_gpu_bmg_g31。

.PARAMETER Jobs
    并行编译线程数，默认 4。

.PARAMETER OneApiRoot
    oneAPI 根目录，留空用默认安装位置。

.PARAMETER OneApiVersion
    组件版本目录名，如 2026.1 / 2026.2。指定后锁定该版本，不跟随 latest。

.PARAMETER BuildDir
    构建输出目录名（相对仓库根），默认 build-inkling-windows。

.PARAMETER Clean
    先删除构建目录再配置（换编译器版本或缓存损坏时用）。

.EXAMPLE
    pwsh -File windows-build/build-inkling-windows.ps1 -OneApiVersion 2026.2
    pwsh -File windows-build/build-inkling-windows.ps1 -SyclTargets "spir64,intel_gpu_bmg_g21"
#>
param(
    [string]$SyclTargets = "spir64",
    [int]$Jobs = 4,
    [string]$OneApiRoot = "",
    [string]$OneApiVersion = "",
    [string]$BuildDir = "build-inkling-windows",
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# 路径定义
# ---------------------------------------------------------------------------
$repoRoot = Split-Path -Parent $PSScriptRoot
$engineDir = Join-Path $repoRoot "engine"
$inkDir = Join-Path $engineDir "src\inkling2"
$buildPath = Join-Path $repoRoot $BuildDir
$oneApi = if ($OneApiRoot) { $OneApiRoot } else { Join-Path ${env:ProgramFiles(x86)} "Intel\oneAPI" }

if (-not (Test-Path -LiteralPath (Join-Path $inkDir "CMakeLists.txt"))) {
    throw "找不到 inkling2 工程：$inkDir"
}

# 解析组件版本目录：指定 -OneApiVersion 就锁定，否则 latest，再否则取最高版本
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
$mklRoot = Resolve-Component $oneApi "mkl"
$tbbRoot = Resolve-Component $oneApi "tbb"
$dnnlRoot = Resolve-Component $oneApi "dnnl"
$oclocRoot = Resolve-Component $oneApi "ocloc"
foreach ($p in @($cmpRoot, $mklRoot)) {
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { throw "缺少 oneAPI 组件目录（根：$oneApi）：$p" }
}
$icx = Join-Path $cmpRoot "bin\icx.exe"
if (-not (Test-Path -LiteralPath $icx)) { throw "找不到 icx：$icx" }

# MSVC + Windows SDK（CRT 头文件与库、rc.exe、mt.exe）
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
# SYCL 的 STL wrapper 用 #include_next 找 crtdbg.h/stdio.h，ucrt 头必须在搜索链里
$ucrtInc = Join-Path $sdkInc "ucrt"
$sharedInc = Join-Path $sdkInc "shared"

# ---------------------------------------------------------------------------
# 环境变量（等效 setvars + vcvars64，绕开 reg.exe）
# ---------------------------------------------------------------------------
$incDirs = @(
    $msvc,
    $ucrtInc,
    $sharedInc,
    (Join-Path $sdkInc "um"),
    (Join-Path $cmpRoot "include"),
    (Join-Path $mklRoot "include"),
    (Join-Path $tbbRoot "include"),
    (Join-Path $dnnlRoot "include")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
$env:INCLUDE = ($incDirs -join ';')

$libDirs = @(
    $msvcLib,
    (Join-Path $sdkLib "ucrt\x64"),
    (Join-Path $sdkLib "um\x64"),
    (Join-Path $cmpRoot "lib"),
    (Join-Path $mklRoot "lib"),
    (Join-Path $tbbRoot "lib"),
    (Join-Path $dnnlRoot "lib")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
$env:LIB = ($libDirs -join ';')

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
    (Join-Path $mklRoot "bin"),
    (Join-Path $tbbRoot "bin"),
    (Join-Path $dnnlRoot "bin"),
    $(if ($oclocRoot) { Join-Path $oclocRoot "bin" } else { $null }),
    (Join-Path $vsVer "bin\Hostx64\x64"),
    (Join-Path $sdkBase "bin\$sdkVer\x64"),
    $cmakeBin,
    $ninjaBin,
    $env:PATH
) | Where-Object { $_ } | Select-Object -Unique
$env:PATH = ($pathDirs -join ';')

$env:ONEAPI_ROOT = $oneApi
$env:CMPLR_ROOT = $cmpRoot
$env:MKLROOT = $mklRoot
$env:TBBROOT = $tbbRoot
$env:DNNLROOT = $dnnlRoot

Write-Host "icx:   $icx"
Write-Host "cmake: $cmakeExe"
Write-Host "ninja: $ninjaExe"
Write-Host "SYCL 目标: $SyclTargets"

if ($Clean -and (Test-Path -LiteralPath $buildPath)) {
    Write-Host "清理构建目录：$buildPath"
    Remove-Item -LiteralPath $buildPath -Recurse -Force -Confirm:$false
}

# ---------------------------------------------------------------------------
# CMake 配置
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[1/2] CMake 配置（standalone inkling2 + SYCL）..."
$rcExe = (Join-Path $sdkBase "bin\$sdkVer\x64\rc.exe") -replace '\\', '/'
$mtExe = (Join-Path $sdkBase "bin\$sdkVer\x64\mt.exe") -replace '\\', '/'
$cmakeArgs = @(
    "-S", "$inkDir",
    "-B", "$buildPath",
    "-G", "Ninja",
    "-DCMAKE_MAKE_PROGRAM=$ninjaExe",
    "-DCMAKE_C_COMPILER=$icx",
    "-DCMAKE_CXX_COMPILER=$icx",
    "-DCMAKE_RC_COMPILER=$rcExe",
    "-DCMAKE_MT=$mtExe",
    "-DCMAKE_BUILD_TYPE=Release",
    "-DSTRATA_ENABLE_SYCL=ON",
    "-DSTRATA_ENABLE_CUDA=OFF",
    "-DSTRATA_ENABLE_HIP=OFF",
    "-DSTRATA_SYCL_NO_ONEMKL=ON",
    "-DSTRATA_SYCL_TARGETS=$SyclTargets",
    "-DSTRATA_BUILD_TESTS=OFF",
    "-DSTRATA_PORTABLE=ON"
)
& $cmakeExe @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake 配置失败（退出码 $LASTEXITCODE）。" }

# ---------------------------------------------------------------------------
# 编译
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[2/2] 编译 strata-inkling（Jobs=$Jobs）..."
& $cmakeExe --build $buildPath --target strata-inkling --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw "编译失败（退出码 $LASTEXITCODE）。" }

$exe = Join-Path $buildPath "strata-inkling.exe"
if (-not (Test-Path -LiteralPath $exe)) { throw "编译完成但找不到产物：$exe" }

Write-Host ""
Write-Host "=== 编译完成 ==="
Write-Host ("{0}  ({1:N1} MB)" -f $exe, ((Get-Item -LiteralPath $exe).Length / 1MB))
Write-Host ""
Write-Host "=== 下一步 ==="
Write-Host "  复制运行时 DLL 后运行： .\build-inkling-windows\strata-inkling.exe --version"
