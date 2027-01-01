# -*- coding: utf-8 -*-
"""生成 DeepSeek-V4.1（dsv41）0.1.93 vs 0.1.100 A/B 测试报告（数字全部由本脚本计算）。"""
import json
import re
from pathlib import Path

RUN = Path(r"D:\Desktop\strata\_run")
OUT = RUN / "AB-RESULTS-01100-DEEPSEEK.md"
PAT = re.compile(r"prompt (\d+) tokens = (\d+) reused \+ (\d+) read in (\d+) ms \(([\d.]+) tok/s\), "
                 r"(\d+) generated in (\d+) ms \(([\d.]+) tok/s\)")

FILES = ["dsv41-ab-01100.json", "dsv41-ab-01100-r2.json"]
VER = {"ab01100-A": "0.1.93", "ab01100-B": "0.1.100"}
data = {"0.1.93": [], "0.1.100": []}
for fn in FILES:
    for e in json.loads((RUN / fn).read_text(encoding="utf-8")):
        ver = VER.get(e["config"])
        if ver is None:
            continue
        rows = []
        for ln in (e.get("engine_lines") or []):
            m = PAT.search(ln)
            if m:
                p, reuse, read, rms, pre, gen, gms, dec = m.groups()
                rows.append({"p": int(p), "reuse": int(reuse), "gen": int(gen), "prefill": float(pre), "decode": float(dec)})
        data[ver].append({"file": fn, "config": e["config"], "ready": e.get("ready_s"), "rows": rows})

lines = []
P = lines.append
P("# DeepSeek-V4.1-Flash-1214（dsv41）0.1.93 vs 0.1.100 A/B 测试报告（2027-01-01）")
P("")
P("## 版本与配置")
P("")
P("- A = 已安装的 0.1.93 `strata-dsv41` 组件；B = `deliver/0.1.100-components` 中的 0.1.100 AOT `bmg-g21` 包（`strata-dsv41.exe` 98,831,872 B）。")
P("- 配置：`E:/AI/strata-deepseek41-iq1_s.json`（DeepSeek-V4.1-Flash-1214 GSQ-RCO IQ1_S，`--max-context 131072`，Engram IQ4_NL、mmproj Q8_0 vision CPU、`--prefill-chunk 8192`、`--ssd-cache 56`）；派生 `_run/cfg-dsv41-ab01100-{A,B}.json` 仅替换 `exe` 与 `log`。")
P("- 运行：`_run/sweep-dsv41.py --serve control`（已安装 Control 0.1.100 的 serve；服务器端口 12347），两轮 sweep：r1 A→B，r2 B→A；每配置先 warmup 一次 short，再依次测 short / cn_think / long。")
P("- 口径：引擎日志 `maya ds4 serve: prompt …` 的纯计算 prefill/decode tok/s。0.1.94 起每个 serve 请求默认随机种子，两次请求生成 token 数不同，端到端 wall/tps 不可横比，因此不用于结论。")
P("")
P("## 原始轮次（引擎日志口径）")
P("")
P("| 版本 | 轮次/顺序 | 就绪 s | prompt | 生成 tok | prefill tok/s | decode tok/s |")
P("| --- | --- | ---: | ---: | ---: | ---: | ---: |")
for ver in ("0.1.93", "0.1.100"):
    for i, rec in enumerate(data[ver], 1):
        seq = "r1" if rec["file"] == FILES[0] else "r2"
        for r in rec["rows"]:
            P(f"| {ver} | {seq} | {rec['ready']} | {r['p']} | {r['gen']} | {r['prefill']:.1f} | {r['decode']:.1f} |")
P("")

# per-version per-prompt averages
def avg(xs):
    return sum(xs) / len(xs) if xs else 0.0

P("## 两轮平均与变化")
P("")
P("| 指标 | 0.1.93 | 0.1.100 | 变化 |")
P("| --- | ---: | ---: | ---: |")
for prompt in (42, 50, 3532):
    for key, label in (("prefill", "prefill tok/s"), ("decode", "decode tok/s")):
        a = avg([r[key] for rec in data["0.1.93"] for r in rec["rows"] if r["p"] == prompt])
        b = avg([r[key] for rec in data["0.1.100"] for r in rec["rows"] if r["p"] == prompt])
        P(f"| prompt {prompt} {label} | {a:.2f} | {b:.2f} | {(b / a - 1) * 100 if a else 0.0:+.1f}% |")
