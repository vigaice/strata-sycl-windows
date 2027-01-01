# -*- coding: utf-8 -*-
"""串行启动多组 DeepSeek-4.1 配置，执行统一负载并汇总性能。"""
import argparse
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import psutil

ROOT = Path(r"D:\Desktop\strata")
TERMINAL = ROOT / "Strata" / "terminal"
# 可选：用已安装的 Control 服务（0.1.92）而非仓库源码，验证新 Control 链路
CONTROL = Path(r"C:\Users\vigaice\AppData\Local\Programs\Strata\control")
SERVE_SRC = TERMINAL            # 由 --serve control 切换到已安装 Control
PY = Path(r"C:\Users\vigaice\AppData\Local\Programs\Strata\control\python\python.exe")
KEY = (Path(r"E:\AI\vg-api-key.txt")).read_text(encoding="utf-8").strip()
PORT = 12347
CASES = ("short", "cn_think", "long")
sys.path.insert(0, str(ROOT / "_run"))
import importlib.util  # noqa: E402
_spec = importlib.util.spec_from_file_location("tdsv41", str(ROOT / "_run" / "test-dsv41.py"))
td = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(td)


def kill_tree(pid):
    try:
        p = psutil.Process(pid)
        for c in p.children(recursive=True):
            try:
                c.kill()
            except psutil.Error:
                pass
        p.kill()
    except psutil.Error:
        pass


READY_TIMEOUT = 1800


def wait_ready(timeout=None):
    if timeout is None:
        timeout = READY_TIMEOUT
    url = f"http://127.0.0.1:{PORT}/v1/models"
    t0 = time.perf_counter()
    while time.perf_counter() - t0 < timeout:
        try:
            req = urllib.request.Request(url, headers={"Authorization": f"Bearer {KEY}"})
            with urllib.request.urlopen(req, timeout=5) as r:
                if r.status == 200:
                    return round(time.perf_counter() - t0, 1)
        except (urllib.error.URLError, TimeoutError, OSError):
            pass
        time.sleep(4)
    return None


def engine_stats(log_path):
    if not log_path.exists():
        return []
    out = []
    for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("maya ds4 serve: prompt") or line.startswith("ds4:"):
            out.append(line)
    return out


def run_one(name):
    cfg = ROOT / "_run" / f"cfg-dsv41-{name}.json"
    eng_log = ROOT / "_run" / f"dsv41-{name}-engine.log"
    srv_log = ROOT / "_run" / f"dsv41-{name}-serve.log"
    env = dict(os.environ)
    env["PYTHONPATH"] = str(SERVE_SRC)
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHONUTF8"] = "1"
    for k, v in (json.loads(cfg.read_text(encoding="utf-8")).get("env") or {}).items():
        env[str(k)] = str(v)
    with srv_log.open("wb") as fout:
        proc = subprocess.Popen(
            [str(PY), str(SERVE_SRC / "serve" / "server.py"), "--engine", "strata",
             "--config", str(cfg), "--host", "127.0.0.1", "--port", str(PORT), "--api-key", KEY],
            stdout=fout, stderr=subprocess.STDOUT, env=env,
        )
        print(f"[{name}] started pid={proc.pid}", flush=True)
        ready = wait_ready()
        print(f"[{name}] ready={ready}s", flush=True)
        res = {"config": name, "ready_s": ready, "cases": {}}
        if ready is None:
            kill_tree(proc.pid)
            return res
        # 预热一轮（与实测负载相同，保证各配置处于同_bits 热态）
        try:
            td.call(PORT, td.CASES["short"], timeout=1200, greedy=True)
        except Exception as e:
            print(f"[{name}] warmup error: {e}", flush=True)
        before = len(engine_stats(eng_log))
        for c in CASES:
            try:
                r = td.call(PORT, td.CASES[c], timeout=1800, greedy=True)
                res["cases"][c] = r
                print(f"[{name}/{c}] wall={r['wall_s']}s tps={r['tps']} "
                      f"gen_tok={r['usage'].get('completion_tokens')} prompt_tok={r['usage'].get('prompt_tokens')} "
                      f"reason_len={len(r['reasoning'])} finish={r['finish_reason']}", flush=True)
            except Exception as e:
                res["cases"][c] = {"error": str(e)}
                print(f"[{name}/{c}] ERROR {e}", flush=True)
        res["engine_lines"] = engine_stats(eng_log)[before:]
        res["setup_lines"] = [l for l in engine_stats(eng_log)[:before] if not l.startswith("maya ds4 serve:")]
        kill_tree(proc.pid)
        time.sleep(3)
        return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("names", nargs="+")
    ap.add_argument("--out", default="dsv41-sweep.json")
    ap.add_argument("--ready-timeout", type=int, default=1800)
    ap.add_argument("--serve", choices=["repo", "control"], default="repo",
                    help="repo=主线源码 serve；control=已安装 Control 0.1.92 的 serve")
    a = ap.parse_args()
    global READY_TIMEOUT
    READY_TIMEOUT = a.ready_timeout
    if a.serve == "control":
        global SERVE_SRC
        SERVE_SRC = CONTROL
    print("serve source:", SERVE_SRC, flush=True)
    all_res = []
    for name in a.names:
        all_res.append(run_one(name))
        (ROOT / "_run" / a.out).write_text(json.dumps(all_res, ensure_ascii=False, indent=2), encoding="utf-8")
    print("saved:", ROOT / "_run" / a.out, flush=True)


if __name__ == "__main__":
    main()
