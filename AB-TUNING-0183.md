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
| 环境变量 | 原始配置（无 stream-all/ring/XMX） | `STRATA_PREFILL_STREAM_ALL=1`、`STRATA_PREFILL_RING=96`、`STRATA_PREFILL_STREAM_MIN=8192`、`STRATA_PREFILL_LEND_PCT=94`、`STRATA_SELECT_XMX=1` |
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
缓存命中 80.7% vs 82.9%），两台引擎解码走同一路径；稳定指标是预填充。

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
