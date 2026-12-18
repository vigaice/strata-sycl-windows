# 0.1.83 q4_lite 预填充内存优化与 A/B 台账

2026-12-18。平台：i7-10700K（8C16T，AVX2，无 VNNI）／DDR4-2400 双通道 64 GiB／
Intel Arc B580 11.597 GiB（BMG-G21）／Windows 11 19045／oneAPI 2026.2／`bmg-g21` AOT。
模型：Qwen4-35B-A3B UD-Q6_K_XL（`trunk40`）+ engram Q8_0 PLE，int8 KV，512K 上下文
（`--max-context 524288`、`--kv-resident 20480`、`--spec 3 --spec-min-p 0.3`、`--lookup-chain 2`）。

## 代码改动（3 文件，+119/-38）

- `engine/sycl/src/prefill/prefill.cpp`：`lead_in_region()` 让 `m.emb`（T*N float）与 `m.gated`
  （T*D float）复用 attention/MoE 共享 region 的起始区，不再借缓存槽位（每 token 40 KiB，19K 块约
  200 槽）；`ple_emb_in_region()` 让 `m.ple_emb` 行（T*N float）与 PLE block scratch 共用同一 region，
  再省 8 KiB/token；`carve` 与 `bytes_needed_impl` 对称计价。
- `engine/sycl/src/prefill/prefill.cpp` + `engine/include/strata/prefill/prefill.hpp`：
  `stream_all_on()` 抽出；`Prefill::ring_floor_slots(chunk, cap)` 按实际占用计环槽位（stream-all 关闭时
  返回 STAGE=8，显式 `STRATA_PREFILL_RING` 时返回解析后的槽数）。
- `engine/sycl/src/program/generate.cpp`：`plan_lend` 与 `pf_parts` 两处自动分块扫描改用
  `ring_floor_slots`；新增 `STRATA_PREFILL_SCAN_DBG` 调试输出。

## 引擎与配置

| | 0.1.74.2 基线 | 0.1.83 优化 |
| --- | --- | --- |
| 引擎 | `strata 0.1.74.2` q4_lite（`bmg-g21` AOT，129,135,616 B） | `strata 0.1.83` q4_lite（`bmg-g21` AOT，161,843,200 B，sha256 `ef7eeed6…8a50efe6`） |
| `--prefill` | `auto:16384` | `auto:32768` |
| 自动分块结果 | 16384 token / 8 槽环 / 借 2053 槽（4.93 GiB） | 20480 token / 96 槽环 / 借 2176 槽（5.23 GiB） |
| 环境变量 | 原始配置（无 stream-all/ring/XMX） | `STRATA_PREFILL_STREAM_ALL=1`、`STRATA_PREFILL_RING=96`、`STRATA_PREFILL_STREAM_MIN=8192`、`STRATA_PREFILL_LEND_PCT=94`、`STRATA_SELECT_XMX=1`、`STRATA_PRIVATE_MTP_Q8_SOA=0` |
| 专家缓存 | 2330 槽 | 2332 槽 |

两者共同：`STRATA_UNBUFFERED_LOAD=1`、`--vram-reserve-mib 512`、`--kv int8`、
`--max-context 524288`、`--kv-resident 20480`。公共模板见
`settings/qwen4-b580-q6kxl-512k.json`。

## A/B 结果（同机、各自全新启动服务、每用例单次）

| 用例 | prompt token | 0.1.74.2 预填充 | 0.1.83 预填充 | 变化 | 0.1.74.2 解码 | 0.1.83 解码 |
| --- | --- | --- | --- | --- | --- | --- |
| `mid24k`（24K 上下文） | 19,281 | 1,200.8 tok/s（16.06 s，wall 18.13 s） | **1,568.5 tok/s**（12.29 s，wall 14.77 s） | **+30.6%** | 32.3 | 26.7 |
| `medium`（约 3k） | 2,481 | 544.8 tok/s（4.55 s） | **562.2 tok/s**（4.41 s） | +3.2% | 43.6 | 40.4 |
| `short` | 89 | 42.0 tok/s | 38.0 tok/s | -9.5% | 47.4 | 38.7 |
| `long`（约 30k） | 24,081 | 1,333.9 tok/s（18.05 s） | **1,437.4 tok/s**（16.75 s） | +7.8% | 39.2 | 32.8 |
| `huge`（约 96k 原文）* | 79,697 / 75,601 | 1,388.5 tok/s（57.40 s） | **1,537.6 tok/s**（49.17 s） | +10.7% | 43.8 | 40.0 |

\* `huge` 紧跟 `long` 且共享 KV 前缀：0.1.83 配置复用 20,480 token（0.1.74.2 为 16,384），
所以实际处理的 prompt 为 75,601 token；表中速率按处理 token 数计算。
解码为单次结果，受草稿接受率与缓存状态影响（24K 用例草稿接受 0.1.83 19/11、0.1.74.2 47/31；
缓存命中 80.7% vs 82.9%）；表中 0.1.83 解码列是在其默认开启 B60 Q8 SoA 缓存的状态下测得，
该默认拖慢了草稿接受率，修正见下节（`STRATA_PRIVATE_MTP_Q8_SOA=0`），预填充不受影响。

