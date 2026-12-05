# Qwen4-35B-A3B（UD-IQ4_XS）SYCL 调优台账

2026-12-05 12:00–12:45。平台：i7-10700K（8C16T，AVX2，无 VNNI）／DDR4-2400 双通道 64 GiB／
Arc B580 11.597 GiB（BMG-G21）／引擎 `0.1.74-windows-x86_64-sycl`（q4_lite 几何）。

复现方式：`pwsh -NoProfile -File _run\ab-qwen4.ps1 -Label <名> [-ExtraArgs …] [-ExtraEnv @{…}] [-Cases …] [-Chat]`，
原始记录逐条落在 `_run\ab-results.jsonl`，配置快照 `_run\cfg-<名>.json`，引擎日志
`%LOCALAPPDATA%\Strata\install\ab-<名>.log`。

## 一、先解决测量本身

单次 200–320 token 的 decode 读数噪声约 ±15%，原因是 **expert cache 的命中状态依赖上一个请求**
（同一用例排第一时 56–58 tok/s，排第三时 68–70）。三条口径修正：

1. 固定用例顺序 `medium,short,gen`，`gen`（320 token 输出）作主指标；
2. 长 prompt 一律用 `mid24k`（19235 token）单独跑，不与短用例混；
3. 真稳态看 `bench-chat.py` 的第 2–4 轮（同一会话、checkpoint 已复用），这是实际体感。

## 二、根因：槽位抖动不是噪声，是显存预算被系统内存压力挤掉

同一份配置反复启动，`expert cache auto` 在 **3010–3893 slots** 之间跳。对照日志找到唯一相关行：

```
base1   : expert arena read through the file cache (14 of 16 probe reads → 命中)
          → expert cache auto: 5.29 GiB free → 3013 slots
rep1/2/3: expert arena read unbuffered (0–3 of 16)
          → expert cache auto: 6.69 GiB free → 3894 slots
```

链条：18.6 GiB 的 GGUF 读入 OS 文件缓存 → 叠加 16.25 GiB 的页锁定 expert arena → 系统内存吃紧 →
WDDM 收紧 GPU 提交预算 → `auto` 算出的可用 VRAM 少 1.39 GiB（≈880 槽位）。

`STRATA_UNBUFFERED_LOAD=1` 强制不走文件缓存，三次连测稳定 3892/3893/3894。代价是装载从
4.66 GiB/s 降到 3.10 GiB/s（16.25 GiB 多花约 2 s）。

**此前所有把 3010 与 3893 当配置差异的对比作废**；本台账后段全部在 unbuffered 下重测。

## 三、采纳

| 参数 | 变化 | 机制 |
| --- | --- | --- |
| `STRATA_UNBUFFERED_LOAD=1` | 3013 → 3888 slots，命中 84% → 92%，decode +10% | 见上节 |
| `--prefill auto:16384`（原 4096） | 19k prefill 917 → 1330 tok/s（+45%）；96k 1453 | 借出区 871 → 2877 槽位（1.38 → 4.57 GiB），8-slot ring，大块摊薄每 chunk 的固定开销 |
| `--spec-min-p 0.3`（原 0.5） | 320 token 组 draft 202 → 260，decode 64 → 68 | MTP 窗口填得更满，接受率仅小幅下滑 |
| `--lookup-chain 2` | 短上下文略正，无副作用 | MTP 草稿后接 prompt-lookup 链 |

`--prefill` 在短 prompt 上无感（2.4k < 4096，chunk 不变），价值全在长 prompt；`--spec-min-p`
与 `--lookup-chain` 只影响 decode。

## 四、否决

