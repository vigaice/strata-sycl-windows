# strata-sycl-windows

[English](README.md) | **简体中文**

Strata 在 Windows 上针对 Intel GPU 的推理引擎：用 MSVC / clang-cl 工具链构建的 SYCL 后端，按引擎组件格式打包，供桌面客户端加载。0.1.74 发布包含三个组件：默认几何的 `strata.exe`、供 Qwen4 使用的 `q4_lite` 形状 `strata.exe`，以及供 Inkling-2-Mini 使用的 `strata-inkling.exe`。

> **这是派生分支，不是官方发布。**
> 本仓库只包含 [Niko1221/Strata](https://github.com/Niko1221/Strata) 在提交
> `f73230dbdb18`（engine 0.1.74.2 / app 0.2.27）上的引擎子树，以及叠在其上的 Windows 移植。与上游项目
> 无隶属关系，未获上游认可，也不由上游提供支持。移植引入的问题请提到本仓库，引擎本身的问题请提到上游。

## 为什么有这个分支

上游的 SYCL 后端在 Linux 上开发和验证。同一份源码在 Windows 上需要不同的工具链（MSVC 兼容模式下的
clang-cl、动态 CRT、没有 `sysfs`），上游有两处对驱动的假设在 Windows 上会静默失效。失效的结果不是编译
错误，而是显卡挂死，因此有必要明确记录：

- B580 接受了 `--pcie-frac 0.55`，GPU 读取可分页主机内存，第一个验证窗口在第 0 层挂死，而显卡处于空闲状态。
- 带 `--spec` 且存在 MTP 草稿层时，CPU 正在提供专家计算，解码窗口却保持 20000 次读取的主机等待上限；CPU 线程池一停顿，窗口就被丢弃。

这两处均已在本分支修复。其余属于机械性适配：`/MT` 与 `-fsycl` 冲突、Intel 编译器开关的 clang-cl 写法、
针对 icx 链接 `ldexpf` 失败的静态表绕行，以及 UTF-8 清单。上游 0.1.74 已吸收 POSIX I/O 兼容层、
`memmem`、`IntelLLVM` 判断和大部分 SSE4.1 处理，重放的移植现为 7 个文件共 11 处修改。

## 基线

| | |
| --- | --- |
| 上游 | `https://github.com/Niko1221/Strata` |
| 提交 | `f73230dbdb18` |
| 上游版本 | Control 0.2.27 / Engine 0.1.74.2 |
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

## 0.1.74 发布：三个组件

| | Strata 引擎 | q4_lite 形状 | Inkling 引擎 |
| --- | --- | --- | --- |
| 组件 id | `strata-engine` | `strata-q4-lite`（`shape: q4_lite`） | `strata-inkling`（`shape: inkling2`） |
| 入口 | `strata.exe` | `strata.exe` | `strata-inkling.exe` |
| 附带程序 | `strata-device.exe`、`strata-vision.exe` | `strata-device.exe`、`strata-vision.exe` | 无 |
| 编译目标 | `bmg-g21` AOT | `bmg-g21` AOT | `spir64` JIT |
| 清单文件数 | 37 | 36 | 29 |
| 目录大小 | 526.13 MiB | 535.60 MiB | 232.70 MiB |
| 签名 | 无 | 无 | 无 |

三份清单**均未签名**。本机生成的签名密钥只对信任它的机器有效；客户端遇到不认识的密钥会拒绝加载
（`the signature was made by a key this PC does not trust`）。未签名组件无需信任步骤即可加载。除非能控制
所有相关机器，否则不要添加本机密钥。

`q4_lite` 是构建时通过 `-Geometry q4_lite` 选择的几何，会启用 `STRATA_KV_FP8` 与 `STRATA_WITH_LOOP`。
它是 Qwen4 所需的引擎，与默认引擎并存，不相互替换。

### 目录结构

```
strata-0.1.74-windows-x86_64-sycl-complete\
├─ install.ps1
├─ README.md
├─ NOTICE
└─ components\
   ├─ engine\0.1.74-windows-x86_64-sycl\                       strata-engine
   ├─ shapes\q4_lite\engine\0.1.74-windows-x86_64-sycl\        strata-q4-lite
   └─ shapes\inkling2\engine\0.1.74-windows-x86_64-sycl\       strata-inkling
```

```powershell
pwsh -File .\install.ps1                 # 安装三个组件
pwsh -File .\install.ps1 -EngineOnly     # 只装 Strata 引擎（默认几何 + q4_lite）
pwsh -File .\install.ps1 -DryRun         # 只报告，不写磁盘
```

默认目标是 `%LOCALAPPDATA%\Strata\components`，可用 `-ComponentsDir` 覆盖。每个组件都自带一份
SYCL / oneMKL 运行库：客户端启动时只把该组件自身目录放进库搜索路径，两个组件不能共用一套 DLL。
形状引擎若借用 Strata 引擎的 DLL，会以 `0xC0000135` 退出且没有任何提示。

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
- **本发布只为 `bmg-g21` 编译了 AOT。** 其他 Arc 显卡需另选 AOT 目标或使用 JIT 构建。
- **图像程序只做了单独验证**，未通过客户端完成端到端图像对话。
- **数字来自单机单模型**，不是通用基准。

## 许可证

MIT。`LICENSE` 保留上游版权声明并增加本分支移植的一行；`NOTICE` 记录基线提交。“Strata”及上游代码
版权归 Niko1221 与 Strata 贡献者所有。`engine/third_party/` 下的第三方组件各自带有许可证。
