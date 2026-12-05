# ============================================================================
# 把已构建好的 exe 与运行时 DLL 打成标准引擎组件包（schema 2）
#
# 设计要点（为什么这么做）：
#   1) 不签名。package_engine.py 的清单 signature 固定为 null，客户端
#      verify_signature() 对未签名包返回 "unsigned" 并正常加载；
#      一旦带上本机不信任的密钥签名，客户端会直接拒绝：
#      "the signature was made by a key this PC does not trust"。
#   2) 不加 "local": true。engine_component.py 里 local 包不会被自动选中，
#      必须手动 strata components use；普通包才会按版本自动成为候选。
#   3) 目录名由 package_engine.py 生成为 <version>-<platform>-<backend>，
#      不能手工加前缀，否则和客户端/文档的约定不一致。
#
# 用法：
#   # 主引擎（flash_next 几何）
#   pwsh -File windows-build\package-engine-0174.ps1 `
#       -Src build-sycl-0.1.74 -Out "$env:LOCALAPPDATA\Strata\components\engine"
#
#   # Qwen4 形状引擎（q4_lite 几何，独立组件 strata-q4-lite）
#   pwsh -File windows-build\package-engine-0174.ps1 `
#       -Src build-sycl-q4lite-0.1.74 -Shape q4_lite `
#       -Out "$env:LOCALAPPDATA\Strata\components\shapes\q4_lite\engine"
# ============================================================================
param(
    # 构建目录：里面有 strata.exe、strata-device.exe、strata-vision.exe（或 strata-vision-sycl.exe）
    [Parameter(Mandatory)][string]$Src,
    # 目标 engine 目录（组件根，脚本会把版本包放进去）
    [Parameter(Mandatory)][string]$Out,
    [string]$Version = "0.1.74",
    # AOT 目标：B580 = bmg-g21，B770 = bmg-g31
    [string]$Arch = "bmg-g21",
    [string]$Backend = "sycl",
    [string]$Platform = "windows-x86_64",
    # 形状引擎的几何名（留空 = 主引擎 flash_next）
    [string]$Shape = "",
    [string]$OneApiVersion = "2026.2",
    # 构建里 vision 产物名不是 strata-vision.exe 时，用这个参数指向它
    [string]$VisionExe = ""
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$srcDir = if ([System.IO.Path]::IsPathRooted($Src)) { $Src } else { Join-Path $repoRoot $Src }
if (-not (Test-Path -LiteralPath $srcDir)) { throw "找不到构建目录：$srcDir" }

# ---- 1) 校验三个程序齐备 ------------------------------------------------
$engineExe = Join-Path $srcDir "strata.exe"
if (-not (Test-Path -LiteralPath $engineExe)) { throw "构建目录里没有 strata.exe：$srcDir" }

# 图像读取器：CMakeLists 的 OUTPUT_NAME 是 strata-vision-sycl，包里必须叫 strata-vision.exe
$visionSrc = if ($VisionExe) { $VisionExe } else {
    @(
        (Join-Path $srcDir "strata-vision.exe"),
        (Join-Path $srcDir "bin\strata-vision-sycl.exe"),
        (Join-Path $srcDir "bin\strata-vision.exe")
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $visionSrc) { throw "找不到图像读取器（strata-vision.exe / bin\strata-vision-sycl.exe）：$srcDir" }

$deviceExe = Join-Path $srcDir "strata-device.exe"
$hasDevice = Test-Path -LiteralPath $deviceExe

# ---- 2) 组 stage ---------------------------------------------------------
$stage = Join-Path $repoRoot "_stage\$Version-$Shape"
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -Confirm:$false }
New-Item -ItemType Directory -Path $stage -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stage "licenses") -Force | Out-Null

Copy-Item -LiteralPath $engineExe -Destination (Join-Path $stage "strata.exe") -Force
if ($hasDevice) { Copy-Item -LiteralPath $deviceExe -Destination (Join-Path $stage "strata-device.exe") -Force }
Copy-Item -LiteralPath $visionSrc -Destination (Join-Path $stage "strata-vision.exe") -Force

# 运行时按名字加载、不进导入表的 DLL：UR 适配器 / sycl-jit / umf / hwloc 必须显式放进包，
# 否则 package_engine.py 只看导入表会漏掉，运行时表现为 sycl-ls 只剩 opencl 或直接启动失败。
$runtimeDlls = @(
    "sycl-jit.dll", "umf.dll", "ur_adapter_level_zero.dll", "ur_adapter_level_zero_v2.dll",
    "ur_loader_shared.dll", "libhwloc-15.dll", "libiomp5md.dll"
)
foreach ($d in $runtimeDlls) {
    $from = Join-Path $srcDir $d
    if (-not (Test-Path -LiteralPath $from)) { $from = $null }
    if (-not $from) {
        $oaBin = Join-Path ${env:ProgramFiles(x86)} "Intel\oneAPI\$OneApiVersion\bin"
        $cand = Join-Path $oaBin $d
        if (Test-Path -LiteralPath $cand) { $from = $cand }
    }
    if ($from) { Copy-Item -LiteralPath $from -Destination (Join-Path $stage $d) -Force }
    else { Write-Host "  [警告] 找不到运行时 DLL：$d" }
}

$license = Join-Path $repoRoot "LICENSE"
if (Test-Path -LiteralPath $license) {
    Copy-Item -LiteralPath $license -Destination (Join-Path $stage "licenses\LICENSE-strata.txt") -Force
}

