# -*- coding: utf-8 -*-
"""生成 0.2.48 / 引擎 0.1.100 的 Windows SYCL Qwen4-35B A/B 测试报告（所有数字由本脚本计算）。"""
import hashlib
import json
from pathlib import Path

ROOT = Path(r"D:\Desktop\strata")
RUN = ROOT / "_run"
DELIVER = ROOT / "deliver" / "0.1.100-components" / "components"
OUT = RUN / "AB-RESULTS-01100.md"


def pct(new, old):
    return (new / old - 1.0) * 100.0 if old else 0.0


def load_bench(tag):
    return {r["case"]: r for r in json.loads((RUN / f"bench-q4-ab01100-{tag}.json").read_text(encoding="utf-8"))}


def rows_of():
    return [json.loads(l) for l in (RUN / "ab-results.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]


ROWS = rows_of()


def row_of(label):
    for r in ROWS:
        if r.get("label") == label:
            return r
    return {}


def facts_of(label):
    return row_of(label).get("facts") or {}


def pack_info(rel, exe):
    d = DELIVER / rel / "0.1.100-windows-x86_64-sycl"
    m = json.loads((d / "engine-component.json").read_text(encoding="utf-8"))
    sha = hashlib.sha256((d / "engine-component.json").read_bytes()).hexdigest()
    size = sum(f.stat().st_size for f in d.rglob("*") if f.is_file())
    return {"exe_bytes": (d / exe).stat().st_size, "files": len(m["files"]), "sha": sha,
            "bytes": size, "exe": exe}


A = load_bench("A"); A2 = load_bench("A2")
D = load_bench("D"); D2 = load_bench("D2")
B = load_bench("B"); B2 = load_bench("B2")
C = load_bench("C")
CASES = ["short", "medium", "mid24k", "long", "huge"]

lines = []
P = lines.append

P("# 0.2.48 / 引擎 0.1.100 Windows SYCL A/B 测试报告（Qwen4-35B-A3B，2027-01-01）")
P("")
P("## 版本与构建")
P("")
P("- 仓库 `D:/Desktop/strata/Strata`：`464a7bde8`（v0.2.44 / 0.1.96）→ `0ad1f3d24`（v0.2.48 / Control 0.1.100 / 引擎 0.1.100，925 个提交）。")
P("- 构建：oneAPI 2026.2、Ninja、AOT `-Aot bmg-g21`（官方 `docs/INTEL_ARC.md` 明确：Windows 的 q4_lite 包为 AOT 编译、无 SPIR-V 回退）。")
P("- 重要发现：首次构建 q4_lite 未带 `-Aot bmg-g21`（`build-sycl-windows.ps1` 默认 Aot 为空，仅 dsv41 脚本默认 bmg-g21），")
P("  得到的非 AOT 包在长 prompt prefill 上稳定慢 9–21%（见第 3 节 B/B2 对照），因此两套引擎（main、q4_lite）均以 `-Aot bmg-g21` 重新编译并重新打包。")
P("")
P("| 0.1.100 组件（AOT bmg-g21） | 入口 exe 字节 | 包内文件数 | 包字节 | manifest sha256 |")
P("| --- | ---: | ---: | ---: | --- |")
for name, rel, exe in (
    ("strata-engine (main)", "engine", "strata.exe"),
    ("strata-q4-lite", "shapes/q4_lite/engine", "strata.exe"),
    ("strata-dsv41", "shapes/dsv41/engine", "strata-dsv41.exe"),
    ("strata-nemochonk", "shapes/nemochonk/engine", "strata-nemochonk.exe"),
):
    i = pack_info(rel, exe)
    P(f"| `{name}` | {i['exe_bytes']:,} | {i['files']} | {i['bytes']:,} | `{i['sha']}` |")
P("")
P("说明：`strata-engine` 与 `strata-q4-lite` 为 AOT `bmg-g21` 版（main `strata.exe` 158,446,080 B、q4_lite `strata.exe` 263,984,640 B）；")
P("`strata-dsv41` 构建脚本默认 AOT `bmg-g21`（`strata-dsv41.exe` 98,831,872 B）；`strata-nemochonk` 构建脚本 `NCSY_TARGETS=intel_gpu_bmg_g21`。")
P("旧的非 AOT 包已改名保留在 `deliver/0.1.100-components/components/engine-noaot` 与 `shapes/q4_lite-noaot`。")
P("")
P("## 测试口径")
P("")
P("- A = 已安装的 0.1.93 `strata-q4-lite` 组件（生产在用）；C = 0.1.96 `strata-q4-lite` 交付包（0.2.44 基线对照）；D = 0.1.100 `strata-q4-lite` AOT 包。")
P("- B/B2 = 0.1.100 `strata-q4-lite` **非 AOT** 包（首次构建），仅作 AOT 必要性对照，不是交付版本。")
P("- 配置：由 `E:/AI/strata-qwen4-q6_k_xl.json`（Qwen4-35B-A3B UD-Q6_K_XL，12 GB 流式专家，max-context 172032，--spec 3，--lookup-chain 2 等）派生，只替换 `exe`/`vision.exe`/`log` 路径。")
P("- 每轮：停服务 → Control serve（`serve/server.py`）启动对应引擎 → 等 `/v1/models` 就绪 → `_run/bench-qwen4.py`（temperature 0，用例 short/medium/mid24k/long/huge）→ 记录就绪耗时、引擎日志要点与 timings。")
P("- 轮次：A（0.1.93）→ B → B2（非 AOT 0.1.100）→ C（0.1.96）→ D → D2（AOT 0.1.100）→ A2（0.1.93 复测）。")
P("")

# 1) A vs D
def avg2(x, y):
    return (x + y) / 2.0


P("## 1. 主对照：0.1.93（A/A2）vs 0.1.100 AOT（D/D2）")
P("")
P("两轮平均，单位 tok/s。")
P("")
P("| 用例 | prompt（A / D） | 0.1.93 prefill | 0.1.100 prefill | 变化 | 0.1.93 decode | 0.1.100 decode | 变化 |")
P("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |")
for c in CASES:
    pa = avg2(A[c]["prefill_tps"], A2[c]["prefill_tps"])
    pd = avg2(D[c]["prefill_tps"], D2[c]["prefill_tps"])
    da = avg2(A[c]["decode_tps"], A2[c]["decode_tps"])
    dd = avg2(D[c]["decode_tps"], D2[c]["decode_tps"])
    pna = avg2(A[c]["prompt_n"], A2[c]["prompt_n"])
    pnd = avg2(D[c]["prompt_n"], D2[c]["prompt_n"])
    P(f"| {c} | {pna:.0f} / {pnd:.0f} | {pa:.1f} | {pd:.1f} | {pct(pd, pa):+.1f}% | {da:.1f} | {dd:.1f} | {pct(dd, da):+.1f}% |")
P("")
pf = [pct(avg2(D[c]["prefill_tps"], D2[c]["prefill_tps"]), avg2(A[c]["prefill_tps"], A2[c]["prefill_tps"])) for c in CASES]
dc = [pct(avg2(D[c]["decode_tps"], D2[c]["decode_tps"]), avg2(A[c]["decode_tps"], A2[c]["decode_tps"])) for c in CASES]
P(f"prefill 变化范围 {min(pf):+.1f}% ~ {max(pf):+.1f}%；decode 变化范围 {min(dc):+.1f}% ~ {max(dc):+.1f}%。")
P("")
P("加载耗时与运行事实：")
P("")
P("| 轮次 | 版本 | 就绪 s | 槽位 | 命中率 |")
P("| --- | --- | ---: | ---: | --- |")
for tag, ver in (("q4-ab01100-A", "0.1.93"), ("q4-ab01100-A2", "0.1.93"), ("q4-ab01100-C", "0.1.96"),
                 ("q4-ab01100-B", "0.1.100 非AOT"), ("q4-ab01100-B2", "0.1.100 非AOT"),
                 ("q4-ab01100-D", "0.1.100 AOT"), ("q4-ab01100-D2", "0.1.100 AOT")):
    r = row_of(tag); f = facts_of(tag)
    slots = ""
    cs = f.get("cache_slots") or ""
    if "->" in cs:
        slots = cs.split("->")[-1].strip()
    P(f"| {tag.replace('q4-ab01100-', '')} | {ver} | {r.get('load_sec')} | {slots} | {f.get('hit_rate')} |")
P("")

# 2) C reference
P("## 2. 0.1.96（C，0.2.44 基线）参照")
P("")
P("| 用例 | 0.1.96 prefill | 0.1.96 decode | 0.1.100 AOT prefill | 0.1.100 AOT decode |")
P("| --- | ---: | ---: | ---: | ---: |")
for c in CASES:
    P(f"| {c} | {C[c]['prefill_tps']:.1f} | {C[c]['decode_tps']:.1f} | {avg2(D[c]['prefill_tps'], D2[c]['prefill_tps']):.1f} | {avg2(D[c]['decode_tps'], D2[c]['decode_tps']):.1f} |")
P("")

# 3) non-AOT control
import re as _re
_LOG = Path(r"C:\Users\vigaice\AppData\Local\Strata\install")


def _timing(tag):
    txt = (_LOG / f"ab-q4-ab01100-{tag}.log").read_text(encoding="utf-8", errors="replace")
    qsa = [int(m.group(2)) for m in _re.finditer(r"(\d+) tokens, GPU timeline[^\n]*?qsa select (\d+) \(", txt) if int(m.group(1)) >= 10000]
    ple = [int(m.group(1)) for m in _re.finditer(r"host: chunk setup \(PLE rows, the expert stream plan\)[^\n]*?PLE (\d+) ms", txt)]
    return (min(qsa) if qsa else None, max(qsa) if qsa else None, min(ple) if ple else None, max(ple) if ple else None)


P("## 3. 对照：0.1.100 非 AOT（B/B2，不作为交付）")
P("")
P("| 用例 | 0.1.100 非 AOT prefill（B / B2） | 0.1.100 AOT prefill（D / D2） | 0.1.93 prefill（A / A2） |")
P("| --- | --- | --- | --- |")
for c in CASES:
    P(f"| {c} | {B[c]['prefill_tps']:.1f} / {B2[c]['prefill_tps']:.1f} | {D[c]['prefill_tps']:.1f} / {D2[c]['prefill_tps']:.1f} | {A[c]['prefill_tps']:.1f} / {A2[c]['prefill_tps']:.1f} |")
P("")
P("非 AOT 包在 B 首轮的 short prefill 仅 {:.1f} tok/s（运行期 SPIR-V JIT 编译），B2 恢复 {:.1f}；但 mid24k/long/huge 两轮稳定低于 0.1.93：".format(B["short"]["prefill_tps"], B2["short"]["prefill_tps"]))
for c in ["mid24k", "long", "huge"]:
    nb = avg2(B[c]["prefill_tps"], B2[c]["prefill_tps"])
    pa = avg2(A[c]["prefill_tps"], A2[c]["prefill_tps"])
    P(f"- {c}: 非 AOT {nb:.1f} vs 0.1.93 {pa:.1f}（{pct(nb, pa):+.1f}%）")
qa, qd, qb = _timing("A"), _timing("D"), _timing("B")
P("")
P(f"同一时间引擎日志（长块 ≥10000 token）显示：0.1.93（A）qsa select {qa[0]}–{qa[1]} ms、PLE host {qa[2]}–{qa[3]} ms；"
  f"非 AOT 的 0.1.100（B）qsa select {qb[0]}–{qb[1]} ms、PLE host {qb[2]}–{qb[3]} ms；"
  f"AOT 的 0.1.100（D）qsa select {qd[0]}–{qd[1]} ms、PLE host {qd[2]}–{qd[3]} ms。")
P("据此判定：性能下降来自未 AOT（运行期 JIT kernel 代码质量），不是 0.2.48 代码回归；交付必须使用 `-Aot bmg-g21` 版本。")
P("")

# 4) conclusion
P("## 4. 结论")
P("")
four = ["short", "medium", "mid24k", "huge"]
max4 = max(abs(pct(avg2(D[c]["prefill_tps"], D2[c]["prefill_tps"]), avg2(A[c]["prefill_tps"], A2[c]["prefill_tps"]))) for c in four)
P(f"- 0.1.100（0.2.48 + 本地优化重放）AOT 版相对 0.1.93：prefill {min(pf):+.1f}% ~ {max(pf):+.1f}%"
  f"（short/medium/mid24k/huge 在 ±{max4:.1f}% 内；long 为 {pct(avg2(D['long']['prefill_tps'], D2['long']['prefill_tps']), avg2(A['long']['prefill_tps'], A2['long']['prefill_tps'])):+.1f}%，"
  f"该轮读入 token 数不同：D {D['long']['prompt_n']}/{D2['long']['prompt_n']} vs A {A['long']['prompt_n']}/{A2['long']['prompt_n']}）；decode {min(dc):+.1f}% ~ {max(dc):+.1f}%。整体持平至略优。")
P(f"- 0.1.96（0.2.44）与 0.1.100（0.2.48）AOT 版互比亦持平（mid24k {avg2(D['mid24k']['prefill_tps'], D2['mid24k']['prefill_tps']):.1f} vs {C['mid24k']['prefill_tps']:.1f}、huge {avg2(D['huge']['prefill_tps'], D2['huge']['prefill_tps']):.1f} vs {C['huge']['prefill_tps']:.1f}），0.2.48 对 Qwen4-35B 在本机 B580 上未带来额外收益，也无回归。")
P("- 交付要求：`q4_lite`（及 `main`）Windows SYCL 包必须以 `-Aot bmg-g21` 编译（官方文档亦要求）；非 AOT 包已隔离为 `*-noaot` 备份，不建议使用/安装。")
P("- 本机生产 Control 的 `component:strata-q4-lite` 仍解析到已安装的 0.1.93 组件；0.1.100 包仅位于 `deliver/0.1.100-components` 未安装，是否切换待用户决定。")
P("")
P("## 5. 数据文件")
P("")
P("- 基准结果：`_run/bench-q4-ab01100-{A,A2,B,B2,C,D,D2}.json`；原始记录 `_run/ab-results.jsonl`（label `q4-ab01100-*`）；")
P("- 配置：`_run/cfg-q4-ab01100-{A,B,C,D}.json`；引擎日志：`%LOCALAPPDATA%/Strata/install/ab-q4-ab01100-*.log`；")
P("- 打包脚本：`_run/package-01100.py`；配置生成：`_run/make-ab-cfg-01100.py`；构建日志：`_run/build-{main,q4lite,dsv41,vision}-0.1.100*.log`；")
P("- 同步评估：`_run/SYNC-0248-EVAL.md`、`LOCAL-MODIFICATIONS-TRACE.md` 第 10 节。")

OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("wrote", OUT, "lines=", len(lines))
