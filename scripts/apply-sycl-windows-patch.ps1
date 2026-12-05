<#
.SYNOPSIS
    为 Strata 官方最新引擎的 SYCL 工程打入 Windows 原生构建补丁。

.DESCRIPTION
    参考 NeneNyann/Strata-intel-sycl-windows 的 Windows 适配，把 CMake 层面的 MSVC /
    IntelLLVM(clang-cl) 编译选项打进官方 engine/sycl/CMakeLists.txt。脚本幂等：
    已打过的补丁会跳过；检测到官方文件结构不符会明确报错并停止。

    补丁清单：
      1) STRATA_PORTABLE + MSVC -> CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL
      2) -fp-model=precise -> MSVC 前端用 /fp:precise
      3) s2_expert_grouped.dp.cpp -> MSVC 前端用 /clang:-ffp-contract=off
      4) -qmkl=sequential -> MSVC 前端用 /Qmkl=sequential
      5) strata 目标 -> MSVC 下附加 UTF-8 manifest（中文路径/输出）

.PARAMETER EngineDir
    官方 engine 目录，默认取本脚本上一级目录的 engine。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File apply-sycl-windows-patch.ps1
#>
param(
    [string]$EngineDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "engine")
)

# ---------------------------------------------------------------------------
# 前置检查
# ---------------------------------------------------------------------------
$ErrorActionPreference = 'Stop'
$cmakeFile = Join-Path $EngineDir "sycl\CMakeLists.txt"
$manifest = Join-Path $EngineDir "cmake\strata-utf8.manifest"

if (-not (Test-Path -LiteralPath $cmakeFile)) {
    throw "找不到官方 SYCL 工程文件：$cmakeFile"
}
if (-not (Test-Path -LiteralPath $manifest)) {
    throw "找不到 UTF-8 manifest：$manifest"
}

# 读取原始内容（保留 CRLF），用 .NET API 避免 PowerShell 管道改写换行符
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$content = [System.IO.File]::ReadAllText($cmakeFile, $utf8NoBom)
# 统一换行符为 LF 后再匹配（here-string 为 LF；原文件可能是 CRLF），写回时再还原。
$content = $content.Replace("`r`n", "`n")
$origContent = $content

# ---------------------------------------------------------------------------
# 补丁函数：精确字符串替换，带唯一性与幂等检查。
# 所有 here-string 均为单引号形式，CMAKE 变量里的 $ 全部按字面量处理。
# ---------------------------------------------------------------------------
function Apply-Patch {
    param(
        [string]$Name,
        [string]$Old,
        [string]$New,
        [string]$Check
    )
    if ($content.Contains($Check)) {
        Write-Host "[跳过] $Name —— 已应用"
        return
    }
    $count = ([regex]::Matches($content, [regex]::Escape($Old))).Count
    if ($count -ne 1) {
        throw "[失败] $Name —— 期望唯一匹配，实际匹配 $count 处。官方文件结构可能已变化。"
    }
    $script:content = $script:content.Replace($Old, $New)
    Write-Host "[应用] $Name"
}

# ---------------------------------------------------------------------------
# 1) MSVC 运行时库：DPC++ 拒绝 /MT 与 -fsycl 同用，Release 包自带动态 CRT
# ---------------------------------------------------------------------------
$old1 = @'
set(STRATA_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/..)
'@
$new1 = @'
set(STRATA_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/..)
# STRATA_WINDOWS_PATCH: DPC++ rejects /MT with -fsycl; bundle the dynamic CRT.
if(STRATA_PORTABLE AND MSVC)
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")
endif()
# STRATA_WINDOWS_PATCH: suppress the windows.h min/max macros that break std::numeric_limits<>::min().
if(MSVC)
  add_compile_definitions(NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
endif()
'@
Apply-Patch -Name "1) MSVC 运行时库 + NOMINMAX" -Old $old1 -New $new1 -Check 'STRATA_WINDOWS_PATCH: suppress the windows.h'

# ---------------------------------------------------------------------------
# 2) 浮点精度：clang-cl 前端忽略 -fp-model=precise，改用 /fp:precise
# ---------------------------------------------------------------------------
$old2 = @'
add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:${_sycl_flags}>" -fp-model=precise -Wno-unused-parameter
                    -Wno-unused-variable -Wno-deprecated-declarations)
'@
$new2 = @'
# STRATA_WINDOWS_PATCH: /fp:precise is the clang-cl spelling of -fp-model=precise.
set(_fp_precise -fp-model=precise)
if(CMAKE_CXX_COMPILER_ID STREQUAL "IntelLLVM" AND CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
  set(_fp_precise /fp:precise)
endif()
add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:${_sycl_flags}>" ${_fp_precise} -Wno-unused-parameter
                    -Wno-unused-variable -Wno-deprecated-declarations)
'@
Apply-Patch -Name "2) /fp:precise 适配" -Old $old2 -New $new2 -Check 'STRATA_WINDOWS_PATCH: /fp:precise'

