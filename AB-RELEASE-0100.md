# 0.1.100 Release A/B Test Log (2027-01-01)

[简体中文](AB-RELEASE-0100.zh-CN.md) | **English**

Platform: i7-10700K (8C16T, AVX2, no VNNI), 64 GiB DDR4-2400, Intel Arc B580 11.597 GiB,
oneAPI 2026.2, `bmg-g21` AOT. All figures are script-generated; reproduction scripts live in
`scripts/ab/` (they contain local absolute paths and an API key file path that must be adapted).

## Part 1: Qwen4-35B-A3B (`strata-q4-lite`)

### Versions and build

- Upstream sync: `464a7bde8` (v0.2.44 / 0.1.96) → `0ad1f3d24` (v0.2.48 / Control 0.1.100 / Engine
  0.1.100; 925 commits). Toolchain: oneAPI 2026.2, Ninja, `-Aot bmg-g21` (upstream
  `docs/INTEL_ARC.md` states Windows `q4_lite` packages are AOT-only with no SPIR-V fallback).
- A first JIT (non-AOT) build of main / q4_lite was 9–22% slower on long prompts, so both were
  rebuilt with `-Aot bmg-g21` and repackaged. The 0.1.100 component manifests:

| Component | Entry exe bytes | Files | Package bytes | `engine-component.json` sha256 |
| --- | ---: | ---: | ---: | --- |
| `strata-engine` | 158,446,080 | 38 | 591,009,469 | `ee7e47cf16af10bad5aa5cf6f046fd607d9629e2f1c3bf1e04dec453e06fc0a0` |
| `strata-q4-lite` | 263,984,640 | 39 | 696,632,247 | `f7770edb2d7d803c9dc363b942d4d6bd87d2829f50997f835e982fd82d6d58f8` |
| `strata-dsv41` | 98,831,872 | 31 | 335,637,219 | `b223eab69df2d7e30e72277bf56d7e55c892905e8dc09374945511eafb497236` |
| `strata-nemochonk` | 44,224,512 | 31 | 281,033,968 | `418a663437f14f07cf9e1788002aad4afaf43d8e1f9b61668609543eefedbc45` |

### Method

- A = installed 0.1.93 `strata-q4-lite`; C = 0.1.96 `strata-q4-lite` (v0.2.44 baseline reference);
  D = 0.1.100 `strata-q4-lite` AOT; B/B2 = 0.1.100 non-AOT (control for AOT necessity only, not
  delivered).
- Config derived from `E:/AI/strata-qwen4-q6_k_xl.json` (Qwen4-35B-A3B UD-Q6_K_XL, 12 GB streaming
  experts, `--max-context 172032`, `--spec 3`, `--lookup-chain 2`); only `exe`/`vision.exe`/`log`
  paths were changed.
- Each round: stop service → Control serve (`serve/server.py`) with the target engine → wait for
  `/v1/models` → `scripts/ab/bench-qwen4.py` (temperature 0; cases short, medium, mid24k, long, huge)
  → record startup time, engine log facts and timings. Sequence: A → B → B2 → C → D → D2 → A2.

### Main comparison: 0.1.93 (A/A2) vs 0.1.100 AOT (D/D2)

Two-run average, tok/s:

| Case | prompt (A / D) | 0.1.93 prefill | 0.1.100 prefill | Delta | 0.1.93 decode | 0.1.100 decode | Delta |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| short | 89 / 89 | 31.9 | 32.0 | +0.3% | 31.9 | 32.9 | +3.3% |
| medium | 2481 / 2481 | 567.4 | 566.5 | -0.2% | 31.8 | 33.6 | +5.8% |
| mid24k | 19281 / 19281 | 1616.0 | 1647.9 | +2.0% | 34.0 | 38.5 | +13.2% |
| long | 7441 / 6673 | 1347.6 | 1297.7 | -3.7% | 36.6 | 34.3 | -6.1% |
| huge | 79441 / 78673 | 2064.8 | 2038.2 | -1.3% | 34.0 | 36.8 | +8.2% |

Startup and runtime facts:

| Round | Version | Ready s | Slots | Hit rate |
| --- | --- | ---: | ---: | --- |
| A | 0.1.93 | 22.3 | 1864 | 72.8% (12114 / 16640) |
| A2 | 0.1.93 | 20.7 | 1799 | 79.8% (13275 / 16640) |
| C | 0.1.96 | 22.3 | 1863 | 79.5% (12210 / 15360) |
| B | 0.1.100 non-AOT | 21.8 | 1863 | 78.1% (12994 / 16640) |
| B2 | 0.1.100 non-AOT | 32.4 | 1863 | 75.7% (12603 / 16640) |
| D | 0.1.100 AOT | 24.9 | 1902 | 78.7% (13352 / 16960) |
| D2 | 0.1.100 AOT | 26.4 | 1902 | 76.7% (13256 / 17280) |

### 0.1.96 (C, v0.2.44) reference

| Case | 0.1.96 prefill | 0.1.96 decode | 0.1.100 AOT prefill | 0.1.100 AOT decode |
| --- | ---: | ---: | ---: | ---: |
| short | 33.0 | 32.2 | 32.0 | 32.9 |
| medium | 562.9 | 32.4 | 566.5 | 33.6 |
| mid24k | 1625.0 | 40.0 | 1647.9 | 38.5 |
| long | 1340.7 | 35.1 | 1297.7 | 34.3 |
| huge | 2050.6 | 38.9 | 2038.2 | 36.8 |

### Non-AOT control (B/B2, not delivered)

