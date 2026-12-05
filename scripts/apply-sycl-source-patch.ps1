<#
.SYNOPSIS
    为 Strata 官方最新 SYCL 引擎打入 Windows 源码适配补丁。

.DESCRIPTION
    参考 NeneNyann/Strata-intel-sycl-windows 的做法，修复官方源码在 Windows 下
    才会暴露的问题（相关分支在 Linux 构建中从不参与编译，官方因此从未发现）。

    补丁清单：
      1) pinned.dp.cpp 的 sliced_pin_limit()：SYCL 下无 CUDA 运行时，改用 RAM 回退实现。
      2) verify_kernels.dp.cpp：模板参数 OUT 与 Windows SAL 宏 OUT 冲突，编译前 #undef。

    脚本幂等：已打补丁则跳过；每项首次修改前备份为 .orig。

.PARAMETER EngineDir
    官方 engine 目录，默认取本脚本上一级目录的 engine。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File apply-sycl-source-patch.ps1
#>
param(
    [string]$EngineDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "engine")
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-Source([string]$path) {
    return [System.IO.File]::ReadAllText($path, $utf8NoBom).Replace("`r`n", "`n")
}
function Write-Source([string]$path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text.Replace("`n", "`r`n"), $utf8NoBom)
}
function Backup-Once([string]$path) {
    $b = "$path.orig"
    if (-not (Test-Path -LiteralPath $b)) { Copy-Item -LiteralPath $path -Destination $b -Force }
}

# ---------------------------------------------------------------------------
# 1) pinned.dp.cpp: sliced_pin_limit() 的 CUDA API -> RAM 回退
# ---------------------------------------------------------------------------
$file1 = Join-Path $EngineDir "sycl\src\core\pinned.dp.cpp"
if (-not (Test-Path -LiteralPath $file1)) { throw "找不到源文件：$file1" }
$c1 = Read-Source $file1

if ($c1.Contains('STRATA_WINDOWS_PATCH')) {
    Write-Host "[跳过] 1) pinned.dp.cpp 源码补丁 —— 已应用"
} else {
    Backup-Once $file1
    $old1 = @'
bool sliced_pin_limit(uint64_t& limit, std::string& why) {
    constexpr uint64_t GiB = 1ull << 30;
    char buf[256];
    int dev = 0;
    cudaDeviceProp p{};
    uint64_t budget = 0, usage = 0;
    std::string err = "no CUDA device properties";
    if (cudaGetDevice(&dev) == cudaSuccess && cudaGetDeviceProperties(&p, dev) == cudaSuccess &&
        strata::platform::gpu_shared_memory_budget(p.luid, budget, usage, err)) {
        limit = budget > usage + 4 * GiB ? budget - usage - 4 * GiB : 0;
        std::snprintf(buf, sizeof buf, "the GPU's shared-memory budget %.1f GiB - %.1f GiB in use - 4 GiB",
                      (double) budget / GiB, (double) usage / GiB);
        why = buf;
        return true;
    }
    (void) cudaGetLastError();
    const uint64_t ram = strata::platform::total_physical_memory();
    if (ram == 0) return false;
    limit = ram / 2 > 8 * GiB ? ram / 2 - 8 * GiB : 0;
    std::snprintf(buf, sizeof buf, "%s: RAM/2 - 8 GiB of %.1f GiB", err.c_str(), (double) ram / GiB);
    why = buf;
    return true;
}
'@
    $new1 = @'
bool sliced_pin_limit(uint64_t& limit, std::string& why) {
    constexpr uint64_t GiB = 1ull << 30;
    char buf[256];
    // STRATA_WINDOWS_PATCH: SYCL has no CUDA runtime or portable DXGI adapter LUID query.
    // Use the same RAM/2 fallback the CUDA build uses when the budget query fails.
    const std::string err = "SYCL adapter LUID unavailable";
    const uint64_t ram = strata::platform::total_physical_memory();
    if (ram == 0) return false;
    limit = ram / 2 > 8 * GiB ? ram / 2 - 8 * GiB : 0;
    std::snprintf(buf, sizeof buf, "%s: RAM/2 - 8 GiB of %.1f GiB", err.c_str(), (double) ram / GiB);
    why = buf;
    return true;
}
'@
    $n = ([regex]::Matches($c1, [regex]::Escape($old1))).Count
    if ($n -ne 1) { throw "[失败] 1) pinned.dp.cpp —— 期望唯一匹配，实际 $n 处。" }
    Write-Source $file1 $c1.Replace($old1, $new1)
    Write-Host "[应用] 1) pinned.dp.cpp sliced_pin_limit() -> RAM 回退实现"
}

# ---------------------------------------------------------------------------
# 2) verify_kernels.dp.cpp: 模板参数 OUT 与 Windows SAL 宏 OUT 冲突
#    Windows 头文件 (sal.h) 定义 #define OUT ...，会把模板参数名 OUT 展开成空，
#    导致 `if (!OUT)` 变成 `if (!)` 报 expected expression。编译前 undef 即可。
# ---------------------------------------------------------------------------
$file2 = Join-Path $EngineDir "sycl\src\kernels\cuda\verify_kernels.dp.cpp"
if (-not (Test-Path -LiteralPath $file2)) { throw "找不到源文件：$file2" }
$c2 = Read-Source $file2

