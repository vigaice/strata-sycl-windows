#!/usr/bin/env python3
"""把 Windows SYCL 包所需的 Inkling 支持补丁应用到已安装的 Strata Control。

背景：官方 Control 假定 Windows 原生包永远不会带 Inkling 引擎，四处判断都写死了。
本机装了自编的 strata-inkling（shape inkling2）之后，这些判断需要改成"看本地是否真有组件"。

用法：
    python apply-inkling-patches.py              # 应用（已在的跳过）
    python apply-inkling-patches.py --dry-run    # 只报告会改什么
    python apply-inkling-patches.py --restore    # 从 *.orig 备份还原

客户端每升级一次 Control，整个 control 目录会被替换，补丁随之丢失，需要重跑本脚本。
脚本用锚点文本匹配定位，Control 改动过这些位置时会明确报告"未匹配"，不会静默改坏。
"""
from __future__ import annotations

import argparse
import io
import os
import py_compile
import re
import shutil
import sys
from pathlib import Path

CONTROL = Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "Strata" / "control"
PATCH_DIR = Path(__file__).resolve().parent
SNIPPETS = PATCH_DIR / "snippets"
MARK = "STRATA_WINDOWS_PATCH"


def snippet(text: str) -> str:
    """展开 @SNIPPET:文件名@：长代码块单独放 snippets/，避免脚本和已装文件各写一份而走样。"""
    def repl(m: re.Match) -> str:
        return (SNIPPETS / m.group(1)).read_text(encoding="utf-8").rstrip("\n")
    return re.sub(r"@SNIPPET:([\w.\-]+)@", repl, text)


