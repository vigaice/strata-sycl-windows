# strata-sycl-windows

[English](README.md) | **简体中文**

Strata 在 Windows 上针对 Intel GPU 的推理引擎：用 MSVC / clang-cl 工具链构建的 SYCL 后端，按引擎组件格式打包，供桌面客户端加载。0.1.70 发布包含两个组件，按模型家族分工：`strata.exe` 跑 Qwen3.8-Flash-Next，`strata-inkling.exe` 跑 Inkling-2-Mini。

> **这是派生分支，不是官方发布。**
> 本仓库只包含 [Niko1221/Strata](https://github.com/Niko1221/Strata) 在提交
> `4560d03793482ef367294cfbd86a4df8d5679e72` 上的引擎子树，以及叠在其上的 Windows 移植。与上游项目
> 无隶属关系，未获上游认可，也不由上游提供支持。移植引入的问题请提到本仓库，引擎本身的问题请提到上游。

## 为什么有这个分支

上游的 SYCL 后端在 Linux 上开发和验证。同一份源码在 Windows 上需要不同的工具链（MSVC 兼容模式下的
clang-cl、动态 CRT、没有 `sysfs`），上游有两处对驱动的假设在 Windows 上会静默失效。失效的结果不是编译
报错，而是显卡挂死，所以值得逐条写明：

- B580 接受了 `--pcie-frac 0.55`，GPU 去读可分页的宿主内存，第一个 verify 窗口在第 0 层挂住，显卡空转。
- 带 `--spec` 且存在 MTP 层时，解码窗口在 CPU 供专家的情况下仍沿用 20000 次读的等待上限，CPU 池一卡顿
  就丢弃窗口。

这两处在本分支已修。其余是机械性工作：POSIX 文件调用、`sal.h` 与 `rpcndr.h` 的宏、`/MT` 与 `-fsycl`
的冲突，以及三个 Intel 编译器选项在 clang-cl 下的写法。

## 基线

| | |
| --- | --- |
| 上游 | `https://github.com/Niko1221/Strata` |
| 提交 | `4560d03793482ef367294cfbd86a4df8d5679e72` |
| 上游日期 | 2026-11-27 |
| 上游版本 | Control 0.1.70 / Terminal 0.2.23 |
| 许可 | MIT（见 `LICENSE`） |

导入引擎的那个提交是上游原样的树，紧随其后的提交是移植，因此 `git diff 4560d03..HEAD` 读出来只有
移植。仓库的第一个提交是 GitHub 建仓时自动生成的，其中留下的 LICENSE 模板已由导入提交替换。

## 仓库内容

| 路径 | 说明 |
| --- | --- |
| `engine/` | 引擎本体：全部后端、SYCL 内核、宿主运行时、测试 |
| `tools/packaging/` | 从二进制产物组装引擎组件的打包工具 |
| `scripts/` | Windows 辅助脚本：两套构建、运行时 DLL 收集、oneAPI 安装 |
| `patches/terminal-vision-crt-sse41.patch` | 影像工具所需的两处 `CMakeLists.txt` 改动。该工具位于 `terminal/`，本分支未收录 |
| `patches/control/` | 让 Control 0.1.70 启动本机自建 Inkling 引擎的客户端补丁 |
| `settings/` | 在真机上量过的启动参数，目前有 B580 一份 |

### 刻意未收录的部分

桌面客户端（`app/`）、终端（`terminal/`）、文档集（`docs/`）不在本分支内。动手构建前需要知道两点后果：

- `tools/packaging/` 从上游的 `terminal/` 里导入 `strata_control`，而本分支没有该目录。实际影响见下文
  「`strata_control` 依赖」一节。
- `engine/cmake/strata_gpu_engine.cmake` 中有少数测试 target 引用了 `terminal/tools/*`（IQ 夹具生成器、
  HIP 调优工具）。这些 target 只在对应后端与测试开启时才注册，SYCL 构建不需要它们。

## 发布包：两个引擎组件

0.1.70 的发布是一个完整包，内含两个组件。两个模型家族不共用同一个程序，所以组件也必须分开。
组件是客户端安装、签名、启动的单位；`strata-inkling` 属于 **shape 引擎**，它只放在 Strata 引擎旁边，
从不替换它。

| | Strata 引擎 | Inkling 引擎 |
| --- | --- | --- |
| 组件 id | `strata-engine` | `strata-inkling`（`shape: inkling2`） |
| 入口 | `strata.exe` | `strata-inkling.exe` |
| 同目录附带 | `strata-device.exe`、`strata-vision.exe` | 无 |
| 运行库 | SYCL、oneMKL、TBB、VC | SYCL、VC（不链 oneMKL） |
| 清单内文件数 | 26 | 19 |
| 占用空间 | 466.05 MiB | 228.74 MiB |
| 跑的模型 | Qwen3.8-Flash-Next（`qwen4exp`） | Inkling-2-Mini（`inkling2`） |

有两项界面能选的模型本包刻意不含，免得被当成漏打包：Qwen3.6-35B-A3B 需要 `qwen35moe` 家族，而上游只有
CUDA 实现（`engine/src/qwen35/` 下全是 `.cu`）；Tencent Hy4-Flash 需要 `strata-hy4` 程序，本分支不构建。
因此 `strata.exe --families` 仍只回答 `qwen4exp`，装上 Inkling 也不改变这一点。

### 目录结构

```
strata-0.1.70-windows-x86_64-sycl-complete\
├─ install.ps1
├─ README.md
├─ NOTICE
└─ components\
   ├─ engine\0.1.70-windows-x86_64-sycl\                       strata-engine
   └─ shapes\inkling2\engine\0.1.70-windows-x86_64-sycl\       strata-inkling
```

`components\` 与客户端的组件目录同构，两棵子树照原样复制即可：

```powershell
pwsh -File .\install.ps1                 # 两个都装
pwsh -File .\install.ps1 -EngineOnly     # 只装 Strata 引擎
pwsh -File .\install.ps1 -DryRun         # 只报告，不写磁盘
```

默认目标是 `%LOCALAPPDATA%\Strata\components`，用 `-ComponentsDir` 可改。装完 `strata components engines`
会列出两个引擎：

```
Engines on this computer (729 MB in total)

Qwen and other models
  0.1.70         489 MB  sycl          in use, newest

inkling2
  0.1.70         240 MB  sycl          in use, newest
```

本包不能用 `strata components install-file` 安装：那条命令要求压缩包根目录就是清单，且一次只装一个组件。
需要命令行安装时，用同一发布页上的扁平包 `strata-engine-0.1.70-windows-x86_64-sycl.zip`。

包内约 225 MiB 是同一份 SYCL 运行的重复。这是有意的：客户端只把组件自己的目录放进库搜索路径
（`engine_component.package_lib_dirs` 只认本目录与 `BUILD.json` 里不含 `..` 的 `lib_dirs`），两个组件
无法共用一份 DLL。借用 Strata 引擎 DLL 的 shape 引擎会以 `0xC0000135` 退出，且没有任何提示。

### 还要让客户端肯启动它

只装组件不够。Control 0.1.70 认定 Windows 原生包永远不会带 Inkling 引擎，即使
`strata-inkling.exe` 就在 `components\shapes\inkling2\engine\0.1.70-windows-x86_64-sycl\` 里，也会回一句

```
This model family has no engine in the native Windows Intel package.
```

启动之后还有六处不匹配：模型目录会算成 `<install>\models` 而不是数据目录，视觉文件按 0.2.22 的旧名去
网络找，安装器按 CUDA 口径排的显存方案被原样交给不支持主机 K/V 的后端。

`patches/control/apply-inkling-patches.py` 在客户端的 Python 树里把这些问题一次改完：五个文件、十三处
改动，每处都带 `STRATA_WINDOWS_PATCH` 标记。关掉客户端后运行：

```powershell
python patches\control\apply-inkling-patches.py --dry-run   # 只报告会改什么
python patches\control\apply-inkling-patches.py             # 实际应用
```

Control 升级会整体替换该目录、补丁随之丢失，升级后需重跑。机理、逐条改动表与限制见
[`patches/control/README.md`](patches/control/README.md)。

## 移植改动，分五组

以下每处改动在源码中都带 `STRATA_WINDOWS_PATCH` 标记，`git grep STRATA_WINDOWS_PATCH` 可一次列出全部
改动及其原因。

### 一、工具链：MSVC、clang-cl、icx

| 改动 | 原因 |
| --- | --- |
| `CMAKE_MSVC_RUNTIME_LIBRARY = MultiThreadedDLL` | DPC++ 不接受 `/MT` 与 `-fsycl` 同时使用 |
| `NOMINMAX`、`WIN32_LEAN_AND_MEAN`、`_CRT_SECURE_NO_WARNINGS` | `windows.h` 的 min/max 宏会破坏 `std::numeric_limits<>::min()` |
| 前端为 MSVC 时用 `/fp:precise`、`/Qmkl=sequential` | 这是 `-fp-model=precise` 与 `-qmkl=sequential` 在 clang-cl 下的写法 |
| `quant.cmake` 的 `Clang` 判断加入 `IntelLLVM` | AVX-512 目标需要 `/clang:-mavx512vnni`，而 icx 报的是 `IntelLLVM`，不是 `Clang` |
| `engine/src/inkling2/CMakeLists.txt` 的同一处判断 | 同样的原因，作用于 Inkling 引擎的 AVX-512 目标（`sk_codecs_avx512.cpp`、`dot_avx512.cpp`、`act_avx512.cpp`） |
| `s2_expert_grouped.dp.cpp` 加 `-ffp-contract=off` | 乘加分别舍入，与其他后端保持一致 |
| `strata.exe` 链接 `strata-utf8.manifest` | 在非 UTF-8 代码页下仍能输出 UTF-8 控制台文本 |
| `quant/internal.hpp` 用按位构造的 2 的幂替换 `std::ldexp` | icx 2026.1 会把静态初始化器留成运行期的 `ldexpf` 调用，链接报 `LNK2019: __imp_ldexpf` |
| `verify_kernels.dp.cpp` 中 `#undef OUT` | `sal.h` 定义了 `OUT`，与 `template <bool OUT>` 冲突 |
| `generate.cpp` 中 `#undef small` | `rpcndr.h` 定义了 `small`，与局部变量冲突 |
| `generate.cpp` 中补 `memmem` | MSVC CRT 没有该函数 |
| `open`/`pread`/`close` 映射到 `_open`/`_lseeki64`+`_read`/`_close` | `gguf_expert_source.cpp` 原文是 POSIX 写法，MSVC 也没有 `ssize_t` |
| `mkdir` 映射到 `_mkdir` | 同上，位于 `prefill.cpp` |

### 二、两处只在 Windows 出现的挂死

**PCIe 份额的守卫从未生效。** 上游在驱动名为 `xe` 时拒绝把可分页的专家内存交给 GPU，因为 xe 读它会出错。
该判断读的是 `intel_gpu_driver()`，它解析 `sysfs`，在 Windows 上是空值。于是 B580 保留了默认的 0.55 份额，
GPU 读了可分页的区域，第一个 verify 窗口在第 0 层挂住，显卡空转。

修法是问设备而不问驱动：`intel_gpu_pageable_host_faults()` 在没有驱动名时把 Battlemage 视同会出错。
Linux 行为不变。

**等待上限没有考虑 CPU 供专家的情况。** 在无 `sysfs` 的分支里，`spin_bound_for()` 只看 `long_drafts`。
因此带 MTP 层的 `--spec` 运行在 CPU 供专家时仍保持 20000 次读的上限，CPU 池一卡顿就丢弃窗口（报
`the CPU took 30 ms, longer than the GPU's wait`）。现在与 `xe` 分支一致，按
`host_waits || long_drafts` 取值。

### 三、CUDA 构建掩盖的一个缺口

`pinned.dp.cpp` 的 `sliced_pin_limit()` 通过 `cudaGetDeviceProperties()` 和 DXGI 适配器 LUID 查询 GPU 的
共享内存预算，SYCL 两者都没有。现在改用 `RAM / 2 - 8 GiB` 这一退路——CUDA 构建在查询失败时本就用它——
而不是把 CUDA 运行时调用编进 SYCL 二进制。

### 四、Windows 安装流程所需的设备枚举

`strata-device`（`engine/sycl/src/core/device_info_main.cpp`，新增）回答的是 CUDA 和 HIP 构建从未需要回答
的问题：每个 `ONEAPI_DEVICE_SELECTOR` 序号对应哪块卡、显存多大、专家池所需的 USM 能力是否具备——以 JSON
形式给出，且在加载模型之前。上游的 `device_main.cpp` 打印的是内存规划，而规划只有打开模型之后才存在。
Windows 安装流程会拒绝缺少此程序的引擎组件，所以它与 `strata.exe`、`strata-vision.exe` 同目录发布。

### 五、打包

`tools/packaging/binary_deps.py` 的 Windows 系统 DLL 白名单加入 `wintrust.dll` 与 `imagehlp.dll`。两者都是
Windows 10/11 的 System32 库，分别被随包的 `tbb12.dll` 与 `libiomp5md.dll` 导入；不加这两条，依赖检查会把
一个正确的包判为不完整，`--verify` 拒绝通过。

## 构建

所需环境：Visual Studio 2022（含 C++ 桌面开发负载）、Windows SDK、Intel oneAPI 2026.2（DPC++ 与 oneMKL）、
CMake 3.24+、Ninja。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1
```

脚本自行设置 `INCLUDE`/`LIB`/`PATH`，不调用 `setvars.bat` 或 `vcvars64.bat`。这是有意为之：两者都会通过
`reg.exe` 定位 Visual Studio，而在 `reg.exe` 被策略拦截的机器上，拼出的 `INCLUDE` 不完整，构建会在
`crtdbg.h` 上失败。手工拼路径产出的二进制相同。

常用开关：

```powershell
# 针对特定型号做 AOT，替代 JIT SPIR-V（bmg-g21：B580/B570/Pro B60；bmg-g31：Pro B70）
... -File scripts\build-sycl-windows.ps1 -Aot bmg-g21

# 固定 oneAPI 版本，并让它使用独立的构建目录
... -File scripts\build-sycl-windows.ps1 -OneApiVersion "2026.2" -BuildDir "build-sycl-2026.2"
```

默认值：`STRATA_PORTABLE=ON`、`STRATA_SYCL_PARITY=OFF`、JIT、四路并行。

### Inkling 引擎

`strata-inkling` 是第二个独立的 CMake 工程（`engine/src/inkling2`），不是 `engine/` 的 target：根工程开了
`STRATA_ENABLE_SYCL` 之后只会 `add_subdirectory(sycl)` 然后返回，`inkling2` 那棵树根本不在配置范围内。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-inkling-windows.ps1 -OneApiVersion 2026.2 -Jobs 6
```

它传下去的核心参数：

```
-S engine/src/inkling2 -G Ninja -DCMAKE_CXX_COMPILER=icx
-DSTRATA_ENABLE_SYCL=ON -DSTRATA_SYCL_NO_ONEMKL=ON
-DSTRATA_SYCL_TARGETS=spir64 -DCMAKE_BUILD_TYPE=Release
```

源码需要改一处，已并入移植：`engine/src/inkling2/CMakeLists.txt` 用 `STREQUAL "Clang"` 判断 AVX-512 文件，
而 icx 报的是 `IntelLLVM`，于是这些文件只拿到 `/arch:AVX512`，编译报 *requires target feature avx512vnni*。
移植改为 `Clang|IntelLLVM`，与 `quant.cmake` 已有的同源修正一致。Inkling 不链 oneMKL，它的包既不需要
`mkl_*.dll`，也不需要 `tbb12.dll`。

## 打包

```powershell
# 1. 把 SYCL / MKL 运行时收集到可执行文件旁（app-local 方式）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\package-runtime.ps1

# 2. 为第 1 步刚拷进 build-sycl-windows 的厂商 DLL 生成许可说明
python tools\packaging\add_notices.py build-sycl-windows `
    --oneapi "C:\Program Files (x86)\Intel\oneAPI"

# 3. 组装为引擎组件
python tools\packaging\package_engine.py --src build-sycl-windows `
    --backend sycl --version 0.1.70 --platform windows-x86_64 --arch spir64 `
    --out out\engine --include strata-device.exe --include "licenses/*" `
    --search "C:\Program Files (x86)\Intel\oneAPI\2026.2\bin"

# 4. 校验：应输出 "ok (N files, manifest sha256 ...)"
python tools\packaging\package_engine.py --verify out\engine\0.1.70-windows-x86_64-sycl
```

有四个参数不能省：`--arch spir64`（SYCL 包不给 arch 会被拒）、`--include strata-device.exe`（影像程序会
自动带入，设备程序不会）、`--include "licenses/*"`、`--search`（MKL 与 oneAPI 运行时 DLL 不在默认搜索
路径上）。

第 2 步存在的原因是：Windows 包会带 Intel oneAPI 运行时与微软 VC 运行时的 DLL。上游的
`add_notices.py` 把实际带上的那些列进 `licenses/intel-oneapi.txt` 与 `licenses/microsoft-vc-runtime.txt`；
`package_engine.py` 自己会补 VC 那一份，Intel 那份不会。不给 `--include`，这两个文件就进不了清单。

一个引擎组件必须同时具备 `strata.exe`、`strata-device.exe`、`strata-vision.exe`，缺任一个客户端都不收。

### Inkling 组件

同一个工具，多一个开关。`--shape inkling2` 会写出 shape 引擎的清单（`id strata-inkling`、
`"shape": "inkling2"`），入口定为 `strata-inkling.exe`，并去掉对 `strata-vision` 的要求——Inkling 运行器
自己读图：

```powershell
# 1. 把 SYCL 运行时收集到 strata-inkling.exe 旁
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\package-runtime.ps1 `
    -BuildDir build-inkling-windows

# 2. 生成许可说明，写进 build-inkling-windows
python tools\packaging\add_notices.py build-inkling-windows `
    --oneapi "C:\Program Files (x86)\Intel\oneAPI"

# 3. 组装为 inkling2 形状的引擎组件
python tools\packaging\package_engine.py --src build-inkling-windows `
    --backend sycl --version 0.1.70 --platform windows-x86_64 --arch spir64 `
    --shape inkling2 --build-id 4560d0379348-inkling `
    --out out\shapes\inkling2\engine --include "licenses/*" `
    --search "C:\Program Files (x86)\Intel\oneAPI\2026.2\bin"

# 4. 校验
python tools\packaging\package_engine.py --verify out\shapes\inkling2\engine\0.1.70-windows-x86_64-sycl
```

`--include "licenses/*"` 只能带上已经存在的文件：跳过第 2 步，包里就只有微软那份说明，没有 Intel 运行时的。

0.1.70 的构建产物以**一个完整包**的形式放在[发布页](https://github.com/vigaice/strata-sycl-windows/releases)，
只有需要改动时才要自己构建。该包用本机密钥签名，说明见「已知限制」。

### `strata_control` 依赖

`package_engine.py` 与 `feed_tool.py` 都导入 `strata_control`，该包位于上游的 `terminal/`，不在本分支内。
把它加入 `PYTHONPATH`：

```powershell
$env:PYTHONPATH = "C:\path\to\upstream\Strata\terminal"
```

已安装客户端的 Control 目录也带同一个包，但只有该安装的版本。版本偏旧的 Control 缺 `shape_engine`，
`package_engine.py` 会在导入阶段失败；与本分支基线同版本的上游 `terminal/` 才是匹配的。

## 实测配置

只有一台机器，列出配置是为了不让下面的数字被当成普遍结论：

| | |
| --- | --- |
| 显卡 | Intel Arc B580（Xe2 / Battlemage），WDDM |
| 系统 | Windows 11 |
| 工具链 | oneAPI 2026.2、MSVC 14.44、Ninja |
| 模型 | Qwen3.8-Flash-Next 的一个微调版（Swift 1.5），IQ3_S；Inkling-2-Mini SQ-15 |

- **0.1.70**，2026-11-28 构建并实测：`strata-device` 在 1.7 秒内列出 B580，`usm_host` 与 `usm_device`
  均为 true；`strata-vision` 编码测试图用 7–8 秒，输出与 0.1.68 构建的结果逐字节相同，说明影像链路在两版
  之间没有位移；`strata.exe` 解码 32 个 token，24.7 tok/s，草稿接受率 0.724。
- **同一张卡上的 Inkling-2-Mini SQ-15**，2026-11-29：`strata-inkling --selfcheck` 通过，
  `backend=sycl (Intel(R) Arc(TM) B580 Graphics, 11 GiB, SG16)`；模型 5.34 秒载入，3072 个专家中 1913 个
  进显存（7.07 GiB，3 个 slab），另 1159 个由主机 USM 承担；单槽预填充 76.2 tok/s、解码 16.2 tok/s。
  12 GB 显存装不下全部专家，planner 按既定规则切混合模式（主机侧 8 个 AVX2 线程），这是这种容量下的正常
  行为，不是故障。
- **0.1.68**，连续 18 轮多轮对话：峰值 RSS 48.9 GB，各轮极差 47 MB，无丢弃窗口，无
  `did not finish within` 超时。解码吞吐 17.5–42.4 tok/s，随草稿接受率（0.232–0.703）变化，不是缺陷。
  影像同图 GPU 与 CPU 的 RMS 为 4.8e-4；两张不同图片的 GPU 间 RMS 为 3.4e-2，相差 71 倍。
- 两个引擎都在 14 个环境变量、三项目录的 `PATH`（`组件目录;System32;Windows`）下可运行，即 oneAPI
  已卸载的状态。0.1.70 复测过，`strata-inkling` 同样通过。

## B580 上该怎么设参数

安装器给 12 GiB 卡的方案是 `--max-context 131072 --vram-experts-gb 6.68`，但它起不来：SYCL 上单个 slot
的 K/V 缓存必须整块驻留显存，128K 要 5.5 GiB，而 6.68 GiB 的专家占完后只剩 3.0 GiB。实测能跑、且最快的
组合是：

```
--max-context 65536 --vram-experts-gb 5.20 --ram-experts-gb 6.99 --draft off
```

3072 个专家里 1416 个进显存（5.20 GiB，2 个 slab），1656 个由主机 8 个 AVX2 线程算；K/V 2.16 GiB，
`DevAlloc` 9.86 GiB（驱动上报 11.6 GiB）。吞吐：

| 显存专家 | 预填充（1471 token） | 解码（两点拟合） |
| --- | --- | --- |
| 5.90 GiB（原方案，64K） | 76 tok/s | 12.7 tok/s |
| **5.20 GiB** | **115.9 tok/s** | **13.7 tok/s** |
| 4.60 GiB | 114 tok/s | 13.2 tok/s |

把专家往主机侧挪反而更快：预填充时主机池与 GPU 并行，而不是排在它后面；5.20 GiB 是拐点，再降不再有
收益。（上表与「实测配置」里 76.2 / 16.2 的口径不同：后者是 `--selfcheck` 的 128 prompt / 32 gen，
前者是 1471 token 的真实请求与两点拟合。）

128K 为什么不行、草稿器为什么关掉（解码 +48%，预填充 −55% 且三次测量在 27～53 之间跳）、换一张卡怎么按
显存改这个拆分，见 [`settings/b580-sq15.md`](settings/b580-sq15.md)。

## 跟进上游新版本

本分支从快照起步，不带上游历史，因此 `git subtree pull` 与 `git merge` 都没有共同祖先可用，会把整个引擎
当作新文件重放一遍。更新的方式是重放补丁，这也是每处移植改动都带 `STRATA_WINDOWS_PATCH` 标记的原因：
更新之后，靠这个标记才能把补丁认出来。

```bash
# Windows 上用 Git Bash；同样的命令在 Linux 与 macOS 上可用
git remote add upstream https://github.com/Niko1221/Strata.git
git fetch upstream

# 1. 把移植保存为相对当前基线的补丁（基线即导入引擎那个提交的 SHA）
BASELINE=4560d03793482ef367294cfbd86a4df8d5679e72
git diff $BASELINE..HEAD -- engine tools/packaging > ../port.patch
test -s ../port.patch || { echo "port.patch is empty, stop"; exit 1; }

# 2. 用新上游的树整棵替换
git worktree add ../upstream upstream/main
rm -rf engine tools/packaging
cp -r ../upstream/engine .
mkdir -p tools && cp -r ../upstream/tools/packaging tools/packaging
cp ../upstream/LICENSE ../upstream/.gitattributes .
git add -A && git commit -m "Re-import engine from upstream <new-sha>"

# 3. 重放移植，在带标记的文件里解决冲突
git apply --3way ../port.patch
git add -A && git commit -m "Replay the Windows SYCL port onto <new-sha>"
```

第 2 步会先删工作树再复制，所以第 1 步要检查补丁非空。`device_info_main.cpp` 是新增文件，会留在
`port.patch` 里，第 3 步随之恢复。

第 3 步之后要核对两处，因为上游最可能在这两处底下做了改动：

- `intel_gpu_pageable_host_faults()` 与 `spin_bound_for()` 上游可能也修了 Windows 的情况。若已修，删掉本地
  版本，不要对同一个问题留两套答案。
- `strata-device` 目标：若上游提供了可用于 Windows 的设备程序，用它替换 `device_info_main.cpp`。

## 已知限制

- **仅 Windows。** 在别处能编译只是巧合；兼容层都在 `_WIN32` 之下，但 Linux 未做任何验证。
- **未做 AOT 对照。** 曾尝试 `-Aot bmg-g21`，编译器卡住；交付配置是 JIT SPIR-V。
- **签名用的是本机密钥，不是上游密钥。** 本地构建的组件无法取得上游签名密钥，因此用本机生成的密钥签名，
  并把公钥加入客户端的信任列表（`control\strata_control\update_keys.json`）。此后客户端按已签名处理：
  `strata components engines` 显示 `signed`，`components use` 可以切换，`components install-file`
  接受该压缩包。由此有两点后续事项：Control 组件更新会替换 `update_keys.json`，需重新加入信任；别的机器
  若不信任同一把公钥，仍会拒绝此包。
- **图片对话未做端到端验证。** 只单独测了影像程序，未通过客户端发起带图对话。
- **Inkling 只在一张卡上验过**，即 B580。它的 Intel Arc「FAST」集在上游被对 Battlemage 强制关闭
  （`intel_gpu_bmg_g21/g31` 一律转 EXACT 集，起因是 FAST 在 Arc Pro B70 上丢了设备），所以 B580 跑的是
  EXACT 集：结果不缺东西，只是那 5 项可选加速没被用上。
- **Inkling 的草稿器默认不启用，是有意的。** `dflash2.safetensors` 随模型一起放。SYCL 构建只认
  `--draft on`（`--draft dspark` 找的是 `mtp.safetensors`，SQ-15 的下载里没有这个文件，只会静默地保持
  关闭）。开了之后解码从 13.7 升到 20.3 tok/s，但预填充从 116 掉到 27～53 tok/s，所以交付参数保持关闭，
  详见 [`settings/b580-sq15.md`](settings/b580-sq15.md)。
- **客户端要先打 `patches/control`** 才会启动本机自建的 Inkling 引擎；不打时模型页只回一句「原生包没有
  这个家族的引擎」。Control 升级后需重跑。
- 「实测配置」中的数字来自一台机器、两个模型，不构成基准测试。

## 许可

MIT，与上游相同。`LICENSE` 保留上游版权声明原文，另加一行本分支移植的版权，这是 MIT 对派生作品的要求；
基线提交记录在 `NOTICE`。「Strata」及上游代码版权归 Niko1221 与 Strata 贡献者所有。