## 解码回归与修正：B60 Q8 SoA 缓存（0.1.83 新默认）

0.1.83 上游新增 Battlemage 专用 Q8_0 SoA 缓存路径（`engine/sycl/include/b60_mtp_q8_cache.hpp` 的
`b60_mtp_q8_cache_requested()`）：未设置 `STRATA_PRIVATE_MTP_Q8_SOA` 时，`n_embd != 2560` 的几何直接
返回 true，`q4_lite`（N=2048）即默认启用。它同时作用于 MTP 权重与 trunk dense Q8 投影（启动日志
`B60_DENSE_Q8_CACHE matrices=250 repacked_bytes=1492910080 extra_vram=0`，0.1.74.2 无此行）。
实测使 draft 接受率下降、解码吞吐降低；该路径是 0.1.83 上游默认行为，本轮 prefill 改动不涉及解码。

对照测试（同机、每组全新启动服务；`short`×3 + `gen`；`short` 用例为 89 token 提示）：

| 配置 | short1 | short2 | short3 | gen | 草稿（short 一/二/三 / gen） |
| --- | ---: | ---: | ---: | ---: | --- |
| 0.1.74.2 原版 + 原配置 | 43.8 | 50.8 | 50.6 | 54.9 | 144/105、152/104、147/102 / 245/181 |
| 0.1.83 默认 + 原配置（SoA 开） | 34.3 | 38.6 | 39.6 | 38.6 | 94/60、65/38、67/38 / 122/73 |
| 0.1.83 默认 + 新配置（SoA 开） | 34.1 | 40.3 | 39.2 | 39.9 | 98/60、71/49、68/43 / 125/74 |
| 0.1.83 + `STRATA_SYCL_DENSE_Q8=0`（仅关 dense Q8，SoA 仍开） | 35.7 | 40.9 | 39.9 | 39.1 | 69/52、62/41、61/37 / 104/68 |
| 0.1.83 + `STRATA_PRIVATE_MTP_Q8_SOA=0`（原配置） | 36.3 | 44.7 | 45.9 | 48.4 | 176/100、147/101、150/96 / 248/160 |
| 0.1.83 + `STRATA_PRIVATE_MTP_Q8_SOA=0`（新配置） | 40.5 | 48.1 | 44.8 | 48.1 | 152/103、134/99、146/94 / 239/160 |

- 新配置 + `STRATA_PRIVATE_MTP_Q8_SOA=0` 下 `mid24k`：预填充 **1,602.6 tok/s**、解码 36.7 tok/s
  （SoA 打开时解码 26.7），预填充收益保持。
- `STRATA_SYCL_DENSE_Q8=0` 单独关闭效果有限，说明主因是 MTP/dense 的 SoA 路径而非 dense Q8 转换本身。
- 修正：生产配置与 `settings/qwen4-b580-q6kxl-512k.json` 增加 `STRATA_PRIVATE_MTP_Q8_SOA=0`；
  引擎二进制与组件 zip 未变动（仅在配置层关闭）。

## 0.1.83 的 19,281-token 预填充时间线（`STRATA_PREFILL_TIMING=1`）

GPU timeline 10,494 ms，wall 10,572 ms，host staging 9,920 ms：

| 桶 | ms | 占比 |
| --- | ---: | ---: |
| gemm gate/up | 1,992 | 19.0% |
| gemm down | 1,096 | 10.4% |
| dequant（host 专家分级搬运） | 1,017 | 9.7% |
| GDN 合计（conv+gates 99 + proj 1,138 + recurrence 873 + out 452） | 2,562 | 24.4% |
| QSA 合计（proj 595 + select 358 + attn 916） | 1,869 | 17.8% |
| HC read | 889 | 8.5% |
| combine | 383 | 3.6% |
| host grouping | 305 | 2.9% |
| gather | 139 | 1.3% |
| router+shared | 182 | 1.7% |
| PLE | 53 | 0.5% |
| embed+steps | 7 | 0.1% |
| kv stage | 0 | 0.0% |

同轮环境 A/B 还确认：`STRATA_SELECT_XMX=1` 让 QSA select 从 warp 内核 668 ms 降到 XMX 358 ms；
`STRATA_GDN_XE=1`（recurrence 871→1166 ms）、`STRATA_PROMPT_ATTN_UNION=1`（attn 912→1464 ms）均更慢，
`STRATA_PROMPT_ATTN_XMX=1` + `STRATA_PROMPT_ATTN_ESIMD=0` 明显退化（793 tok/s），均未采用。

## 产物

- 引擎构建：`Strata/build-sycl-q4lite-0.1.74/strata.exe`（161,843,200 B）
- 组件包：`deliver/0.1.83-assets/strata-q4-lite-0.1.83-windows-x86_64-sycl.zip`
  （191,768,537 B，sha256 `39a8109a81d9b495884f9f9d3f8cdb68f906557ec06d17f2880ddb1b418fd083`）
- 基准记录：`_run/bench-q6-512k-ab-0174-stock.json`、`_run/bench-q6-512k-ab-0183-opt.json`；
  日志 `%LOCALAPPDATA%\Strata\install\ab-q6-512k-ab-0174-stock.log`、
  `ab-q6-512k-ab-0183-opt.log`
