# -*- coding: utf-8 -*-
"""把 0.1.100 的 Windows SYCL 构建目录打成客户端可识别的引擎组件包。

用法：
    python _run/package-01100.py --target main
    python _run/package-01100.py --target q4_lite
    python _run/package-01100.py --target dsv41
    python _run/package-01100.py --target all --install

输出目录：deliver/0.1.100-components/components/...
 --install 同时复制到本机 %LOCALAPPDATA%/Strata/components/...
（不覆盖已有版本目录；目标已存在时报错退出。）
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
ONEAPI = Path(r"C:\Program Files (x86)\Intel\oneAPI")
PY = sys.executable


def run(cmd, env=None, cwd=None):
    print("+", " ".join(str(c) for c in cmd), flush=True)
    r = subprocess.run([str(c) for c in cmd], env=env, cwd=cwd)
    if r.returncode != 0:
        raise SystemExit(f"命令失败（退出码 {r.returncode}）：{cmd[0]}")


def make_stage(target, build_dir, stage_dir):
    """组装 stage：入口 exe + 按名加载的运行时 DLL + 许可与 BUILD.json。"""
    if stage_dir.exists():
        # 不删除旧目录（环境禁止删除大文件目录），换一个未占用的分阶段目录名
        for i in range(2, 100):
            alt = stage_dir.with_name(f"{stage_dir.name}-r{i}")
            if not alt.exists():
                stage_dir = alt
                break
        else:
            raise SystemExit(f"stage 目录占用过多：{stage_dir}")
    stage_dir.mkdir(parents=True)
    (stage_dir / "licenses").mkdir()

    if target in ("q4_lite", "main"):
        entry = "strata.exe"
        exes = ["strata.exe", "strata-device.exe", "strata-vision.exe"]
    else:
        entry = "strata-dsv41.exe"
        exes = ["strata-dsv41.exe"]

    for name in exes:
        src = build_dir / name
        if not src.exists() and name == "strata-vision.exe":
            # 0.2.48 起 strata-vision 单独在 build-0.1.100-vision 构建
            alt = REPO / "build-0.1.100-vision" / "bin" / "strata-vision-sycl.exe"
            if alt.exists():
                src = alt
        if not src.exists():
            raise SystemExit(f"缺少必需程序：{name}（查找 {build_dir}）")
        shutil.copy2(src, stage_dir / name)
        print(f"  {name}: {src.stat().st_size} B <- {src.name}", flush=True)

    # 运行期按名加载、不进导入表的 DLL：必须平铺在 stage 根
    runtime_dlls = [
        "sycl-jit.dll", "umf.dll", "ur_adapter_level_zero.dll",
        "ur_adapter_level_zero_v2.dll", "ur_loader_shared.dll",
        "libhwloc-15.dll", "libiomp5md.dll", "libimalloc.dll",
    ]
    for name in runtime_dlls:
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
        "source": "_run/package-01100.py",
        "backend": "sycl",
        "platform": "windows-x86_64",
        "version": VERSION,
        "geometry": "flash_next" if target == "main" else target,
        "archs": [ARCH],
        "cpu_isa": "avx2",
        "compiler": "2026.2",
        "signed": False,
        "vision": "own" if target == "dsv41" else "gpu",
    }
    if target != "main":
        rec["shape"] = target
    (stage_dir / "BUILD.json").write_text(json.dumps(rec, indent=2), encoding="utf-8")
    return entry, stage_dir


def component_dir(target):
    """组件在 components/ 下的相对路径。"""
    return "engine" if target == "main" else f"shapes/{target}/engine"


def build_dir_for(target):
    return {
        "main": REPO / "build-0.1.100-main",
        "q4_lite": REPO / "build-0.1.100-q4lite",
        "dsv41": REPO / "build-0.1.100-dsv41",
    }[target]


RUNNER = r'''
import os, pathlib, runpy, sys, time
out = pathlib.Path(sys.argv[1]); name = sys.argv[2]
partial = out / name
# 旧 .partial 不删除（环境禁止删除），改名挪开
for i in range(240):
    if not partial.exists():
        break
    try:
        partial.rename(out / (".stale-" + str(os.getpid()) + "-" + str(i)))
        break
    except PermissionError:
        time.sleep(1)
_orig = pathlib.Path.rename
def _rename(self, target):
    for i in range(240):
        try:
            return _orig(self, target)
        except PermissionError:
            time.sleep(1)
    return _orig(self, target)
pathlib.Path.rename = _rename
sys.argv = sys.argv[3:]
runpy.run_path(sys.argv[0], run_name="__main__")
'''


def run_packager(pk, args, out_dir, env):
    """调用 package_engine，容忍 Windows 上刚写入的 exe 被安全扫描短暂锁定导致的 rename 失败。"""
    partial = f".{VERSION}-windows-x86_64-sycl.partial"
    print("+ [retry-safe]", " ".join(str(a) for a in args), flush=True)
    r = subprocess.run([PY, "-c", RUNNER, str(out_dir), partial, str(pk), *[str(a) for a in args]], env=env)
    if r.returncode != 0:
        raise SystemExit(f"打包失败（退出码 {r.returncode}）")


def package_one(target, out_root, install):
    build_dir = build_dir_for(target)
    stage_dir = REPO / "_stage" / f"0.1.100-{target}"
    out_dir = out_root / "components" / component_dir(target)
    out_dir.mkdir(parents=True, exist_ok=True)
    entry, stage_dir = make_stage(target, build_dir, stage_dir)

    env = os.environ.copy()
    env["PYTHONPATH"] = str(REPO / "terminal")
    pk = REPO / "tools" / "packaging" / "package_engine.py"
    cmd = [
        PY, pk, "--src", stage_dir, "--backend", "sycl",
        "--platform", "windows-x86_64", "--version", VERSION,
        "--out", out_dir, "--arch", ARCH, "--entrypoint", entry,
        "--build-id", "0ad1f3d24-sycl2026.2",
        "--include", "licenses/*",
    ]
    if target != "main":
        cmd += ["--shape", target]
    if target == "q4_lite":
        cmd += ["--include", "strata-device.exe", "--feature", "strata_vision"]
    vc_redist = Path(r"C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Redist\MSVC")
    vc_dirs = sorted(vc_redist.glob("*/x64/Microsoft.VC143.CRT")) if vc_redist.exists() else []
    for d in [
        ONEAPI / "2026.2" / "bin",
        ONEAPI / "compiler" / "2026.2" / "bin",
        ONEAPI / "mkl" / "2026.2" / "bin",
        ONEAPI / "tcm" / "1.6" / "bin",
        *vc_dirs,
    ]:
        if d.exists():
            cmd += ["--search", d]

    run_packager(pk, cmd[2:], out_dir, env)
    folder = out_dir / f"{VERSION}-windows-x86_64-sycl"
    if not folder.exists():
        raise SystemExit(f"未生成版本目录：{folder}")
    run([PY, pk, "--verify", folder], env=env)
    run([PY, REPO / "tools" / "packaging" / "binary_deps.py", folder], env=env)

    manifest = json.loads((folder / "engine-component.json").read_text(encoding="utf-8"))
    print(f"[{target}] id={manifest['id']} files={len(manifest['files'])} "
          f"signature={manifest['signature']} -> {folder}", flush=True)

    if install:
        dst_root = Path(os.environ["LOCALAPPDATA"]) / "Strata" / "components" / component_dir(target)
        dst = dst_root / folder.name
        if dst.exists():
            raise SystemExit(f"安装目录已存在，拒绝覆盖：{dst}")
        shutil.copytree(folder, dst)
        print(f"[{target}] 已安装到 {dst}", flush=True)
    return folder


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--target", choices=["main", "q4_lite", "dsv41", "all"], default="all")
    ap.add_argument("--out", default=str(ROOT / "deliver" / "0.1.100-components"))
    ap.add_argument("--install", action="store_true")
    a = ap.parse_args()
    targets = ["main", "q4_lite", "dsv41"] if a.target == "all" else [a.target]
    for t in targets:
        package_one(t, Path(a.out), a.install)


if __name__ == "__main__":
    main()