# (相对 control 的文件, 是否已打标记, 原文, 新文)  —— 换行由脚本按文件实际行尾拼接
PATCHES: list[tuple[str, str, str, str]] = [
    (
        "sycl/setup_windows.py",
        "def unsupported_family(family: str | None) -> bool:\n    # STRATA_WINDOWS_PATCH",
        """def unsupported_family(family: str | None) -> bool:
    return (family in S.OWN_PATH_FAMILIES or family in S.HY4_FAMILIES or family in S.INKLING_FAMILIES
            or family in ("nvfp4", "gyro"))""",
        """def unsupported_family(family: str | None) -> bool:
    # STRATA_WINDOWS_PATCH: a Windows build of the Inkling engine (strata-inkling, shape inkling2) makes that
    # family runnable here; the stock rule assumed the native package never ships one.
    if family in S.INKLING_FAMILIES:
        try:
            from strata_control import shape_engine
            return shape_engine.find(shape_engine.INKLING_SHAPE, full=False) is None
        except Exception:
            return True
    return (family in S.OWN_PATH_FAMILIES or family in S.HY4_FAMILIES
            or family in ("nvfp4", "gyro"))""",
    ),
    (
        "sycl/setup_windows.py",
        "level_zero:{card.get('sycl_index'",
        """    env.update({"ONEAPI_DEVICE_SELECTOR": f"level_zero:{card['sycl_index']}",""",
        """    env.update({"ONEAPI_DEVICE_SELECTOR": f"level_zero:{card.get('sycl_index', card.get('index', 0))}",""",
    ),
    (
        "sycl/setup_windows.py",
        "def native_card() -> dict:",
        """    chosen = {}
    def hip_card(eng, gpu, listed):""",
        """    chosen = {}
    def native_card() -> dict:
        # STRATA_WINDOWS_PATCH: a shape engine (strata-inkling) goes through shape_engine_step, which never reaches
        # control_engine_step, so `chosen` can still be empty when the run config is written.
        card = dict(chosen) if chosen else (dict(cards[0]) if cards else {})
        card.setdefault("sycl_index", card.get("index", 0))
        return card
    def hip_card(eng, gpu, listed):""",
    ),
    (
        "sycl/setup_windows.py",
        "to_native(cfg, native_card())",
        "        return write_setup_config(cfg_path, to_native(cfg, chosen), *args, **kwargs)",
        "        return write_setup_config(cfg_path, to_native(cfg, native_card()), *args, **kwargs)",
    ),
    (
        "sycl/setup_windows.py",
        "cfg = to_native(cfg, native_card())",
        """        cfg = to_native(cfg, chosen)
        S.write_config(Path(cfg_path), cfg)""",
        """        cfg = to_native(cfg, native_card())
        S.write_config(Path(cfg_path), cfg)""",
    ),
    (
        "strata_control/shape_engine.py",
        'if have:\n            try:\n                exe = find(shape, components, full=False, title=title).exe',
        """    if result["status"] == "none-for-this-pc":
        emit(result["note"])
        return None""",
        """    if result["status"] == "none-for-this-pc":
        # STRATA_WINDOWS_PATCH: an engine built by hand (strata-inkling for Windows) never appears in the feed;
        # an installed, verified component keeps working when the feed has nothing for this PC.
        if have:
            try:
                exe = find(shape, components, full=False, title=title).exe
                emit(f"Using the {name} engine installed here ({have}): the update feed has no newer one for this PC.")
                return exe
            except ec.EngineMissing:
                pass
        emit(result["note"])
        return None""",
    ),
    (
        "setup.py",
        "data, _ = data_folder_for(a)     # not the data folder",
        """def inkling_folder(a) -> Path:
    if getattr(a, "gguf_dir", None):
        p = Path(a.gguf_dir)
        return p.parent if p.is_file() else p
    return Path(getattr(a, "models_dir", None) or (home() / "models")) / inkling_family.FAMILY""",
        """def inkling_folder(a) -> Path:
    if getattr(a, "gguf_dir", None):
        p = Path(a.gguf_dir)
        return p.parent if p.is_file() else p
    models = getattr(a, "models_dir", None)
    if not models:                       # STRATA_WINDOWS_PATCH: under STRATA_CONTROL_INSTALL home() is the install folder,
        data, _ = data_folder_for(a)     # not the data folder: <data>/models is where the files actually are.
        models = Path(data) / "models"
    return Path(models) / inkling_family.FAMILY""",
    ),
    (
        "setup.py",
        "the name the engine reads",
        '        ok("images: " + ("on (Inkling-2-Mini-Vision.strata, 0.64 GB lossless BF16)" if vision else "off"))',
        '        ok("images: " + (f"on ({inkling_family.VISION_FILE}, 0.64 GB lossless BF16)" if vision else "off"))   # STRATA_WINDOWS_PATCH: the name the engine reads',
    ),
    (
        "strata_control/inkling_family.py",
        "the 16 KiB-aligned shard (Vision-v2)",
        'VISION_FILE = "Inkling-2-Mini-Vision.strata"',
        """# STRATA_WINDOWS_PATCH: the 0.1.70 engine reads the 16 KiB-aligned shard (Vision-v2); Control 0.1.69 still named
# the 0.2.22 file, so a Windows build passes --vision a name setup then went looking for on the network.
VISION_FILE = "Inkling-2-Mini-Vision-v2.strata\"""",
    ),
    (
        "strata_control/inkling_family.py",
        '"Inkling-2-Mini-Vision-v2.strata": (636_551_168',
        '    VISION_FILE: (636_526_592, "6589eff47f9c20bc3a032faa3d449f10bf4f04a84cc6b2ee8a44d51d2b6fc677"),',
        """    "Inkling-2-Mini-Vision-v2.strata": (636_551_168, "34a176505276729b58744fc9ee40a5005bbff9a590d8e1f7dbe82baf33ef07d5"),
    "Inkling-2-Mini-Vision.strata": (636_526_592, "6589eff47f9c20bc3a032faa3d449f10bf4f04a84cc6b2ee8a44d51d2b6fc677"),   # the 0.2.22 name: still accepted where an install has it""",
    ),
    (
        "tools/strata_mcp.py",
        "always name the data folder: setup reads its own settings file",
        """        for flag, v in (("--kv", kv), ("--gpu", gpu), ("--gpus", gpus), ("--low-ram", low_ram), ("--port", port),
                        ("--data-dir", str(target) if data_dir else None)):""",
        """        for flag, v in (("--kv", kv), ("--gpu", gpu), ("--gpus", gpus), ("--low-ram", low_ram), ("--port", port),
                        # STRATA_WINDOWS_PATCH: always name the data folder: setup reads its own settings file, which under the
                        # app is not the one the page showed, so the model folder would be worked out as <install>\\models.
                        ("--data-dir", str(target))):""",
    ),
    (
        "sycl/setup_windows.py",
        "SYCL_KV_BUFFERS_GIB = 1.34",
        """def to_native(cfg: dict, card: dict) -> dict:
    out = dict(cfg)
    out["backend"] = "sycl\"""",
        """@SNIPPET:inkling_sycl_fit.py@


def to_native(cfg: dict, card: dict) -> dict:
    out = dict(cfg)
    out["backend"] = "sycl\"""",
    ),
    (
        "sycl/setup_windows.py",
        "inkling_sycl_fit(out, card)",
        """        else:
            out.pop(key, None)
    return out""",
        """        else:
            out.pop(key, None)
    inkling_sycl_fit(out, card)          # STRATA_WINDOWS_PATCH: a plan that counted on host K/V does not start here
    return out""",
    ),
]


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", newline="")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8", newline="")


