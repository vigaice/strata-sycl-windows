# strata-sycl-windows

[English](README.md) | **简体中文**

Strata 在 Windows 上针对 Intel GPU 的推理引擎：以 MSVC / clang-cl 工具链构建 SYCL 后端，按引擎组件格式打包供桌面客户端加载。**0.1.100 发布将四套引擎（`strata-engine`、`strata-q4-lite`、`strata-dsv41`、`strata-nemochonk`）全部升级到上游 v0.2.48 基线，均使用 `bmg-g21` AOT 编译**，并保留本机 Windows 适配与优化。

> **这是派生分支，不是官方发布。**
> 本仓库包含 [Niko1221/Strata](https://github.com/Niko1221/Strata) 提交 `0ad1f3d24`（v0.2.48 / Control 0.1.100 / Engine 0.1.100）的引擎子树，以及叠在其上的 Windows 移植与本机优化。与上游无隶属关系，未获上游认可或支持。移植与本机优化的问题请提到本仓库，引擎本身的问题请提到上游。

## 基线

| | |
| --- | --- |
| 上游 | `https://github.com/Niko1221/Strata` |
| 提交 | `0ad1f3d24`（由 `464a7bde8` / v0.2.44 同步，925 个提交、3747 个文件） |
| 上游版本 | v0.2.48 / Control 0.1.100 / Engine 0.1.100 |
| 工具链 | Intel oneAPI 2026.2、MSVC 14.44、Ninja |
| AOT 目标 | `bmg-g21`（Intel Arc B580 / B570 / Pro B60） |
| 许可证 | MIT（见 `LICENSE`、`NOTICE`） |

每次上游升级都按「导入未修改的引擎子树 → 重放带 `STRATA_WINDOWS_PATCH` 标记的 Windows 移植 → 重放本机优化 → 更新构建脚本与文档」的顺序拆成独立提交，`git grep STRATA_WINDOWS_PATCH` 可列出全部 Windows 移植点及源码内说明。

## 仓库内容

| 路径 | |
| --- | --- |
| `engine/` | 引擎：全部后端、SYCL 内核、主机运行时、测试 |
| `tools/packaging/` | 由编译产物生成引擎组件的打包工具 |
| `scripts/` | Windows 构建脚本（main / q4_lite / dsv41 / nemochonk / vision）、打包脚本与 A/B 测试脚本（`scripts/ab/`） |
| `patches/` | 图像程序的 CRT/SSE4.1 补丁、Control 侧 Inkling 补丁 |
| `settings/` | 实测可用的启动配置，含 Qwen4 / B580 方案 |
| `AB-RELEASE-0100.md` / `AB-RELEASE-0100.zh-CN.md` | 0.1.100 发布的 Qwen4 与 DeepSeek A/B 测试记录 |
| `AB-TUNING-0183.md`、`AB-TUNING-qwen4.md` | 0.1.83 / 0.1.74 时期的历史调优台账 |

桌面客户端（`app/`）、终端（`terminal/`）和文档集（`docs/`）不在本仓库内；`tools/packaging/` 需要上游 `terminal/` 中的 `strata_control`（可使用已安装客户端的 Control 目录加入 `PYTHONPATH`）。

## 0.1.100 四套引擎组件

全部由 oneAPI 2026.2 + Ninja + `-Aot bmg-g21` 编译，通过 `package_engine.py --verify` 与 `binary_deps.py` 检查；清单未签名。

| 组件 id | 入口 exe | exe 字节 | 包内文件 | 目录大小 | `engine-component.json` sha256 |
| --- | --- | ---: | ---: | ---: | --- |
| `strata-engine`（main） | `strata.exe`、`strata-vision.exe` | 158,446,080 / 706,560 | 38 | 563.63 MiB | `ee7e47cf16af10bad5aa5cf6f046fd607d9629e2f1c3bf1e04dec453e06fc0a0` |
| `strata-q4-lite` | `strata.exe`、`strata-device.exe`、`strata-vision.exe` | 263,984,640 / 83,968 / 706,560 | 39 | 664.36 MiB | `f7770edb2d7d803c9dc363b942d4d6bd87d2829f50997f835e982fd82d6d58f8` |
| `strata-dsv41` | `strata-dsv41.exe` | 98,831,872 | 31 | 320.09 MiB | `b223eab69df2d7e30e72277bf56d7e55c892905e8dc09374945511eafb497236` |
| `strata-nemochonk` | `strata-nemochonk.exe` | 44,224,512 | 31 | 268.01 MiB | `418a663437f14f07cf9e1788002aad4afaf43d8e1f9b61668609543eefedbc45` |

`strata-nemochonk.exe` 由 0.1.96 的 18.60 MiB 增至 42.2 MiB，原因是上游 0.2.48 编入了 CPU 视觉编码器（`ncsy_vision_cpu`），并非回归。

### 安装

下载对应 Release 中的 zip，解压到 `%LOCALAPPDATA%\Strata\components`（包内已含 `components\` 前缀路径）。未签名清单在干净客户端上可直接加载。可通过 Control 验证解析结果：

```python
import strata_control.engine_component as ec
import strata_control.shape_engine as se
print(ec.resolve(component_id="strata-engine", backend="sycl", target="windows-x86_64", full=False))
for shape in ("q4_lite", "dsv41", "nemochonk"):
    print(shape, se.find(shape, backend="sycl", full=True).version)
```

## 上游 0.2.45–0.2.48 的升级与兼容性变化

- **SYCL NemoChonk**：官方在 `94a90e46c` 内置视觉（`--vision PACK --vision-mode cpu`、`e.vis`、`img_rows` 与 `ncsy_vision_cpu` 静态库），在 `1e8bf5f73` 修复 Windows icx 的 CPUID 链接问题；另有 DMTP5 与 MTP 调度更新、`--parallel` 下 solo-decode DMTP-5 默认开启（`NCSY_SOLO_MTP=0` 可关）、BMG 固定专家分组与 hybrid CPU+GPU short-prefill。TP=2（`71430ea67`）不适用于本机单卡。
- **SYCL 主引擎**：B70 / B70 KQP、TP=2、Continuous Batching、`bm_default` 解码控制；Windows 的 pageable host fault 判定被内联为 `intel_gpu_gen(...) == Battlemage`（与本分支 `intel_gpu_pageable_host_faults()` 语义等价）。
- **dsv41（DeepSeek-V4.1）**：面向 Xe2 的 Wave-4 prompt MoE、Q5_K verify GEMM、fused LM head（`1299b48b6`），以及 `DS4_STREAM=1` 探测 CPU/PCIe 后缩减显存、回收未用 landing slots（`02a2bc703`）、带图对话保留（`39ba2b510`）。
- **Control 与打包**：Control 升到 0.1.100。`terminal/strata_control/nemochonk_family.py` 把 `chat_template.jinja` 固定校验为 `(3117, e4e23e1b…)`；若使用本机的中文诱导模板 `(3321, 430c430a…)`，会出现校验冲突：Control 安装会覆盖 `control/data/nemochonk-chat_template.jinja`，需安装后手工恢复，或自行调整校验值。此项**未修改上游文件**，需按实际部署决定。

## 本机移植与优化：保留、调整与废弃

### 保留并重放

| 类别 | 改动 | 依据 |
| --- | --- | --- |
| Windows SYCL 构建 | `engine/sycl/CMakeLists.txt`：MSVC `MultiThreadedDLL`、`NOMINMAX` / `WIN32_LEAN_AND_MEAN` / `_CRT_SECURE_NO_WARNINGS`、`s2_expert_grouped.dp.cpp` 的 `/clang:-ffp-contract=off`、`/Qmkl=sequential`、UTF-8 清单、`strata-device` 目标；`engine/sycl/src/core/device_info_main.cpp` | 上游仍以 Linux 为主；本机 oneAPI 2026.2 + MSVC / clang-cl 需要这些开关 |
| 量化与调度 | `engine/src/quant/internal.hpp` 的 `pow2i` 静态表；`sycl_doorbell.hpp` 在 `host_waits \|\| long_drafts` 时把 B580 主机等待上限提到 2,000,000 次；`sycl_queue.hpp` 的 `intel_gpu_pageable_host_faults()` | 规避 icx 2026.1 `ldexpf` 链接失败；防止 CPU 提供专家/MTP 草稿时解码窗口被丢弃（上游未含 `host_waits` 分支）；pageable host fault 辅助函数作为可复用保留（上游已内联等价判断） |
| prefill 内存与分块 | `prefill.hpp`/`prefill.cpp` 的 `lead_in_region`、`ple_emb_in_region`、`stream_all_on`、`ring_floor_slots` 与 `generate.cpp` 两处 chunk scan；`STRATA_PREFILL_SCAN_DBG` | 共享 region 复用 `m.emb`/`m.gated`/`m.ple_emb`，并按实际环槽位计价以选到 20480 token 大块；实测未回退 |
| NemoChonk 本机方案 | `--look-only` / `mtp_look_init`（零显存 LOOK-only 草稿，方案 C）、`NCSY_MTP_CPU_VERIFY`（CPU 池参与 MTP 验证，方案 B）、`--vision-test` | 上游 0.2.48 仍未实现这两项；已在 `ncsy_engine`、`ncsy_mtp`、`ncsy_moe`、`ncsy_serve`、`ncsy_main` 中重放并验证编译 |
| 打包 | `tools/packaging/lib_notices.py` 补充 `libimalloc*` 与 `tbb*.dll` 许可匹配 | 本机运行时依赖这些 DLL，打包校验需要覆盖 |

### 废弃 / 由官方替代

- `engine/src/nemochonk/ncx/ncx_vision_cpu.cpp` 的 icx CPUID 链接修补 → 官方 `1e8bf5f73` 已吸收。
- 本机 SYCL 视觉实现（`ncsy/CMakeLists.txt` 视觉源直编、`ncsy_serve.hpp` 的 `ServeOpts.vis`、`ncsy_main.cpp` 的 `--vision` CPU 加载与 `e.vis` 传参）→ 官方 `94a90e46c` 的 `--vision` / `e.vis` / `img_rows` / `ncsy_vision_cpu` 已内置。
- 本地中文模板与 `nemochonk_dialect.py` 固定 sha 在 `terminal/` 内，不属于本引擎子树仓库，但需留意上文 Control 校验冲突。

## AOT 是必需项

官方 `docs/INTEL_ARC.md` 明确 Windows 的 `q4_lite` 组件是 AOT 编译、无 SPIR-V 回退。实测未做 AOT 的 0.1.100 `q4_lite` 包，长 prompt prefill 稳定慢 **9.4%–21.7%**（mid24k 1464.7 vs 1616.0、long 1197.2 vs 1347.6、huge 1617.2 vs 2064.8 tok/s）；日志中 `qsa select` 从 57–289 ms 升至 281–1835 ms，PLE host 阶段从 2–10 ms 升至 554–561 ms。因此 `scripts/build-sycl-windows.ps1` 的默认 `-Aot` 已改为 `bmg-g21`（传 `-Aot ""` 可回退 JIT）；另外两个构建脚本原本即为 AOT 默认。

## 构建

要求：Visual Studio 2022（C++ 桌面工作负载）、Windows SDK、Intel oneAPI 2026.2（DPC++ 与 oneMKL）、CMake 3.24+、Ninja。

```powershell
# 四套引擎（默认几何 / q4_lite / dsv41 / nemochonk），均默认 bmg-g21 AOT
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry default -BuildDir build-0.1.100-main -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry q4_lite -BuildDir build-0.1.100-q4lite -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-dsv41-sycl-windows.ps1 -BuildDir build-0.1.100-dsv41 -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-nemochonk-sycl-windows.ps1 -BuildDir build-0.1.100-nemochonk -Jobs 8

# 视觉程序
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-vision-sycl-windows.ps1 -BuildDir build-0.1.100-vision -Jobs 4
```

构建脚本自行设置 `INCLUDE`/`LIB`/`PATH`，不调用 `setvars.bat` 或 `vcvars64.bat`。打包使用 `scripts/package-01100.py`（main / q4_lite / dsv41）与 `scripts/package-nemochonk-01100.py`，生成位于 `deliver/0.1.100-components` 的四套组件并执行清单与运行时依赖校验。

## A/B 测试摘要（0.1.100 vs 0.1.93）

全部数字来自脚本输出，详细数据见 [`AB-RELEASE-0100.zh-CN.md`](AB-RELEASE-0100.zh-CN.md)。平台：i7-10700K（8C16T，AVX2）、64 GiB DDR4-2400、Intel Arc B580 11.597 GiB、oneAPI 2026.2、`bmg-g21` AOT。

### Qwen4-35B-A3B（UD-Q6_K_XL，`strata-q4-lite`）

两轮平均，tok/s：

| 用例 | 0.1.93 prefill | 0.1.100 prefill | 变化 | 0.1.93 decode | 0.1.100 decode | 变化 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| short（89） | 31.9 | 32.0 | +0.3% | 31.9 | 32.9 | +3.3% |
| medium（2481） | 567.4 | 566.5 | -0.2% | 31.8 | 33.6 | +5.8% |
| mid24k（19281） | 1616.0 | 1647.9 | +2.0% | 34.0 | 38.5 | +13.2% |
| long（7441 / 6673） | 1347.6 | 1297.7 | -3.7% | 36.6 | 34.3 | -6.1% |
| huge（79441 / 78673） | 2064.8 | 2038.2 | -1.3% | 34.0 | 36.8 | +8.2% |

结论：整体持平至略优；0.1.96 与 0.1.100 互比亦持平，0.2.48 对 Qwen4 在本机 B580 上无额外收益，也无回归。

### DeepSeek-V4.1-Flash-1214（`strata-dsv41`，IQ1_S）

两轮平均，引擎日志纯计算口径，tok/s：

| 指标 | 0.1.93 | 0.1.100 | 变化 |
| --- | ---: | ---: | ---: |
| prompt 50 prefill | 11.65 | 19.85 | **+70.4%** |
| prompt 50 decode | 8.73 | 11.55 | **+32.2%** |
| prompt 3532 prefill | 111.25 | 113.85 | +2.3%（持平） |
| prompt 3532 decode | 8.10 | 10.11 | **+24.8%** |

结论：decode 提升约 25–32%、短 prompt prefill 明显提升、长 prompt prefill 持平，与上游 0.2.48 的 dsv41 SYCL 更新方向一致，建议升级。

## 已知限制

- **仅限 Windows**：本机适配针对 oneAPI 2026.2 + MSVC / clang-cl，未在其他平台测试。
- **组件未签名**：干净客户端可直接加载；若分发渠道要求可信签名，需上游密钥。
- **Control 的模板固定校验冲突**：见上文「上游升级与兼容性变化」，未擅改上游文件。
- **仅四套引擎做过 0.1.100 实测**：main（Qwen3.8 / Swift）与 nemochonk 只完成编译和官方文档评估，未做 A/B；`scripts/ab/` 中的脚本含本机绝对路径与 API key 文件路径，复现时需替换。
- **数字来自单机单模型**：不是通用基准。

## 历史版本

- `v0.1.83-windows-x86_64-sycl`：q4_lite 0.1.83（含 B60 Q8 SoA 缓存关闭说明，`AB-TUNING-0183.md`）。
- `v0.1.74-windows-x86_64-sycl`：main / q4_lite / inkling 0.1.74（`AB-TUNING-qwen4.md`）。
- 更早版本见仓库 Releases 列表。

## 许可证

MIT。`LICENSE` 保留上游版权声明并增加本分支移植的一行；`NOTICE` 记录当前基线与移植范围。“Strata”及上游代码版权归 Niko1221 与 Strata 贡献者所有；`engine/third_party/` 下的第三方组件各自带有许可证。