| Case | 0.1.100 non-AOT prefill (B / B2) | 0.1.100 AOT prefill (D / D2) | 0.1.93 prefill (A / A2) |
| --- | --- | --- | --- |
| short | 4.5 / 30.9 | 31.9 / 32.1 | 31.7 / 32.1 |
| medium | 306.1 / 555.4 | 567.2 / 565.8 | 568.6 / 566.2 |
| mid24k | 1463.0 / 1466.3 | 1645.8 / 1650.1 | 1618.1 / 1613.9 |
| long | 1205.1 / 1189.2 | 1298.6 / 1296.7 | 1320.9 / 1374.2 |
| huge | 1617.2 / 1617.3 | 2038.6 / 2037.9 | 2047.7 / 2081.9 |

Two-run average vs 0.1.93: mid24k 1464.7 vs 1616.0 (-9.4%), long 1197.2 vs 1347.6 (-11.2%),
huge 1617.2 vs 2064.8 (-21.7%). Engine logs for chunks ≥10000 tokens show `qsa select` rising from
57–289 ms (0.1.93) to 281–1835 ms (non-AOT 0.1.100) and the PLE host stage from 2–10 ms to
554–561 ms; AOT 0.1.100 returns them to 60–307 ms and 2–10 ms. The slowdown is therefore JIT kernel
quality, not an upstream v0.2.48 regression.

### Qwen4 conclusion

0.1.100 AOT vs 0.1.93: prefill -3.7% ~ +2.0%, decode -6.1% ~ +13.2% (overall flat to slightly
better; the long case read a different token count: 6673 vs 7185/7697). 0.1.96 vs 0.1.100 AOT is also
flat — v0.2.48 brings neither extra gain nor regression for Qwen4 on this B580. AOT `bmg-g21` is
mandatory for delivery.

## Part 2: DeepSeek-V4.1-Flash-1214 (`strata-dsv41`, IQ1_S)

### Method

- A = installed 0.1.93 `strata-dsv41`; B = 0.1.100 AOT `bmg-g21` package (`strata-dsv41.exe`
  98,831,872 B).
- Config: `E:/AI/strata-deepseek41-iq1_s.json` (GSQ-RCO IQ1_S, `--max-context 131072`, Engram IQ4_NL,
  mmproj Q8_0 vision CPU, `--prefill-chunk 8192`, `--ssd-cache 56`); derived configs replace only
  `exe` and `log`.
- `scripts/ab/sweep-dsv41.py --serve control` (port 12347), two sweeps: r1 A→B, r2 B→A; each
  configuration warms up once with `short`, then measures short / cn_think / long.
- Metric: pure-compute prefill/decode tok/s from engine log `maya ds4 serve: prompt …`. Since 0.1.94
  each serve request uses a random seed, generated token counts differ between requests, so end-to-end
  wall/tps is not comparable and is not used.

### Raw rounds (engine-log figures)

| Version | Round | Ready s | prompt | generated tok | prefill tok/s | decode tok/s |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 0.1.93 | r1 | 30.2 | 42 | 56 | 9.4 | 9.1 |
| 0.1.93 | r1 | 30.2 | 50 | 505 | 10.5 | 7.8 |
| 0.1.93 | r1 | 30.2 | 3532 | 186 | 107.8 | 7.3 |
| 0.1.93 | r2 | 24.1 | 42 | 42 | 10.8 | 9.1 |
| 0.1.93 | r2 | 24.1 | 50 | 376 | 12.8 | 9.6 |
| 0.1.93 | r2 | 24.1 | 3532 | 208 | 114.7 | 8.9 |
| 0.1.100 | r1 | 24.1 | 42 | 88 | 14.5 | 10.5 |
| 0.1.100 | r1 | 24.1 | 50 | 343 | 19.3 | 11.2 |
| 0.1.100 | r1 | 24.1 | 3532 | 187 | 95.8 | 10.0 |
| 0.1.100 | r2 | 24.1 | 42 | 53 | 13.7 | 12.6 |
| 0.1.100 | r2 | 24.1 | 50 | 362 | 20.4 | 11.9 |
| 0.1.100 | r2 | 24.1 | 3532 | 202 | 131.9 | 10.2 |

### Two-run average and delta

| Metric | 0.1.93 | 0.1.100 | Delta |
| --- | ---: | ---: | ---: |
| prompt 42 prefill tok/s | 10.10 | 14.10 | +39.6% |
| prompt 42 decode tok/s | 9.10 | 11.57 | +27.1% |
| prompt 50 prefill tok/s | 11.65 | 19.85 | **+70.4%** |
| prompt 50 decode tok/s | 8.73 | 11.55 | **+32.2%** |
| prompt 3532 prefill tok/s | 111.25 | 113.85 | +2.3% (flat) |
| prompt 3532 decode tok/s | 8.10 | 10.11 | **+24.8%** |
| Ready s | 27.1 | 24.1 | -11.2% |

Note: prompt 42 is a cache hit (read=1), so its prefill figure is not meaningful; the effective
read cases are prompt 50 and prompt 3532. The startup difference is first-round cold start (both
24.1 s in r2).

### DeepSeek conclusion

Decode improves by ~25–32% across prompts, short-prompt prefill improves by 70%, and long-prompt
prefill is flat (the two rounds disagree in direction: 107.8/114.7 vs 95.8/131.9). This matches the
direction of upstream's 0.2.48 dsv41 SYCL work (Wave-4 prompt MoE, Q5_K verify GEMM, fused LM head).
Upgrade to 0.1.100 recommended.
