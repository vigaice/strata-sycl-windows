# -*- coding: utf-8 -*-
"""为 0.1.93 vs 0.1.100 Qwen4-35B A/B 派生配置：从 E:/AI 生产配置复制，只替换引擎/视觉 exe 与日志路径。

A = 已安装的 0.1.93 q4_lite 组件（%LOCALAPPDATA%/Strata/components）
B = 新构建打包的 0.1.100 q4_lite 组件（D:/Desktop/strata/deliver/0.1.100-components）
用法：python _run/make-ab-cfg-01100.py
"""
import json
import os
from pathlib import Path

ROOT = Path(r"D:\Desktop\strata")
LOCAL = Path(os.environ["LOCALAPPDATA"]) / "Strata" / "components"
DELIVER = ROOT / "deliver" / "0.1.100-components" / "components"
OUT = ROOT / "_run"

PROD = Path(r"E:\AI\strata-qwen4-q6_k_xl.json")
COMP = "shapes/q4_lite/engine"


def engine_path(base: Path, ver: str, exe: str) -> str:
    return (base / COMP / f"{ver}-windows-x86_64-sycl" / exe).as_posix()


prod = json.loads(PROD.read_text(encoding="utf-8-sig"))
for side, base, ver in (("A", LOCAL, "0.1.93"), ("B", DELIVER, "0.1.100")):
    cfg = json.loads(json.dumps(prod))
    cfg["exe"] = engine_path(base, ver, "strata.exe")
    cfg["log"] = str(OUT / f"q4-ab01100-{side}-engine.log")
    if isinstance(cfg.get("vision"), dict):
        vis = engine_path(base, ver, "strata-vision.exe")
        cfg["vision"]["exe"] = vis
        cfg["vision"]["cpu_exe"] = vis
    dst = OUT / f"cfg-q4-ab01100-{side}.json"
    dst.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"写出 {dst.name}: exe={cfg['exe']}")
    if isinstance(cfg.get("vision"), dict):
        print(f"    vision={cfg['vision']['exe']}")
