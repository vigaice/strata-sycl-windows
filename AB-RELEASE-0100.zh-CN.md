# 0.1.100 发布 A/B 测试记录（2027-01-01）

平台：i7-10700K（8C16T，AVX2，无 VNNI）、64 GiB DDR4-2400、Intel Arc B580 11.597 GiB、oneAPI 2026.2、`bmg-g21` AOT。所有数字均由脚本计算，原始报告见 Local 工作区的 `_run/AB-RESULTS-01100.md` 与 `_run/AB-RESULTS-01100-DEEPSEEK.md`；复现脚本见 `scripts/ab/`。

---

## 第一部分：Qwen4-35B-A3B（`strata-q4-lite`）

## 版本与构建

- 仓库 `D:/Desktop/strata/Strata`：`464a7bde8`（v0.2.44 / 0.1.96）→ `0ad1f3d24`（v0.2.48 / Control 0.1.100 / 引擎 0.1.100，925 个提交）。
- 构建：oneAPI 2026.2、Ninja、AOT `-Aot bmg-g21`（官方 `docs/INTEL_ARC.md` 明确：Windows 的 q4_lite 包为 AOT 编译、无 SPIR-V 回退）。
- 重要发现：首次构建 q4_lite 未带 `-Aot bmg-g21`（`build-sycl-windows.ps1` 默认 Aot 为空，仅 dsv41 脚本默认 bmg-g21），
  得到的非 AOT 包在长 prompt prefill 上稳定慢 9–21%（见第 3 节 B/B2 对照），因此两套引擎（main、q4_lite）均以 `-Aot bmg-g21` 重新编译并重新打包。

| 0.1.100 组件（AOT bmg-g21） | 入口 exe 字节 | 包内文件数 | 包字节 | manifest sha256 |
| --- | ---: | ---: | ---: | --- |
| `strata-engine (main)` | 158,446,080 | 37 | 591,009,469 | `ee7e47cf16af10bad5aa5cf6f046fd607d9629e2f1c3bf1e04dec453e06fc0a0` |
| `strata-q4-lite` | 263,984,640 | 38 | 696,632,247 | `f7770edb2d7d803c9dc363b942d4d6bd87d2829f50997f835e982fd82d6d58f8` |
| `strata-dsv41` | 98,831,872 | 30 | 335,637,219 | `b223eab69df2d7e30e72277bf56d7e55c892905e8dc09374945511eafb497236` |
| `strata-nemochonk` | 44,224,512 | 30 | 281,033,968 | `418a663437f14f07cf9e1788002aad4afaf43d8e1f9b61668609543eefedbc45` |

说明：`strata-engine` 与 `strata-q4-lite` 为 AOT `bmg-g21` 版（main `strata.exe` 158,446,080 B、q4_lite `strata.exe` 263,984,640 B）；
`strata-dsv41` 构建脚本默认 AOT `bmg-g21`（`strata-dsv41.exe` 98,831,872 B）；`strata-nemochonk` 构建脚本 `NCSY_TARGETS=intel_gpu_bmg_g21`。
旧的非 AOT 包已改名保留在 `deliver/0.1.100-components/components/engine-noaot` 与 `shapes/q4_lite-noaot`。

## 测试口径

- A = 已安装的 0.1.93 `strata-q4-lite` 组件（生产在用）；C = 0.1.96 `strata-q4-lite` 交付包（0.2.44 基线对照）；D = 0.1.100 `strata-q4-lite` AOT 包。
- B/B2 = 0.1.100 `strata-q4-lite` **非 AOT** 包（首次构建），仅作 AOT 必要性对照，不是交付版本。
- 配置：由 `E:/AI/strata-qwen4-q6_k_xl.json`（Qwen4-35B-A3B UD-Q6_K_XL，12 GB 流式专家，max-context 172032，--spec 3，--lookup-chain 2 等）派生，只替换 `exe`/`vision.exe`/`log` 路径。
- 每轮：停服务 → Control serve（`serve/server.py`）启动对应引擎 → 等 `/v1/models` 就绪 → `_run/bench-qwen4.py`（temperature 0，用例 short/medium/mid24k/long/huge）→ 记录就绪耗时、引擎日志要点与 timings。
- 轮次：A（0.1.93）→ B → B2（非 AOT 0.1.100）→ C（0.1.96）→ D → D2（AOT 0.1.100）→ A2（0.1.93 复测）。

## 1. 主对照：0.1.93（A/A2）vs 0.1.100 AOT（D/D2）

两轮平均，单位 tok/s。

