# -*- coding: utf-8 -*-
"""把 strata-nemochonk（Mistral 5 Nano）的 SYCL 构建产物打成客户端可识别的形状引擎组件包。

用法：
    python _run/package-nemochonk-01100.py            # 仅打包并校验
    python _run/package-nemochonk-01100.py --install  # 同时安装到本机 components/shapes/nemochonk

输出目录：deliver/0.1.100-components/components/shapes/nemochonk/engine/0.1.100-windows-x86_64-sycl
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(r"D:\Desktop\strata")
REPO = ROOT / "Strata"
VERSION = "0.1.100"
ARCH = "bmg-g21"
TARGET = "nemochonk"
ENTRY = "strata-nemochonk.exe"
ONEAPI = Path(r"C:\Program Files (x86)\Intel\oneAPI")
PY = sys.executable

RUNTIME_DLLS = [
    "sycl-jit.dll", "umf.dll", "ur_adapter_level_zero.dll",
    "ur_adapter_level_zero_v2.dll", "ur_loader_shared.dll",
    "libhwloc-15.dll", "libiomp5md.dll", "libimalloc.dll",
]


def run(cmd, env=None):
    print("+", " ".join(str(c) for c in cmd), flush=True)
    r = subprocess.run([str(c) for c in cmd], env=env)
    if r.returncode != 0:
        raise SystemExit(f"命令失败（退出码 {r.returncode}）：{cmd[0]}")


def make_stage(build_dir: Path, stage_dir: Path) -> None:
    """组装 stage：入口 exe + 运行时 DLL + 许可 + BUILD.json。"""
    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    stage_dir.mkdir(parents=True)
    (stage_dir / "licenses").mkdir()

    exe = build_dir / ENTRY
    if not exe.exists():
        raise SystemExit(f"缺少必需程序：{exe}")
    shutil.copy2(exe, stage_dir / ENTRY)
    print(f"  {ENTRY}: {exe.stat().st_size} B", flush=True)

    for name in RUNTIME_DLLS:
        src = build_dir / name
        if not src.exists():
            src = ONEAPI / "2026.2" / "bin" / name
        if src.exists():
            shutil.copy2(src, stage_dir / name)
        else:
            print(f"  [警告] 未找到运行时 DLL：{name}", flush=True)

    lic = REPO / "LICENSE"
    if lic.exists():
        shutil.copy2(lic, stage_dir / "licenses" / "LICENSE-strata.txt")

    rec = {
        "source": "_run/package-nemochonk-01100.py",
        "backend": "sycl",
        "platform": "windows-x86_64",
        "version": VERSION,
        "geometry": TARGET,
        "shape": TARGET,
        "archs": [ARCH],
        "cpu_isa": "avx2",
        "compiler": "2026.2",
        "signed": False,
        "vision": "cpu (Pixtral encoder compiled into the ncsy engine; INFO images=1)",
    }
    (stage_dir / "BUILD.json").write_text(json.dumps(rec, indent=2), encoding="utf-8")


def package_one(out_root: Path, install: bool, build_dir: Path) -> Path:
    stage_dir = REPO / "_stage" / f"0.1.100-{TARGET}"
    out_dir = out_root / "components" / "shapes" / TARGET / "engine"
    out_dir.mkdir(parents=True, exist_ok=True)
    make_stage(build_dir, stage_dir)

    env = os.environ.copy()
    env["PYTHONPATH"] = str(REPO / "terminal")
    pk = REPO / "tools" / "packaging" / "package_engine.py"
    cmd = [
        PY, pk, "--src", stage_dir, "--backend", "sycl",
        "--platform", "windows-x86_64", "--version", VERSION,
        "--out", out_dir, "--arch", ARCH, "--entrypoint", ENTRY,
        "--shape", TARGET,
        "--build-id", "0ad1f3d24-sycl2026.2",
        "--include", "licenses/*",
    ]
    vc_redist = Path(r"C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Redist\MSVC")
    vc_dirs = sorted(vc_redist.glob("*/x64/Microsoft.VC143.CRT")) if vc_redist.exists() else []
    for d in [
        ONEAPI / "2026.2" / "bin",
        ONEAPI / "compiler" / "2026.2" / "bin",
        ONEAPI / "tbb" / "2026.2" / "bin",
        ONEAPI / "tcm" / "1.6" / "bin",
        *vc_dirs,
    ]:
        if d.exists():
            cmd += ["--search", d]

    run(cmd, env=env)
    folder = out_dir / f"{VERSION}-windows-x86_64-sycl"
    if not folder.exists():
        raise SystemExit(f"未生成版本目录：{folder}")
    run([PY, pk, "--verify", folder], env=env)
    run([PY, REPO / "tools" / "packaging" / "binary_deps.py", folder], env=env)

    manifest = json.loads((folder / "engine-component.json").read_text(encoding="utf-8"))
    print(f"[{TARGET}] id={manifest['id']} files={len(manifest['files'])} "
          f"signature={manifest['signature']} -> {folder}", flush=True)

    if install:
        dst_root = Path(os.environ["LOCALAPPDATA"]) / "Strata" / "components" / "shapes" / TARGET / "engine"
        dst = dst_root / folder.name
        if dst.exists():
            shutil.rmtree(dst)
        dst_root.mkdir(parents=True, exist_ok=True)
        shutil.copytree(folder, dst)
        print(f"[{TARGET}] 已安装到 {dst}", flush=True)
    return folder


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(ROOT / "deliver" / "0.1.100-components"))
    ap.add_argument("--build-dir", default=str(REPO / "build-0.1.100-nemochonk"))
    ap.add_argument("--install", action="store_true")
    a = ap.parse_args()
    package_one(Path(a.out), a.install, Path(a.build_dir))


if __name__ == "__main__":
    main()
