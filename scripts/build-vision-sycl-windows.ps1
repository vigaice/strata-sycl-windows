<#
.SYNOPSIS
    在 Windows 上编译 strata-vision-sycl.exe（图像读取器，Intel Arc SYCL 后端）。

.DESCRIPTION
    入口是 terminal/tools/vision 独立 CMake 工程：只编图像塔侧的读取逻辑，不含 Qwen 文本引擎。
    CMakeLists 里 OUTPUT_NAME 为 strata-vision-sycl，打包进组件时改名 strata-vision.exe。

    环境初始化与 build-sycl-windows.ps1 相同：手动设置 INCLUDE/LIB/PATH，
    不调用 oneAPI 的 setvars.bat（其内部调 reg.exe，受限环境会被拦截）。

    默认配置：
      - STRATA_VISION_SYCL=ON   图像塔跑在 Intel GPU 上（oneMKL）
      - STRATA_PORTABLE=ON      AVX2 基线、静态 MSVC 运行库，可在其他 PC 上运行

.PARAMETER Jobs
    并行编译线程数，默认 4。

.PARAMETER OneApiRoot
    oneAPI 根目录，留空用默认安装位置。

.PARAMETER OneApiVersion
    组件版本目录名（如 2026.2）。指定后锁定该版本，不跟随 latest。

.PARAMETER BuildDir
    构建输出目录名（相对仓库根），默认 build-vision-sycl-0.1.74。

.PARAMETER Clean
    先删除构建目录再配置（换编译器版本或缓存损坏时用）。

.EXAMPLE
    pwsh -File windows-build/build-vision-sycl-windows.ps1 -OneApiVersion 2026.2 -Jobs 6
#>
param(
    [int]$Jobs = 4,
    [string]$OneApiRoot = "",
    [string]$OneApiVersion = "",
    [string]$BuildDir = "build-vision-sycl-0.1.74",
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# 路径定义
# ---------------------------------------------------------------------------
$repoRoot = Split-Path -Parent $PSScriptRoot
$engineDir = Join-Path $repoRoot "engine"
$visionDir = Join-Path $repoRoot "terminal\tools\vision"
$buildPath = Join-Path $repoRoot $BuildDir
$oneApi = if ($OneApiRoot) { $OneApiRoot } else { Join-Path ${env:ProgramFiles(x86)} "Intel\oneAPI" }

if (-not (Test-Path -LiteralPath (Join-Path $visionDir "CMakeLists.txt"))) {
    throw "找不到图像读取器工程：$visionDir"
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
Write-Host "读取器工程: $visionDir"

if ($Clean -and (Test-Path -LiteralPath $buildPath)) {
    Write-Host "清理构建目录：$buildPath"
    Remove-Item -LiteralPath $buildPath -Recurse -Force -Confirm:$false
}

# ---------------------------------------------------------------------------
# CMake 配置
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[1/2] CMake 配置（standalone vision + SYCL）..."
$rcExe = (Join-Path $sdkBase "bin\$sdkVer\x64\rc.exe") -replace '\\', '/'
$mtExe = (Join-Path $sdkBase "bin\$sdkVer\x64\mt.exe") -replace '\\', '/'
$cmakeArgs = @(
    "-S", "$visionDir",
    "-B", "$buildPath",
    "-G", "Ninja",
    "-DCMAKE_MAKE_PROGRAM=$ninjaExe",
    "-DCMAKE_C_COMPILER=$icx",
    "-DCMAKE_CXX_COMPILER=$icx",
    "-DCMAKE_RC_COMPILER=$rcExe",
    "-DCMAKE_MT=$mtExe",
    "-DCMAKE_BUILD_TYPE=Release",
    "-DSTRATA_VISION_SYCL=ON",
    "-DSTRATA_VISION_CUDA=OFF",
    "-DSTRATA_VISION_HIP=OFF",
    "-DSTRATA_VISION_METAL=OFF",
    "-DGGML_NATIVE=OFF",
    "-DSTRATA_PORTABLE=ON",
    "-DSTRATA_BUILD_TESTS=OFF"
)
& $cmakeExe @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake 配置失败（退出码 $LASTEXITCODE）。" }

# ---------------------------------------------------------------------------
# 编译
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[2/2] 编译 strata-vision-sycl（Jobs=$Jobs）..."
& $cmakeExe --build $buildPath --target strata-vision --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw "编译失败（退出码 $LASTEXITCODE）。" }

$exe = Join-Path $buildPath "bin\strata-vision-sycl.exe"
if (-not (Test-Path -LiteralPath $exe)) { throw "编译完成但找不到产物：$exe" }

Write-Host ""
Write-Host "=== 编译完成 ==="
Write-Host ("{0}  ({1:N1} MB)" -f $exe, ((Get-Item -LiteralPath $exe).Length / 1MB))
Write-Host ""
Write-Host "=== 下一步 ==="
Write-Host "  打包进组件时改名 strata-vision.exe（package_engine.py 的 --src 里放这个名字）。"