| 参数 | 实测 | 原因 |
| --- | --- | --- |
| `--pool-workers 15` | decode 64 → 44.7（-30%），prefill 447 → 436 | AVX2 专家核已带宽饱和，SMT 兄弟互抢缓存 |
| `--vram-reserve-mib 256 / 384 / 448` | 3178 / 3971 / 3927 slots，decode 无净收益 | 留 197–390 MiB 余量时引擎报 `VRAM LOW: requests may stall` |
| `--mtp-q4 all` | 3018 slots（反而更少），decode 61.9 | 4bit 副本与原 Q5_K 并存，未省反增 |
| `--kv k8v4` | 3039 slots，decode 61.0 | KV 本已 88–99% 命中 VRAM，非瓶颈 |
| `--max-context 131072` | 3048 slots（+35） | KV 是流式的，容量对 VRAM 几乎无影响 |
| `--kv-grow` | 3010 slots，decode 64.0 | 同上 |
| `--kv-resident 40960` | 3760 slots，24k decode 36.3（原 37.7） | 20480 cells 已覆盖 19k 上下文 |
| `--spec 5` | decode 61.9（medium 39.1） | 窗口过大，接受率下滑 |
| `--prefill 2048` | 2.4k prefill 447 → 305 | chunk 太小，每块开销占比高 |
| `STRATA_HOST_CORE=15` | decode 61.4 | 非混合 CPU，核 7 与 worker 14 同芯 |
| `STRATA_VERIFY_PIPE=1` | 58.7（噪声内） | 无效果 |
| `STRATA_MTP_PRIORITY=1` | 58.4（噪声内） | 无效果 |
| `STRATA_PF_XMX=1` | 24k 1322 / 1345 vs 对照 1262–1330 | 在漂移范围内 |
| `STRATA_PREFILL_MMQ=0` | 24k 1262 / 1346 | 同上 |
| 去掉 `--vision` | slots 不变 | 读图器是独立进程，不占主进程 VRAM |
| `--stream-experts`（早前） | decode -22~-30% | PCIe 5.8 GB/s 拖不住 |

## 五、最终形态与数字

`E:\AI\strata-qwen4-iq4_xs.json`：`--prefill auto:16384`、`--spec 3 --spec-min-p 0.3`、
`--lookup-chain 2`、`--kv int8`、`--kv-resident 16384`、`--vram-reserve-mib 512`、
`--max-context 172032`、`--mtp …\mtp-rt`，env 加 `STRATA_UNBUFFERED_LOAD=1`。

| 场景 | 前 | 后 |
| --- | --- | --- |
| expert cache | 3013 slots / 5.29 GiB / 84% | **3875–3893 slots / 6.65 GiB / 92%** |
| 2.4k prompt prefill | 447 | 448 |
| 19k prompt prefill | 917 | **1330**（14.5 s） |
| 96k prompt prefill | — | **1453**（66 s） |
| 短 prompt 320 token decode | 64.4 | **68.8** |
| 3.5k 首轮（含 prefill） | — | 570 tok/s prefill，55 decode |
| 3.5k 第 2 轮起 | — | 只读 58–95 新 token，decode **65–74** |
| 96k 长上下文 decode | — | 33.3 |

对照 llama-server（IQ4_NL、168k：220+ / 22+）：19k prefill **6.0×**、96k **6.6×**、
多轮 decode **3.0–3.4×**。

## 六、剩余空间（本轮未拿到）

`STRATA_DECODE_TIMING=1` 给出的窗口账：

```
36.06 ms/window = verify 26.89（GPU-reach wait 14.25 + per-layer host 9.68
                  [plan 0.05 actq 0.09 jobs 0.25 CPU 9.26] + stage 0.01）
                + commit/emit 0.24 + draft 3.69 + 未计入 5.24
平均窗口 2.33 token，产出 1.99 token/window
```

- **5.24 ms 未计入（14%）**：窗口间的主机协调，本轮没找到对应开关（`STRATA_WINDOW_SYNC` 类未验证）；
- **CPU 9.26 ms（26%）**：172032 上下文命中率 92% 时只剩 8% 走 CPU，但 i7-10700K 的 DDR4-2400
  双通道（38.4 GB/s）就这点带宽，`--pool-workers 15` 已证伪，除非换 VNNI/更高带宽平台；
- **draft 3.69 ms（10%）**：`--mtp-q4` 已证伪；`--mtp-max-t`/`STRATA_MTP_BATCH` 未展开；
- **prefill 热点**：`gemm down` 46% / `gemm gate/up` 24% / `dequant` 11%，同样是 CPU 专家带宽账。

结论：decode 66–74、19k prefill 1330、96k prefill 1453 已是这套硬件在本引擎上的实用天花板；
再往上要走 `--batch` 并发或换平台，单会话继续调参的边际收益已在噪声以内。