if ($c2.Contains('STRATA_WINDOWS_PATCH: undef OUT')) {
    Write-Host "[跳过] 2) verify_kernels.dp.cpp OUT 宏补丁 —— 已应用"
} else {
    Backup-Once $file2
    $anchor = "#include <vector>" + "`n"
    $insert = @'
#include <vector>

// STRATA_WINDOWS_PATCH: undef OUT — Windows sal.h defines OUT as a SAL macro, which
// collides with the `template <bool OUT>` parameter in this file (S26 kernels).
#ifdef _WIN32
#ifdef OUT
#undef OUT
#endif
#endif
'@
    $n2 = ([regex]::Matches($c2, [regex]::Escape($anchor))).Count
    if ($n2 -ne 1) { throw "[失败] 2) verify_kernels.dp.cpp —— #include <vector> 锚点期望唯一，实际 $n2 处。" }
    Write-Source $file2 $c2.Replace($anchor, $insert + "`n")
    Write-Host "[应用] 2) verify_kernels.dp.cpp —— #undef OUT（避开 SAL 宏冲突）"
}

# ---------------------------------------------------------------------------
# 3) gguf_expert_source.cpp: POSIX 文件 API -> Windows CRT 兼容层
#    官方最新版用 ::open/::close/::pread/unistd.h，Windows 下不可用。
#    用 strata_open/close/pread 包装，Windows 走 _open/_close/_lseeki64+_read。
# ---------------------------------------------------------------------------
$file3 = Join-Path $EngineDir "sycl\src\core\gguf_expert_source.cpp"
if (-not (Test-Path -LiteralPath $file3)) { throw "找不到源文件：$file3" }
$c3 = Read-Source $file3

if ($c3.Contains('STRATA_WINDOWS_PATCH:') -or $c3.Contains('STRATA_WINDOWS_PATCH')) {
    Write-Host "[跳过] 3) gguf_expert_source.cpp POSIX 兼容层 —— 已应用"
} else {
    Backup-Once $file3
    $old3a = @'
#include <fcntl.h>
#include <unistd.h>
'@
    $new3a = @'
#include <fcntl.h>
// STRATA_WINDOWS_PATCH: POSIX file shim for Windows CRT.
#ifdef _WIN32
#include <io.h>
#include <windows.h>
typedef SSIZE_T ssize_t;   // MSVC CRT has no POSIX ssize_t
static inline int strata_open(const char* p) { return _open(p, _O_RDONLY | _O_BINARY); }
static inline int strata_close(int fd) { return _close(fd); }
static inline ssize_t strata_pread(int fd, void* buf, size_t n, int64_t off) {
    if (_lseeki64(fd, off, SEEK_SET) == -1) return -1;
    return _read(fd, buf, (unsigned int) n);
}
#else
#include <unistd.h>
static inline int strata_open(const char* p) { return ::open(p, O_RDONLY | O_CLOEXEC); }
static inline int strata_close(int fd) { return ::close(fd); }
static inline ssize_t strata_pread(int fd, void* buf, size_t n, int64_t off) {
    return ::pread(fd, buf, n, (off_t) off);
}
#endif
'@
    $replacements3 = @(
        @{ Old = $old3a; New = $new3a },
        @{ Old = 'for (int fd : fds_) if (fd >= 0) ::close(fd);'; New = 'for (int fd : fds_) if (fd >= 0) strata_close(fd);' },
        @{ Old = 'const int fd = ::open(name.c_str(), O_RDONLY | O_CLOEXEC);'; New = 'const int fd = strata_open(name.c_str());' },
        @{ Old = 'const ssize_t n = ::pread(fd, buf.data() + at[r] + done, (size_t) (per[r] - done), (off_t) (src + done));';
           New = 'const ssize_t n = strata_pread(fd, buf.data() + at[r] + done, (size_t) (per[r] - done), (int64_t) (src + done));' },
        @{ Old = 'const ssize_t n = ::pread(fd, dst + at[r] + done, (size_t) (per[r] - done), (off_t) (src + done));';
           New = 'const ssize_t n = strata_pread(fd, dst + at[r] + done, (size_t) (per[r] - done), (int64_t) (src + done));' }
    )
    $ok = $true
    foreach ($r in $replacements3) {
        $n = ([regex]::Matches($c3, [regex]::Escape($r.Old))).Count
        if ($n -lt 1) { $ok = $false; Write-Warning "[失败] 3) gguf_expert_source.cpp 未找到锚点：$($r.Old.Substring(0, [Math]::Min(40, $r.Old.Length)))" }
        $c3 = $c3.Replace($r.Old, $r.New)
    }
    if (-not $ok) { throw "[失败] 3) gguf_expert_source.cpp 有锚点缺失，补丁未完整应用。" }
    Write-Source $file3 $c3
    Write-Host "[应用] 3) gguf_expert_source.cpp —— POSIX 文件 API 兼容层"
}