# ---------------------------------------------------------------------------
# 3) 分组专家内核：clang-cl 下用 /clang:-ffp-contract=off 保持乘加舍入分离
# ---------------------------------------------------------------------------
$old3 = @'
add_library(strata_kernels STATIC ${_kernels})
'@
$new3 = @'
add_library(strata_kernels STATIC ${_kernels})
# STRATA_WINDOWS_PATCH: keep multiply/add rounding separate for grouped experts on clang-cl.
if(CMAKE_CXX_COMPILER_ID STREQUAL "IntelLLVM" AND CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
  set_source_files_properties(${CMAKE_CURRENT_SOURCE_DIR}/src/kernels/cuda/s2_expert_grouped.dp.cpp
    PROPERTIES COMPILE_OPTIONS "/clang:-ffp-contract=off")
endif()
'@
Apply-Patch -Name "3) ffp-contract=off 适配" -Old $old3 -New $new3 -Check 'STRATA_WINDOWS_PATCH: keep multiply/add'

# ---------------------------------------------------------------------------
# 4) oneMKL 顺序模式：clang-cl 前端用 /Qmkl=sequential
# ---------------------------------------------------------------------------
$old4 = @'
target_compile_options(strata_prefill PUBLIC -qmkl=sequential)
target_link_options(strata_prefill PUBLIC -qmkl=sequential)
'@
$new4 = @'
# STRATA_WINDOWS_PATCH: /Qmkl=sequential is the clang-cl spelling of -qmkl=sequential.
set(_mkl_sequential -qmkl=sequential)
if(CMAKE_CXX_COMPILER_ID STREQUAL "IntelLLVM" AND CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
  set(_mkl_sequential /Qmkl=sequential)
endif()
target_compile_options(strata_prefill PUBLIC ${_mkl_sequential})
target_link_options(strata_prefill PUBLIC ${_mkl_sequential})
'@
Apply-Patch -Name "4) /Qmkl=sequential 适配" -Old $old4 -New $new4 -Check 'STRATA_WINDOWS_PATCH: /Qmkl=sequential'

# ---------------------------------------------------------------------------
# 5) UTF-8 manifest：Windows 下让 exe 以 UTF-8 代码页启动
# ---------------------------------------------------------------------------
$old5 = @'
add_executable(strata ${_main})
'@
$new5 = @'
add_executable(strata ${_main})
if(MSVC)
  target_sources(strata PRIVATE ${STRATA_ROOT}/cmake/strata-utf8.manifest)
endif()
'@
Apply-Patch -Name "5) UTF-8 manifest" -Old $old5 -New $new5 -Check 'target_sources(strata PRIVATE ${STRATA_ROOT}/cmake/strata-utf8.manifest)'

# ---------------------------------------------------------------------------
# 写入 CMakeLists.txt（仅当有变化时，保留原编码与 CRLF）
# ---------------------------------------------------------------------------
if ($content -ne $origContent) {
    $crlf = $content.Replace("`n", "`r`n")
    [System.IO.File]::WriteAllText($cmakeFile, $crlf, $utf8NoBom)
    Write-Host ""
    Write-Host "补丁已写入：$cmakeFile"
} else {
    Write-Host ""
    Write-Host "SYCL CMakeLists.txt 无需改动。"
}

# ---------------------------------------------------------------------------
# 6) quant.cmake：IntelLLVM(clang-cl) 也需 /clang:-mavx512vnni
#    官方原判断只匹配 CMAKE_CXX_COMPILER_ID STREQUAL "Clang"，icx 的 ID 是
#    IntelLLVM，导致 dot_avx512.cpp / sk_codecs_avx512.cpp 缺 VNNI 选项编译失败。
# ---------------------------------------------------------------------------
$quantFile = Join-Path $EngineDir "cmake\backends\quant.cmake"
if (-not (Test-Path -LiteralPath $quantFile)) {
    throw "找不到 quant.cmake：$quantFile"
}
$qContent = [System.IO.File]::ReadAllText($quantFile, $utf8NoBom).Replace("`r`n", "`n")
$qOrig = $qContent
$old6 = 'if(CMAKE_CXX_COMPILER_ID STREQUAL "Clang")'
$new6 = 'if(CMAKE_CXX_COMPILER_ID MATCHES "Clang|IntelLLVM")  # STRATA_WINDOWS_PATCH'
$qCount = ([regex]::Matches($qContent, [regex]::Escape($old6))).Count
if ($qContent.Contains('STRATA_WINDOWS_PATCH')) {
    Write-Host "[跳过] 6) quant.cmake IntelLLVM 匹配 —— 已应用"
} elseif ($qCount -eq 2) {
    $qContent = $qContent.Replace($old6, $new6)
    Write-Host "[应用] 6) quant.cmake IntelLLVM 匹配（2 处）"
} else {
    throw "[失败] 6) quant.cmake —— 期望 2 处匹配，实际 $qCount 处。"
}
if ($qContent -ne $qOrig) {
    [System.IO.File]::WriteAllText($quantFile, $qContent.Replace("`n", "`r`n"), $utf8NoBom)
    Write-Host "补丁已写入：$quantFile"
}