| 用例 | prompt（A / D） | 0.1.93 prefill | 0.1.100 prefill | 变化 | 0.1.93 decode | 0.1.100 decode | 变化 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| short | 89 / 89 | 31.9 | 32.0 | +0.3% | 31.9 | 32.9 | +3.3% |
| medium | 2481 / 2481 | 567.4 | 566.5 | -0.2% | 31.8 | 33.6 | +5.8% |
| mid24k | 19281 / 19281 | 1616.0 | 1647.9 | +2.0% | 34.0 | 38.5 | +13.2% |
| long | 7441 / 6673 | 1347.6 | 1297.7 | -3.7% | 36.6 | 34.3 | -6.1% |
| huge | 79441 / 78673 | 2064.8 | 2038.2 | -1.3% | 34.0 | 36.8 | +8.2% |

prefill 变化范围 -3.7% ~ +2.0%；decode 变化范围 -6.1% ~ +13.2%。

加载耗时与运行事实：

| 轮次 | 版本 | 就绪 s | 槽位 | 命中率 |
| --- | --- | ---: | ---: | --- |
| A | 0.1.93 | 22.3 | 1864 slots | 72.8% (12114 hits / 16640 lookups) |
| A2 | 0.1.93 | 20.7 | 1799 slots | 79.8% (13275 hits / 16640 lookups) |
| C | 0.1.96 | 22.3 | 1863 slots | 79.5% (12210 hits / 15360 lookups) |
| B | 0.1.100 非AOT | 21.8 | 1863 slots | 78.1% (12994 hits / 16640 lookups) |
| B2 | 0.1.100 非AOT | 32.4 | 1863 slots | 75.7% (12603 hits / 16640 lookups) |
| D | 0.1.100 AOT | 24.9 | 1902 slots | 78.7% (13352 hits / 16960 lookups) |
| D2 | 0.1.100 AOT | 26.4 | 1902 slots | 76.7% (13256 hits / 17280 lookups) |

## 2. 0.1.96（C，0.2.44 基线）参照

| 用例 | 0.1.96 prefill | 0.1.96 decode | 0.1.100 AOT prefill | 0.1.100 AOT decode |
| --- | ---: | ---: | ---: | ---: |
| short | 33.0 | 32.2 | 32.0 | 32.9 |
| medium | 562.9 | 32.4 | 566.5 | 33.6 |
| mid24k | 1625.0 | 40.0 | 1647.9 | 38.5 |
| long | 1340.7 | 35.1 | 1297.7 | 34.3 |
| huge | 2050.6 | 38.9 | 2038.2 | 36.8 |

## 3. 对照：0.1.100 非 AOT（B/B2，不作为交付）

| 用例 | 0.1.100 非 AOT prefill（B / B2） | 0.1.100 AOT prefill（D / D2） | 0.1.93 prefill（A / A2） |
| --- | --- | --- | --- |
| short | 4.5 / 30.9 | 31.9 / 32.1 | 31.7 / 32.1 |
| medium | 306.1 / 555.4 | 567.2 / 565.8 | 568.6 / 566.2 |
| mid24k | 1463.0 / 1466.3 | 1645.8 / 1650.1 | 1618.1 / 1613.9 |
| long | 1205.1 / 1189.2 | 1298.6 / 1296.7 | 1320.9 / 1374.2 |
| huge | 1617.2 / 1617.3 | 2038.6 / 2037.9 | 2047.7 / 2081.9 |

非 AOT 包在 B 首轮的 short prefill 仅 4.5 tok/s（运行期 SPIR-V JIT 编译），B2 恢复 30.9；但 mid24k/long/huge 两轮稳定低于 0.1.93：
- mid24k: 非 AOT 1464.7 vs 0.1.93 1616.0（-9.4%）
- long: 非 AOT 1197.2 vs 0.1.93 1347.6（-11.2%）
- huge: 非 AOT 1617.2 vs 0.1.93 2064.8（-21.7%）

同一时间引擎日志（长块 ≥10000 token）显示：0.1.93（A）qsa select 57–289 ms、PLE host 2–10 ms；非 AOT 的 0.1.100（B）qsa select 281–1835 ms、PLE host 554–561 ms；AOT 的 0.1.100（D）qsa select 60–307 ms、PLE host 2–10 ms。
据此判定：性能下降来自未 AOT（运行期 JIT kernel 代码质量），不是 0.2.48 代码回归；交付必须使用 `-Aot bmg-g21` 版本。

## 4. 结论

- 0.1.100（0.2.48 + 本地优化重放）AOT 版相对 0.1.93：prefill -3.7% ~ +2.0%（short/medium/mid24k/huge 在 ±2.0% 内；long 为 -3.7%，该轮读入 token 数不同：D 6673/6673 vs A 7185/7697）；decode -6.1% ~ +13.2%。整体持平至略优。
- 0.1.96（0.2.44）与 0.1.100（0.2.48）AOT 版互比亦持平（mid24k 1647.9 vs 1625.0、huge 2038.2 vs 2050.6），0.2.48 对 Qwen4-35B 在本机 B580 上未带来额外收益，也无回归。
- 交付要求：`q4_lite`（及 `main`）Windows SYCL 包必须以 `-Aot bmg-g21` 编译（官方文档亦要求）；非 AOT 包已隔离为 `*-noaot` 备份，不建议使用/安装。
- 本机生产 Control 已将四套组件解析至 0.1.100；旧版 0.1.93 / 0.1.96 已移除。