def apply(dry_run: bool) -> int:
    if not CONTROL.is_dir():
        print(f"找不到已安装的 Control：{CONTROL}")
        return 2
    changed_files: set[Path] = set()
    failed: list[str] = []
    for rel, marker, old, new in PATCHES:
        path = CONTROL / rel
        if not path.is_file():
            failed.append(f"{rel}: 文件不存在")
            continue
        text = read(path)
        nl = "\r\n" if "\r\n" in text else "\n"
        old, new = snippet(old), snippet(new)
        if marker.replace("\n", nl) in text:
            print(f"  已应用  {rel}  {marker[:48]}")
            continue
        target = old.replace("\n", nl)
        if target not in text:
            failed.append(f"{rel}: 锚点未匹配（Control 可能已改过这段）\n        锚点: {old.splitlines()[0][:70]}")
            continue
        if dry_run:
            print(f"  将修改  {rel}  {marker[:48]}")
            continue
        backup = PATCH_DIR / (path.name + ".orig")
        if not backup.exists():
            shutil.copy2(path, backup)
        write(path, text.replace(target, new.replace("\n", nl), 1))
        print(f"  已修改  {rel}  {marker[:48]}")
        changed_files.add(path)

    for path in sorted(changed_files):
        try:
            py_compile.compile(str(path), doraise=True)
            print(f"  编译通过 {path.relative_to(CONTROL)}")
        except py_compile.PyCompileError as exc:
            failed.append(f"{path.name}: 改后语法错误 —— {exc}")

    if failed:
        print("\n以下位置需要人工处理：")
        for f in failed:
            print("  - " + f)
        return 1
    print("\n全部完成。重启 Strata 客户端后生效。")
    return 0


def restore() -> int:
    count = 0
    for name in ("setup_windows.py", "shape_engine.py", "inkling_family.py"):
        backup = PATCH_DIR / (name + ".orig")
        if not backup.is_file():
            continue
        for rel in ("sycl/setup_windows.py", "strata_control/shape_engine.py", "strata_control/inkling_family.py"):
            if Path(rel).name == name:
                shutil.copy2(backup, CONTROL / rel)
                print(f"  已还原  {rel}")
                count += 1
    if not count:
        print("没有可用的 .orig 备份。")
        return 1
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="给已安装的 Strata Control 打 Inkling 支持补丁")
    ap.add_argument("--dry-run", action="store_true", help="只报告，不写文件")
    ap.add_argument("--restore", action="store_true", help="从 .orig 备份还原")
    a = ap.parse_args()
    if a.restore:
        return restore()
    return apply(a.dry_run)


if __name__ == "__main__":
    sys.exit(main())