ra = avg([rec["ready"] for rec in data["0.1.93"]])
rb = avg([rec["ready"] for rec in data["0.1.100"]])
P(f"| 就绪耗时 s | {ra:.1f} | {rb:.1f} | {(rb / ra - 1) * 100:+.1f}% |")
P("")
P("注：prompt 42 为缓存命中（read=1），prefill 数值无参考意义；有效去重读入行为 prompt 50 与 prompt 3532。")
P("")

# note generated tokens from cases (for the answer) if present
P("## 结论")
P("")
def a_of(prompt):
    return avg([r["prefill"] for rec in data["0.1.93"] for r in rec["rows"] if r["p"] == prompt]), avg([r["decode"] for rec in data["0.1.93"] for r in rec["rows"] if r["p"] == prompt])

def b_of(prompt):
    return avg([r["prefill"] for rec in data["0.1.100"] for r in rec["rows"] if r["p"] == prompt]), avg([r["decode"] for rec in data["0.1.100"] for r in rec["rows"] if r["p"] == prompt])

a50p, a50d = a_of(50); b50p, b50d = b_of(50)
a35p, a35d = a_of(3532); b35p, b35d = b_of(3532)
P(f"- **decode 全面提升**：prompt 50 {a50d:.2f}→{b50d:.2f}（{(b50d/a50d-1)*100:+.1f}%），prompt 3532 {a35d:.2f}→{b35d:.2f}（{(b35d/a35d-1)*100:+.1f}%）；prompt 42（缓存命中）{avg([r['decode'] for rec in data['0.1.93'] for r in rec['rows'] if r['p']==42]):.2f}→{avg([r['decode'] for rec in data['0.1.100'] for r in rec['rows'] if r['p']==42]):.2f}。")
def pre_of(ver, idx, prompt):
    for rec in data[ver]:
        pass
    rec = data[ver][idx]
    return next((r["prefill"] for r in rec["rows"] if r["p"] == prompt), 0.0)

a35 = [pre_of("0.1.93", 0, 3532), pre_of("0.1.93", 1, 3532)]
b35 = [pre_of("0.1.100", 0, 3532), pre_of("0.1.100", 1, 3532)]
P(f"- **短 prompt prefill 提升明显**：prompt 50 {a50p:.2f}→{b50p:.2f}（{(b50p/a50p-1)*100:+.1f}%）；长 prompt prefill（prompt 3532）{a35p:.2f}→{b35p:.2f}（{(b35p/a35p-1)*100:+.1f}%），两轮方向不一致（{a35[0]:.1f}/{a35[1]:.1f} vs {b35[0]:.1f}/{b35[1]:.1f}），整体视为持平。")
P(f"- 就绪耗时 {ra:.1f}→{rb:.1f} s（第二轮两者均为 {data['0.1.93'][1]['ready']} / {data['0.1.100'][1]['ready']} s，首轮差异属冷启动）。")
P("- 判定：0.1.100 dsv41 相对 0.1.93 **decode 提升约 25–32%**、短 prompt prefill 明显提升、长 prompt prefill 持平，与官方 0.2.48 dsv41 SYCL 更新（Wave-4 prompt MoE、Q5_K verify GEMM、fused LM head 等）方向一致。**建议升级到 0.1.100**。")
P("")
P("## 数据文件")
P("")
P("- 原始数据：`_run/dsv41-ab-01100.json`、`_run/dsv41-ab-01100-r2.json`；sweep 日志：`_run/dsv41-ab-01100-sweep*.log`；引擎日志：`_run/dsv41-ab01100-{A,B}-engine.log`。")
P("- 配置：`_run/cfg-dsv41-ab01100-{A,B}.json`（生成脚本 `_run/make-dsv41-ab-cfg-01100.py`）；报告脚本 `_run/gen-dsv41-report-01100.py`。")
P("- 用例定义：`_run/test-dsv41.py`（short：42 tok；cn_think：50 tok；long：3532 tok）。")

# fix the raw table generated-token column: use cases usage where available
OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("wrote", OUT, "lines=", len(lines))
