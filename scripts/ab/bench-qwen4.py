"""Qwen4-35B-A3B / UD-IQ4_XS 在 Strata SYCL 上的测速 + A/B 实验台。

服务端在每个响应里直接给出 timings（prompt_n / prompt_per_second / predicted_n /
predicted_per_second），比本地按 chunk 计数准。输出可能落在 content 或
reasoning_content（推理模型），两处都收。

用法：
  python bench-qwen4.py short                 # 单个内置用例
  python bench-qwen4.py suite                 # A/B 标准套件（decode + prefill + 24k）
  python bench-qwen4.py suite --host http://127.0.0.1:12400
  python bench-qwen4.py suite --json out.json # 结果落盘（供汇总脚本读）
"""
import json
import os
import sys
import time
import urllib.request

HOST = os.environ.get("STRATA_BENCH_HOST", "http://100.74.0.79:12346")
KEY_PATH = r"E:\AI\vg-api-key.txt"
MODEL = os.environ.get("STRATA_BENCH_MODEL", "qwen4-35b-a3b-ud-iq4_xs")  # 默认保持原值，跨模型对比时用环境变量覆盖


def key() -> str:
    try:
        with open(KEY_PATH, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def run(prompt: str, n_predict: int, label: str, temperature: float = 0.0,
        quiet: bool = False) -> dict:
    body = {
        "model": MODEL,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": n_predict,
        "temperature": temperature,
        "stream": False,
    }
    req = urllib.request.Request(
        HOST + "/v1/chat/completions",
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + key()},
        method="POST",
    )
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=7200) as r:
        d = json.loads(r.read().decode("utf-8"))
    wall = time.perf_counter() - t0
    t = d.get("timings") or {}
    msg = ((d.get("choices") or [{}])[0].get("message") or {})
    text = msg.get("content") or ""
    think = msg.get("reasoning_content") or ""
    sample = (think or text).strip().replace("\n", " ")[:120]

    if not quiet:
        print(f"\n=== {label} ===")
        print(f"  prompt tokens   : {t.get('prompt_n')}")
        print(f"  输出 tokens     : {t.get('predicted_n')}")
        ps = t.get("prompt_per_second")
        ds = t.get("predicted_per_second")
        print(f"  prefill         : {ps:.1f} tok/s  ({t.get('prompt_ms', 0) / 1000:.2f} s)"
              if ps else "  prefill         : -")
        print(f"  解码            : {ds:.2f} tok/s  ({t.get('predicted_ms', 0) / 1000:.2f} s)"
              if ds else "  解码            : -")
        print(f"  端到端墙钟      : {wall:.2f} s")
        print(f"  缓存命中        : {t.get('cache_n')} tokens")
        if t.get("draft_n"):
            print(f"  投机采样        : draft {t.get('draft_n')} / accepted {t.get('draft_n_accepted')}")
        print(f"  样例输出        : {sample!r}")

    return {
        "label": label,
        "prompt_n": t.get("prompt_n"),
        "predicted_n": t.get("predicted_n"),
        "prefill_tps": ps,
        "decode_tps": ds,
        "draft_n": t.get("draft_n"),
        "draft_acc": t.get("draft_n_accepted"),
        "cache_n": t.get("cache_n"),
        "wall": wall,
        "sample": sample[:60],
    }


CASES = {
    "short": ("用三句话说明什么是 GPU 的显存带宽，以及它为什么影响大模型推理速度。", 200, "短上下文"),
    "gen": ("写一段 300 字左右的说明，解释为什么 MoE 模型在小显存显卡上仍然可以跑得动。", 320, "生成速度（长输出）"),
    "medium": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 150
               + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 64, "中等上下文（约 3k prompt）"),
    "mid24k": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 1200
               + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 64, "24k 上下文"),
    "long": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 1500
             + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 64, "长上下文（约 30k prompt）"),
    "huge": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 6000
             + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 48, "超大上下文（约 100k prompt）"),
    # 2026-12-07 新增：16000 次重复约 25.6 万 token，用于 256K 上下文实测。
    # 输出压到 32 token，给 max-context 262144 留出余量。
    "ctx256k": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 16000
             + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 32, "256K 上下文"),
    # 2026-12-07 追加：10500 次重复约 16.8 万 token，与 ctx256k 同条件对比 172032 上限。
    "ctx168k": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 10500
             + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 32, "168K 上下文"),
    # 2026-12-07 追加：32000 次重复约 51.2 万 token，用于 512K 上下文实测。
    "ctx512k": ("机器学习模型的推理性能取决于显存带宽、专家路由命中率与量化格式。" * 32000
             + "\n\n以上均为填充文字。请用一句话概括它们的共同主题。", 32, "512K 上下文"),
}

SUITE = ["medium", "short", "gen", "mid24k"]


def main() -> None:
    global HOST
    argv = sys.argv[1:]
    host_override = None
    out_path = None
    cases_override = None
    rest = []
    i = 0
    while i < len(argv):
        if argv[i] == "--host":
            host_override = argv[i + 1]
            i += 2
        elif argv[i] == "--json":
            out_path = argv[i + 1]
            i += 2
        elif argv[i] == "--cases":
            cases_override = [c.strip() for c in argv[i + 1].split(",") if c.strip()]
            i += 2
        else:
            rest.append(argv[i])
            i += 1

    if host_override:
        HOST = host_override.rstrip("/")

    which = rest[0] if rest else "short"
    if cases_override:
        names = cases_override
    else:
        names = SUITE if which == "suite" else [which]

    results = []
    for name in names:
        if name in CASES:
            prompt, n, label = CASES[name]
        else:
            prompt, n, label = which, 200, "自定义 prompt"
        r = run(prompt, n, label)
        r["case"] = name
        results.append(r)
        # 相邻用例之间留点时间，避免上一个请求的 checkpoint 干扰下一个
        time.sleep(0.5)

    print("\n--- 汇总 ---")
    for r in results:
        pf = f"{r['prefill_tps']:.0f}" if r["prefill_tps"] else "-"
        dc = f"{r['decode_tps']:.1f}" if r["decode_tps"] else "-"
        print(f"  {r['case']:<8} prompt={r['prompt_n']:>7}  prefill={pf:>6} tok/s  decode={dc:>6} tok/s")

    if out_path:
        with open(out_path, "w", encoding="utf-8") as f:
            json.dump(results, f, ensure_ascii=False, indent=2)
        print(f"  已写入 {out_path}")


if __name__ == "__main__":
    main()