## 5. 数据文件

- 基准结果：`_run/bench-q4-ab01100-{A,A2,B,B2,C,D,D2}.json`；原始记录 `_run/ab-results.jsonl`（label `q4-ab01100-*`）；
- 配置：`_run/cfg-q4-ab01100-{A,B,C,D}.json`；引擎日志：`%LOCALAPPDATA%/Strata/install/ab-q4-ab01100-*.log`；
- 打包脚本：`scripts/package-01100.py`；配置生成：`scripts/ab/make-ab-cfg-01100.py`；构建日志：`_run/build-{main,q4lite,dsv41,vision}-0.1.100*.log`；
- 同步评估：`_run/SYNC-0248-EVAL.md`、`LOCAL-MODIFICATIONS-TRACE.md` 第 10 节。

---

## 第二部分：DeepSeek-V4.1-Flash-1214（`strata-dsv41`）

## 版本与配置

- A = 已安装的 0.1.93 `strata-dsv41` 组件；B = `deliver/0.1.100-components` 中的 0.1.100 AOT `bmg-g21` 包（`strata-dsv41.exe` 98,831,872 B）。
- 配置：`E:/AI/strata-deepseek41-iq1_s.json`（DeepSeek-V4.1-Flash-1214 GSQ-RCO IQ1_S，`--max-context 131072`，Engram IQ4_NL、mmproj Q8_0 vision CPU、`--prefill-chunk 8192`、`--ssd-cache 56`）；派生 `_run/cfg-dsv41-ab01100-{A,B}.json` 仅替换 `exe` 与 `log`。
- 运行：`_run/sweep-dsv41.py --serve control`（已安装 Control 0.1.100 的 serve；服务器端口 12347），两轮 sweep：r1 A→B，r2 B→A；每配置先 warmup 一次 short，再依次测 short / cn_think / long。
- 口径：引擎日志 `maya ds4 serve: prompt …` 的纯计算 prefill/decode tok/s。0.1.94 起每个 serve 请求默认随机种子，两次请求生成 token 数不同，端到端 wall/tps 不可横比，因此不用于结论。

## 原始轮次（引擎日志口径）

| 版本 | 轮次/顺序 | 就绪 s | prompt | 生成 tok | prefill tok/s | decode tok/s |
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

## 两轮平均与变化

| 指标 | 0.1.93 | 0.1.100 | 变化 |
| --- | ---: | ---: | ---: |
| prompt 42 prefill tok/s | 10.10 | 14.10 | +39.6% |
| prompt 42 decode tok/s | 9.10 | 11.57 | +27.1% |
| prompt 50 prefill tok/s | 11.65 | 19.85 | +70.4% |
| prompt 50 decode tok/s | 8.73 | 11.55 | +32.2% |
| prompt 3532 prefill tok/s | 111.25 | 113.85 | +2.3% |
| prompt 3532 decode tok/s | 8.10 | 10.11 | +24.8% |
| 就绪耗时 s | 27.1 | 24.1 | -11.2% |

注：prompt 42 为缓存命中（read=1），prefill 数值无参考意义；有效去重读入行为 prompt 50 与 prompt 3532。

## 结论

- **decode 全面提升**：prompt 50 8.73→11.55（+32.2%），prompt 3532 8.10→10.11（+24.8%）；prompt 42（缓存命中）9.10→11.57。
- **短 prompt prefill 提升明显**：prompt 50 11.65→19.85（+70.4%）；长 prompt prefill（prompt 3532）111.25→113.85（+2.3%），两轮方向不一致（107.8/114.7 vs 95.8/131.9），整体视为持平。
- 就绪耗时 27.1→24.1 s（第二轮两者均为 24.1 / 24.1 s，首轮差异属冷启动）。
- 判定：0.1.100 dsv41 相对 0.1.93 **decode 提升约 25–32%**、短 prompt prefill 明显提升、长 prompt prefill 持平，与官方 0.2.48 dsv41 SYCL 更新（Wave-4 prompt MoE、Q5_K verify GEMM、fused LM head 等）方向一致。**建议升级到 0.1.100**。

## 数据文件

- 原始数据：`_run/dsv41-ab-01100.json`、`_run/dsv41-ab-01100-r2.json`；sweep 日志：`_run/dsv41-ab-01100-sweep*.log`；引擎日志：`_run/dsv41-ab01100-{A,B}-engine.log`。
- 配置：`_run/cfg-dsv41-ab01100-{A,B}.json`（生成脚本 `scripts/ab/make-dsv41-ab-cfg-01100.py`）；报告脚本 `scripts/ab/gen-dsv41-report-01100.py`。
- 用例定义：`_run/test-dsv41.py`（short：42 tok；cn_think：50 tok；long：3532 tok）。
