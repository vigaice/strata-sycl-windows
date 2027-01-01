# -*- coding: utf-8 -*-
"""为 0.1.93 vs 0.1.100 DeepSeek-V4.1 A/B 派生配置（sweep-dsv41.py 使用）。

A = 已安装的 0.1.93 dsv41 组件；B = deliver 0.1.100 AOT 包。
"""
import json
import os
from pathlib import Path

ROOT = Path(r"D:\Desktop\strata")
LOCAL = Path(os.environ["LOCALAPPDATA"]) / "Strata" / "components"
DELIVER = ROOT / "deliver" / "0.1.100-components" / "components"
OUT = ROOT / "_run"
COMP = "shapes/dsv41/engine"
EXE = "strata-dsv41.exe"

prod = json.loads(Path(r"E:\AI\strata-deepseek41-iq1_s.json").read_text(encoding="utf-8-sig"))
for side, base, ver in (("A", LOCAL, "0.1.93"), ("B", DELIVER, "0.1.100")):
    cfg = json.loads(json.dumps(prod))
    cfg["exe"] = (base / COMP / f"{ver}-windows-x86_64-sycl" / EXE).as_posix()
    name = f"ab01100-{side}"
    cfg["log"] = (OUT / f"dsv41-{name}-engine.log").as_posix()
    dst = OUT / f"cfg-dsv41-{name}.json"
    dst.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"写出 {dst.name}: exe={cfg['exe']} log={cfg['log']}")