# BUILD.json：记录几何 / AOT 目标 / 读取器形态，供人排查（不参与签名，我们是未签名包）
$buildRecord = [ordered]@{
    source       = "windows-build/package-engine-0174.ps1"
    backend      = $Backend
    platform     = $Platform
    version      = $Version
    geometry     = if ($Shape) { $Shape } else { "flash_next" }
    archs        = @($Arch)
    cpu_isa      = "avx2"
    vision       = "gpu"
    compiler     = $OneApiVersion
    signed       = $false
}
if ($Shape) { $buildRecord.shape = $Shape }
$buildRecord | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $stage "BUILD.json") -Encoding utf8

Write-Host "stage: $stage"
Write-Host ("  strata.exe        {0:N1} MB" -f ((Get-Item -LiteralPath (Join-Path $stage "strata.exe")).Length / 1MB))
Write-Host ("  strata-vision.exe {0:N1} MB（来自 {1}）" -f ((Get-Item -LiteralPath (Join-Path $stage "strata-vision.exe")).Length / 1MB), (Split-Path -Leaf $visionSrc))
if ($hasDevice) { Write-Host ("  strata-device.exe {0:N1} MB" -f ((Get-Item -LiteralPath (Join-Path $stage "strata-device.exe")).Length / 1MB)) }

# ---- 3) 搜索目录：oneAPI 聚合 bin + VC 运行库 ----------------------------
$oneApi = Join-Path ${env:ProgramFiles(x86)} "Intel\oneAPI"
$search = @()
foreach ($cand in @(
    (Join-Path $oneApi "$OneApiVersion\bin"),
    (Join-Path $oneApi "compiler\$OneApiVersion\bin"),
    (Join-Path $oneApi "mkl\$OneApiVersion\bin"),
    (Join-Path $oneApi "tcm\1.6\bin")
)) {
    if (Test-Path -LiteralPath $cand) { $search += @("--search", $cand) }
}
$vcBase = "${env:ProgramFiles}\Microsoft Visual Studio\2022\Community\VC\Redist\MSVC"
if (Test-Path -LiteralPath $vcBase) {
    $vcDir = Get-ChildItem -LiteralPath $vcBase -Directory | Sort-Object Name -Descending |
             ForEach-Object { Join-Path $_.FullName "x64\Microsoft.VC143.CRT" } |
             Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($vcDir) { $search += @("--search", $vcDir) }
}
if ($search.Count -eq 0) { throw "找不到 oneAPI 运行时目录（版本 $OneApiVersion）" }

# ---- 4) 调 package_engine.py -------------------------------------------
$buildId = "unknown"
try {
    $head = (& git -C $repoRoot rev-parse --short=12 HEAD 2>$null)
    if ($head) { $buildId = "$head-sycl$OneApiVersion" }
} catch { }

$py = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $py) { throw "找不到 python" }

# 变量名不取 $args：那是 PowerShell 的自动变量，会与脚本参数数组冲突（表现为退出码 9009）
$pkArgs = @(
    (Join-Path $repoRoot "tools\packaging\package_engine.py"),
    "--src", $stage,
    "--backend", $Backend,
    "--platform", $Platform,
    "--arch", $Arch,
    "--version", $Version,
    "--out", $Out,
    "--build-id", $buildId,
    "--entrypoint", "strata.exe",
    "--include", "licenses/*"
)
# strata-device.exe 不在 package_engine.py 的顶层白名单里，必须显式收录，客户端要求包内三个程序齐备
if ($hasDevice) { $pkArgs += @("--include", "strata-device.exe") }
if ($Shape) { $pkArgs += @("--shape", $Shape) }
$pkArgs += $search

Write-Host ""
Write-Host "打包：$Version / $Backend / $Arch$(if($Shape){" / shape=$Shape"})"
& $py @pkArgs
if ($LASTEXITCODE -ne 0) { throw "打包失败（退出码 $LASTEXITCODE）。" }

# ---- 5) 自检：清单全量校验 + 导入库覆盖 ---------------------------------
$folder = Get-ChildItem -LiteralPath $Out -Directory |
          Where-Object { $_.Name -like "$Version-$Platform-$Backend*" } |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $folder) { throw "打包完成但在 $Out 下找不到版本目录" }

Write-Host ""
Write-Host "自检：$($folder.Name)"
& $py (Join-Path $repoRoot "tools\packaging\package_engine.py") --verify $folder.FullName
if ($LASTEXITCODE -ne 0) { throw "清单校验失败。" }
& $py (Join-Path $repoRoot "tools\packaging\binary_deps.py") $folder.FullName
if ($LASTEXITCODE -ne 0) { throw "导入库检查失败。" }

# 确认未签名（客户端要求：未签名可加载，签名但不受信任会被拒）
$manifest = Get-Content -LiteralPath (Join-Path $folder.FullName "engine-component.json") -Raw | ConvertFrom-Json
if ($manifest.signature) { throw "打包结果带了签名（key $($manifest.signature.key_id)），客户端可能拒绝；应从 package_engine.py 输出直接使用，不要再签。" }
Write-Host "签名：null（未签名，客户端按 unsigned 加载）"

Write-Host ""
Write-Host "=== 完成 ==="
Write-Host ("  组件：{0}" -f $manifest.id)
Write-Host ("  路径：{0}" -f $folder.FullName)
Write-Host ("  文件：{0} 个" -f $manifest.files.Count)
