# strata-sycl-windows

[English](README.md) | **简体中文**

Strata 在 Windows 上针对 Intel GPU 的推理引擎：用 MSVC / clang-cl 工具链构建的 SYCL 后端，按引擎组件格式打包，供桌面客户端加载。0.1.83 发布重编了供 Qwen4 使用的 `q4_lite` 组件（`strata.exe`），加入预填充内存与流式拷贝优化；0.1.74 发布里的默认几何引擎与 `strata-inkling.exe` 仍然有效，本次未重编。

> **这是派生分支，不是官方发布。**
> 本仓库只包含 [Niko1221/Strata](https://github.com/Niko1221/Strata) 在提交
> `4f07a6b1821d`（engine 0.1.83 / app 0.2.33、Control 0.1.83）上的引擎子树，以及叠在其上的 Windows 移植
> 和 q4_lite 预填充改动。与上游项目无隶属关系，未获上游认可，也不由上游提供支持。移植引入的问题请提到
> 本仓库，引擎本身的问题请提到上游。

## 为什么有这个分支

上游的 SYCL 后端在 Linux 上开发和验证。同一份源码在 Windows 上需要不同的工具链（MSVC 兼容模式下的
clang-cl、动态 CRT、没有 `sysfs`），上游有两处对驱动的假设在 Windows 上会静默失效。失效的结果不是编译
错误，而是显卡挂死，因此有必要明确记录：

- B580 接受了 `--pcie-frac 0.55`，GPU 读取可分页主机内存，第一个验证窗口在第 0 层挂死，而显卡处于空闲状态。
- 带 `--spec` 且存在 MTP 草稿层时，CPU 正在提供专家计算，解码窗口却保持 20000 次读取的主机等待上限；CPU 线程池一停顿，窗口就被丢弃。

这两处均已在本分支修复。其余属于机械性适配：`/MT` 与 `-fsycl` 冲突、Intel 编译器开关的 clang-cl 写法、
针对 icx 链接 `ldexpf` 失败的静态表绕行，以及 UTF-8 清单。上游已吸收 POSIX I/O 兼容层、
`memmem`、`IntelLLVM` 判断和大部分 SSE4.1 处理，重放的移植为 7 个文件共 11 处修改。

除移植外，本分支还包含下文「0.1.83 发布」所述的 q4_lite 预填充内存与自动分块改动
（`engine/sycl/src/prefill`、`engine/include/strata/prefill`、`engine/sycl/src/program/generate.cpp` 共 3 个文件）。

## 基线

| | |
| --- | --- |
| 上游 | `https://github.com/Niko1221/Strata` |
| 提交 | `4f07a6b1821d` |
| 上游版本 | Control 0.2.33 / Engine 0.1.83 |
| 工具链 | Intel oneAPI 2026.2、MSVC 14.44、Ninja |
| 许可证 | MIT（见 `LICENSE`） |

每个新上游版本先以未修改的引擎树导入，再以一个提交重放带标记的 Windows 移植。所有移植改动都带
`STRATA_WINDOWS_PATCH` 标记，`git grep STRATA_WINDOWS_PATCH` 可列出全部改动及其源码内说明。

## 仓库内容

| 路径 | |
| --- | --- |
| `engine/` | 引擎：全部后端、SYCL 内核、主机运行时、测试 |
| `tools/packaging/` | 从编译产物生成引擎组件的打包工具 |
| `scripts/` | Windows 构建脚本：SYCL、Inkling、图像、AOT 与打包 |
| `patches/terminal-vision-crt-sse41.patch` | 图像程序所需的 `CMakeLists.txt` 修改 |
| `patches/control/` | 让客户端接受本地构建 Inkling 引擎的补丁 |
| `settings/` | 实测可用的启动配置，含 Qwen4 / B580 方案 |

桌面客户端（`app/`）、终端（`terminal/`）和文档集（`docs/`）不在本分支内。`tools/packaging/` 会导入
上游 `terminal/` 中的 `strata_control`，打包时需把该目录加入 `PYTHONPATH`（已安装客户端的 Control 目录也带此包）。

## 0.1.83 发布：供 Qwen4 的 q4_lite 引擎

| | q4_lite（0.1.83） | 默认引擎与 Inkling（仍为 0.1.74） |
| --- | --- | --- |
| 组件 id | `strata-q4-lite`（`shape: q4_lite`） | `strata-engine`、`strata-inkling` |
| 入口 | `strata.exe` | `strata.exe`、`strata-inkling.exe` |
| 附带程序 | `strata-device.exe`、`strata-vision.exe` | 见 0.1.74 发布 |
| 编译目标 | `bmg-g21` AOT | `bmg-g21` AOT / `spir64` JIT |
| 清单文件数 | 37 | 37 / 29 |
| 目录大小 | 566.91 MiB | 526.13 / 232.70 MiB |
| 签名 | 无 | 无 |
| 压缩包 | `strata-q4-lite-0.1.83-windows-x86_64-sycl.zip`（191.8 MB） | `*-0.1.74-*` 资产 |

把 zip 解压到 `%LOCALAPPDATA%\Strata\components` 即可（包内已含
`components\shapes\q4_lite\engine\0.1.83-windows-x86_64-sycl\` 路径）。清单未签名，未签名组件无需
信任步骤即可加载。`q4_lite` 是构建时通过 `-Geometry q4_lite` 选择的几何，启用 `STRATA_KV_FP8` 与
`STRATA_WITH_LOOP`，是 Qwen4 所需的引擎，与默认引擎并存，不相互替换。

### 0.1.83 源码改动

Windows 移植之上改了 3 个文件（`engine/sycl/src/prefill/prefill.cpp`、
`engine/include/strata/prefill/prefill.hpp`、`engine/sycl/src/program/generate.cpp`，+119/-38）：

- **领入缓冲复用**：`m.emb` 与 `m.gated` 放到 attention/MoE 共享 region 的起始处，不再借缓存槽位；
  每块省 `T*(D+N)*4` 字节，即每 token 40 KiB，19K 块约省 200 个缓存槽。
- **PLE 复用**：`m.ple_emb` 行与 PLE block scratch 共用同一 region（行在前），再省 `T*N*4` 字节
  （每 token 8 KiB）。
- **自动分块扫描**：`Prefill::ring_floor_slots(chunk, cap)` 只按 `ring_slots()` 实际占用的环槽位计价
  （stream-all 关闭时为 STAGE，显式 `STRATA_PREFILL_RING` 时按覆盖值）；`generate.cpp` 的
  `plan_lend` 与 `pf_parts` 两处扫描都改用它。q4_lite 包在 96 槽 stream-all 环下能选到 20480 token
  的块，而 0.1.74 只能停在 16384/8 槽。

Qwen4 方案推荐环境（见 `settings/qwen4-b580-q6kxl-512k.json`）：
`STRATA_PREFILL_STREAM_ALL=1`、`STRATA_PREFILL_RING=96`、`STRATA_PREFILL_STREAM_MIN=8192`、
`STRATA_PREFILL_LEND_PCT=94`、`STRATA_SELECT_XMX=1`、`STRATA_PRIVATE_MTP_Q8_SOA=0`，配
`--prefill auto:32768`。

## Qwen4-35B-A3B 在 Arc B580 上的实测配置

单机实测，以避免这些数字被当作普遍结论：

| | |
| --- | --- |
| CPU | i7-10700K（8 核 16 线程，AVX2，无 VNNI），DDR4-2400 双通道，64 GiB |
| GPU | Intel Arc B580，11.597 GiB 显存（BMG-G21） |
| 模型 | Qwen4-35B-A3B **UD-IQ4_XS**（`q4_lite` 几何，int8 KV） |
| 引擎 | 0.1.74 `bmg-g21` AOT，MTP 草稿层取自分片 1 的 `blk.40` |

客户端在 SYCL 后端上拒绝 Qwen4（`Qwen4-35B-A3B is not offered on Intel Arc cards in this release`），
其下载器也只认三种量化，因此本方案通过 OpenAI 兼容服务手动启动，使用 `component:strata-q4-lite`。
可直接修改的模板见 [`settings/qwen4-b580-iq4xs.json`](settings/qwen4-b580-iq4xs.json)，路径需替换为
自己的模型目录。MTP 草稿层从已下载的分片 1（`blk.40.*`，Q5_K native）提取，不需要额外下载。

最终参数及其依据：

| 参数 | 取值 | 依据 |
| --- | --- | --- |
| `STRATA_UNBUFFERED_LOAD` | `1` | 18.6 GiB GGUF 驻留 OS 文件缓存，叠加 16.25 GiB 锁定竞技场，挤掉 WDDM 显存预算：仅 5.29 GiB 可用 / 3013 专家缓存槽位。改为无缓冲读取后稳定在 6.69 GiB / 约 3890 槽位，装载多花约 2 秒。 |
| `--prefill` | `auto:16384` | 由 4096 调大，摊薄每块固定开销：19k 提示 917 → 1330 tok/s；96k 达 1453。提示不足一块时无变化。 |
| `--spec` / `--spec-min-p` | `3` / `0.3` | MTP 窗口填满（草稿 202 → 260），解码 64 → 68 tok/s；`--spec 5` 反而下降。 |
| `--lookup-chain` | `2` | MTP 草稿后接提示查找链，收益小但稳定，无副作用。 |
| `--kv` / `--kv-resident` | `int8` / `16384` | KV 本来就有 88–99% 命中显存；加大驻留与 `--kv-grow` 都无收益。 |
| `--vram-reserve-mib` | `512` | 更低会报 `VRAM LOW: requests may stall`。 |
| `--max-context` | `172032` | KV 是流式的，缩小上下文并不能省出有意义的显存。 |
| `--mtp` | 本地 `mtp-rt` | 每个验证窗口 2.33 个 token，产出 1.99 个 token。 |

以下参数均实测否决：`--stream-experts`（解码 −22%~−30%，PCIe 5.8 GB/s 供不上专家）、
`--pool-workers 15`（−30%，SMT 兄弟线程互抢带宽）、`--mtp-q4 all`、`--kv k8v4`、
`--max-context 131072`、`--kv-resident 40960`、`--prefill 2048`、`--vram-reserve-mib 256/384/448`、
`STRATA_HOST_CORE=15`、`STRATA_VERIFY_PIPE`、`STRATA_MTP_PRIORITY`、`STRATA_PF_XMX`、
`STRATA_PREFILL_MMQ=0`。去掉 `--vision` 没有变化，因为读图器是独立进程。

### 实测结果

| 场景 | 调整前 | 调整后 |
| --- | --- | --- |
| 专家缓存 | 3013 槽位 / 5.29 GiB / 命中 84% | **3875–3893 槽位 / 6.65 GiB / 命中 92%** |
| 2.4k 提示预填充 | 447 | 448 tok/s |
| 19k 提示预填充 | 917 | **1330 tok/s**（14.5 秒） |
| 96k 提示预填充 | — | **1453 tok/s**（66 秒） |
| 短提示生成 320 token | 64.4 | **68.8 tok/s** |
| 3.5k 多轮对话 | — | 第 2 轮起 **65–74 tok/s**（checkpoint 复用，只读 58–95 个新 token） |
| 96k 长上下文生成 | — | 33.3 tok/s |

对照 llama-server（UD-IQ4_NL，168k 上下文）：预填充 **220+ tok/s**、生成 **22+ tok/s**。同一台机器上
Strata 达到**预填充 6.0–6.6 倍、生成 3.0–3.4 倍**。这些是单机单会话数字，不是通用基准；96k 生成下降
源于 QSA 注意力的 O(n) 开销，不是配置问题。

解码窗口账面为 36.06 ms：验证 26.89（GPU 等待 14.25 + 主机 9.68，其中 CPU 专家 9.26）+ 提交 0.24
+ 草稿 3.69 + 未计入 5.24。单会话继续调参已落在 ±3% 噪声内，再提升需要并发批处理或 VNNI /
更高带宽平台。完整的 A/B 台账见 [`AB-TUNING-qwen4.md`](AB-TUNING-qwen4.md)。

## 0.1.83 与 0.1.74.2 对比：qwen4-35b-q6_k_xl，512K 配置

平台：i7-10700K（8C16T，AVX2）、64 GiB DDR4-2400、Intel Arc B580 11.597 GiB、oneAPI 2026.2、
`bmg-g21` AOT。模型：Qwen4-35B-A3B UD-Q6_K_XL（`trunk40`）+ engram Q8_0 PLE，int8 KV，
`--max-context 524288`、`--kv-resident 20480`、`--spec 3 --spec-min-p 0.3`、`--lookup-chain 2`，
MTP 草稿层取自分片 1 的 `blk.40` 导出目录 `mtp-rt`。

- **基线**：0.1.74.2 原版引擎 + 原配置（`--prefill auto:16384`，无 stream-all/ring/XMX 环境变量）。
  选中 16384 token 块 / 8 槽环，借 2053 个缓存槽（4.93 GiB），专家缓存 2330 槽。
- **新引擎**：0.1.83 引擎 + 上述环境变量，`--prefill auto:32768`。选中 20480 token 块 / 96 槽环，
  借 2176 个缓存槽（5.23 GiB），专家缓存 2332 槽。19281 token 提示单块完成，stream-all 分级拷贝
  把提示专家搬运与计算重叠；`STRATA_SELECT_XMX=1` 把 QSA select 从 warp 内核（668 ms）切到 XMX
  路径（358 ms）。

两台引擎各自全新启动服务，同一套用例，每用例单次：

| 用例 | prompt token | 0.1.74.2 预填充 | 0.1.83 预填充 | 预填充变化 | 0.1.74.2 解码 | 0.1.83 解码 |
| --- | --- | --- | --- | --- | --- | --- |
| 24k 上下文（`mid24k`） | 19,281 | 1,200.8 tok/s（16.06 s） | **1,568.5 tok/s**（12.29 s） | **+30.6%** | 32.3 | 26.7 |
| 中等（约 3k） | 2,481 | 544.8 tok/s | **562.2 tok/s** | +3.2% | 43.6 | 40.4 |
| 短上下文 | 89 | 42.0 tok/s | 38.0 tok/s | -9.5% | 47.4 | 38.7 |
| 长上下文（约 30k） | 24,081 | 1,333.9 tok/s | **1,437.4 tok/s** | +7.8% | 39.2 | 32.8 |
| 超大上下文（约 96k 原文）* | 79,697 / 75,601 | 1,388.5 tok/s | **1,537.6 tok/s** | +10.7% | 43.8 | 40.0 |

\* 超大用例紧跟长上下文用例，共享 KV 前缀；0.1.83 配置命中了 20,480 token 前缀（旧配置 16,384），
因此实际处理的 prompt 为 75,601 token 而降为 79,697，按处理 token 速率对比。解码为单次结果且受草稿
接受率影响（24k 用例 0.1.83 草稿接受 19/11，0.1.74.2 为 47/31；缓存命中 80.7% vs 82.9%），两台引擎
解码走同一代码路径，且是在 0.1.83 默认启用 B60 Q8 SoA 缓存的状态下测得；该新默认会降低此配置的
草稿接受率，加入 `STRATA_PRIVATE_MTP_Q8_SOA=0` 后短/中/生成解码回到 40–48 tok/s，19,281 token
预填充保持 1,602.6 tok/s（mid24k 解码 36.7）。完整调优记录见 [`AB-TUNING-0183.md`](AB-TUNING-0183.md)。

0.1.83 的 19K 提示 GPU 时间线（10.49 s，host staging 9.92 s，`STRATA_PREFILL_TIMING=1`）：gemm gate/up
1.99 s、gemm down 1.10 s、GDN 2.56 s（recurrence 0.87）、QSA 1.87 s（投影 0.60、select 0.36、
attention 0.92）、dequant/staging 1.02 s、HC read 0.89 s、combine 0.38 s、host grouping 0.31 s、
gather 0.14 s、PLE 0.05 s。

## 解码回归修正：B60 Q8_0 SoA 缓存

0.1.83 上游新增 Battlemage 专用 Q8_0 SoA 缓存（`engine/sycl/include/b60_mtp_q8_cache.hpp` 的
`b60_mtp_q8_cache_requested()`）。未设置 `STRATA_PRIVATE_MTP_Q8_SOA` 时，`n_embd != 2560` 的几何直接
返回 true，`q4_lite`（N=2048）默认启用，作用于 MTP 与 trunk dense Q8 投影（启动日志
`B60_DENSE_Q8_CACHE matrices=250 repacked_bytes=1492910080 extra_vram=0`）。该配置下草稿接受率下降
（short 草稿 144–152 → 65–98，gen 245 → 122）、解码吞吐低约 20–30%；上面的预填充改动不触碰解码路径。

在环境变量中加 `STRATA_PRIVATE_MTP_Q8_SOA=0` 关闭（已写入上面的推荐环境与
`settings/qwen4-b580-q6kxl-512k.json`）：短/中/生成解码回到 40–48 tok/s（开启时 34–40；0.1.74.2
原版为 44–55），19,281 token 预填充保持 1,602.6 tok/s（mid24k 解码 36.7 vs 26.7）。
`STRATA_SYCL_DENSE_Q8=0` 单独关闭效果有限，主因是 SoA 路径。完整数据见
[`AB-TUNING-0183.md`](AB-TUNING-0183.md)。引擎二进制与组件 zip 未改动，仅配置层关闭该变量。

## 构建

要求：Visual Studio 2022（C++ 桌面工作负载）、Windows SDK、Intel oneAPI 2026.2（DPC++ 与 oneMKL）、
CMake 3.24+、Ninja。

```powershell
# 默认几何，为 Arc B580 / B570 / Pro B60 生成 AOT
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry default -Aot bmg-g21

# q4_lite 几何，用于上面的 Qwen4 方案
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry q4_lite -Aot bmg-g21

# 图像程序与 Inkling 引擎
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-vision-sycl-windows.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-inkling-windows.ps1
```

脚本自行设置 `INCLUDE`/`LIB`/`PATH`，不调用 `setvars.bat` 或 `vcvars64.bat`，因为这两者会调用
`reg.exe`，在注册表访问受策略限制时给出不完整的 `INCLUDE`。脚本还支持 `-OneApiVersion`、`-BuildDir`
和 `-Jobs`。`scripts/package-engine-0174.ps1` 可复现三个打包组件；它会补拷按名称加载、因而
`package_engine.py` 无法从导入表发现的运行库 DLL（`sycl-jit.dll`、`umf.dll`、
`ur_adapter_level_zero*.dll`、`ur_loader_shared.dll`、`libhwloc-15.dll`）。

## 已知限制

- **仅限 Windows。** 这些移植在其他平台能编译只是偶然，未在 Linux 上测试。
- **组件未签名。** 干净客户端可直接加载；若分发渠道要求可信签名，需要上游密钥，本分支没有。
- **客户端屏蔽 SYCL 上的 Qwen4。** 请使用上面的手动 JSON 配置；换量化不能解除屏蔽（客户端只认
  UD-Q4_K_XL、UD-IQ4_XS 与 UD-IQ3_XXS）。
- **Inkling 需要 `patches/control`。** 客户端若假定 Windows 原生包不含 Inkling 引擎，就需打补丁；
  Control 升级后要重新打。
- **0.1.83 的 q4_lite 资产只为 `bmg-g21` 编译了 AOT。** 其他 Arc 显卡需另选 AOT 目标或使用 JIT 构建；上一版 0.1.74 资产保持可用。
- **图像程序只做了单独验证**，未通过客户端完成端到端图像对话。
- **数字来自单机单模型**，不是通用基准。

## 许可证

MIT。`LICENSE` 保留上游版权声明并增加本分支移植的一行；`NOTICE` 记录基线提交。“Strata”及上游代码
版权归 Niko1221 与 Strata 贡献者所有。`engine/third_party/` 下的第三方组件各自带有许可证。