# ---------------------------------------------------------------------------
# 4) prefill.cpp: POSIX mkdir(path, mode) -> Windows _mkdir(path)
# ---------------------------------------------------------------------------
$file4 = Join-Path $EngineDir "sycl\src\prefill\prefill.cpp"
if (-not (Test-Path -LiteralPath $file4)) { throw "找不到源文件：$file4" }
$c4 = Read-Source $file4

if ($c4.Contains('STRATA_WINDOWS_PATCH: POSIX mkdir')) {
    Write-Host "[跳过] 4) prefill.cpp mkdir 补丁 —— 已应用"
} else {
    Backup-Once $file4
    $old4a = @'
#include <sys/stat.h>
#include <tuple>
'@
    $new4a = @'
#ifdef _WIN32
// STRATA_WINDOWS_PATCH: POSIX mkdir() -> MSVC _mkdir() (single-argument form).
#include <direct.h>
#define mkdir(path, mode) _mkdir(path)
#else
#include <sys/stat.h>
#endif
#include <tuple>
'@
    $n4 = ([regex]::Matches($c4, [regex]::Escape($old4a))).Count
    if ($n4 -ne 1) { throw "[失败] 4) prefill.cpp —— sys/stat.h 锚点期望唯一，实际 $n4 处。" }
    Write-Source $file4 $c4.Replace($old4a, $new4a)
    Write-Host "[应用] 4) prefill.cpp —— POSIX mkdir -> _mkdir"
}

# ---------------------------------------------------------------------------
# 5) generate.cpp: Windows 头兼容（#undef small + memmem 实现）
#    - rpcndr.h 定义宏 small=char，与局部变量 small 冲突
#    - GNU memmem() 不在 MSVC CRT 中
# ---------------------------------------------------------------------------
$file5 = Join-Path $EngineDir "sycl\src\program\generate.cpp"
if (-not (Test-Path -LiteralPath $file5)) { throw "找不到源文件：$file5" }
$c5 = Read-Source $file5

if ($c5.Contains('STRATA_WINDOWS_PATCH: Windows CRT/SDK compatibility shims')) {
    Write-Host "[跳过] 5) generate.cpp 兼容补丁 —— 已应用"
} else {
    Backup-Once $file5
    $ok5 = $true
    # 5a) 顶部：memmem 实现 + 早期 undef
    $old5a = @'
#include "private_mtp_demand.hpp"
#define DPCT_COMPAT_RT_VERSION 12080
'@
    $new5a = @'
// STRATA_WINDOWS_PATCH: Windows CRT/SDK compatibility shims.
#ifdef _WIN32
#include <cstring>
// rpcndr.h defines `small` as a macro, colliding with local variables named small.
#ifdef small
#undef small
#endif
// GNU memmem() is not in the MSVC CRT; provide an equivalent using memcmp.
static inline const void* strata_memmem(const void* hay, size_t hn, const void* needle, size_t nn) {
    if (nn == 0) return hay;
    if (nn > hn) return nullptr;
    const unsigned char* h = static_cast<const unsigned char*>(hay);
    const unsigned char* n = static_cast<const unsigned char*>(needle);
    for (size_t i = 0; i + nn <= hn; ++i)
        if (h[i] == n[0] && std::memcmp(h + i, n, nn) == 0) return h + i;
    return nullptr;
}
#define memmem(h, hn, n, nn) strata_memmem((h), (hn), (n), (nn))
#endif
#include "private_mtp_demand.hpp"
#define DPCT_COMPAT_RT_VERSION 12080
'@
    $n5a = ([regex]::Matches($c5, [regex]::Escape($old5a))).Count
    if ($n5a -ne 1) { $ok5 = $false; Write-Warning "[失败] 5a) generate.cpp 锚点实际 $n5a 处。" } else { $c5 = $c5.Replace($old5a, $new5a) }
    # 5b) windows.h 之后再次 undef（rpcndr.h 在 include windows.h 时才定义 small）
    $old5b = @'
#include "strata/platform/commit.hpp"   // #5742: commit_available / commit_growth (after windows.h)
#else
'@
    $new5b = @'
#include "strata/platform/commit.hpp"   // #5742: commit_available / commit_growth (after windows.h)
// STRATA_WINDOWS_PATCH: rpcndr.h (pulled in by windows.h) defines `small` as a macro;
// undef here AFTER all includes so the local variable `small` below compiles.
#ifdef small
#undef small
#endif
#else
'@
    $n5b = ([regex]::Matches($c5, [regex]::Escape($old5b))).Count
    if ($n5b -ne 1) { $ok5 = $false; Write-Warning "[失败] 5b) generate.cpp 锚点实际 $n5b 处。" } else { $c5 = $c5.Replace($old5b, $new5b) }
    if (-not $ok5) { throw "[失败] 5) generate.cpp 有锚点缺失。" }
    Write-Source $file5 $c5
    Write-Host "[应用] 5) generate.cpp —— #undef small (×2) + memmem shim"
}
