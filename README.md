# strata-sycl-windows

**English** | [简体中文](README.zh-CN.md)

Strata's inference engine for Intel GPUs on Windows: the SYCL backend built with the MSVC / clang-cl
toolchain, packaged as the engine components the desktop client loads. The 0.1.70 release carries two of
them, one per model family: `strata.exe` for Qwen3.8-Flash-Next and `strata-inkling.exe` for
Inkling-2-Mini.

> **This is a derived branch, not an official release.**
> It carries only the engine subtree of [Niko1221/Strata](https://github.com/Niko1221/Strata) at commit
> `4560d03793482ef367294cfbd86a4df8d5679e72`, plus the Windows port on top. It is not affiliated with,
> endorsed by, or supported by the upstream project. Bug reports about the port belong here; bugs in the
> engine itself belong upstream.

## Why this exists

The upstream SYCL backend is developed and tested on Linux. On Windows the same source needs a different
toolchain (clang-cl in MSVC compatibility mode, a dynamic CRT, no `sysfs`), and two upstream assumptions
about the driver silently break. The result of those breaks was not a build error but a hung card, so
they are worth stating plainly:

- A B580 accepted `--pcie-frac 0.55`, the GPU read pageable host memory, and the first verify window
  hung at layer 0 with the card idle.
- With `--spec` and the MTP layer present, the decode window kept a 20,000-read host bound while the CPU
  served experts, and windows were discarded whenever the CPU pool stalled.

Both are fixed here. The rest is mechanical: POSIX file calls, `sal.h` and `rpcndr.h` macros, the
`/MT` versus `-fsycl` conflict, and the clang-cl spellings of three Intel compiler flags.

## Baseline

| | |
| --- | --- |
| Upstream | `https://github.com/Niko1221/Strata` |
| Commit | `4560d03793482ef367294cfbd86a4df8d5679e72` |
| Upstream date | 2026-11-27 |
| Upstream version | Control 0.1.70 / Terminal 0.2.23 |
| License | MIT (see `LICENSE`) |

The commit that imports the engine is upstream's tree unmodified, and the one after it is the port, so
`git diff 4560d03..HEAD` reads as the port and nothing else. The repository's first commit is the one
GitHub writes when a repository is created; the import replaces the LICENSE template it leaves behind.

## What is here

| Path | |
| --- | --- |
| `engine/` | the engine: all backends, the SYCL kernels, the host runtime, the tests |
| `tools/packaging/` | the packaging tools that build an engine component from the binaries |
| `scripts/` | Windows helper scripts: both builds, runtime DLL collection, oneAPI install |
| `patches/terminal-vision-crt-sse41.patch` | the two `CMakeLists.txt` edits the vision tool needs; that tool lives in `terminal/`, which this branch does not carry |
| `patches/control/` | the client-side patches that make Control 0.1.70 start a locally built Inkling engine |
| `settings/` | launch settings measured on real hardware, starting with the B580 |

### What is deliberately not here

The desktop client (`app/`), the terminal (`terminal/`), and the documentation set (`docs/`) are not
part of this branch. Two consequences worth knowing before you build:

- `tools/packaging/` imports `strata_control` from upstream's `terminal/`, which this branch does not
  carry. See [The `strata_control` dependency](#the-strata_control-dependency) below for what that
  means in practice.
- A few test targets in `engine/cmake/strata_gpu_engine.cmake` reference `terminal/tools/*` (the IQ
  fixture generator, the HIP tuning tools). Those targets only register when the matching backend and
  tests are enabled; the SYCL build does not need them.

## The release: two engine components

The 0.1.70 release is one complete package with two components, because the two model families do not
share a program. A component is what the client installs, signs and starts; `strata-inkling` is a *shape*
engine, which means it lives beside the Strata engine and never replaces it.

| | Strata engine | Inkling engine |
| --- | --- | --- |
| Component id | `strata-engine` | `strata-inkling` (`shape: inkling2`) |
| Entry point | `strata.exe` | `strata-inkling.exe` |
| Beside it | `strata-device.exe`, `strata-vision.exe` | — |
| Runtime | SYCL, oneMKL, TBB, VC | SYCL, VC (no oneMKL) |
| Files in its manifest | 26 | 19 |
| Size on disk | 466.05 MiB | 228.74 MiB |
| Runs | Qwen3.8-Flash-Next (`qwen4exp`) | Inkling-2-Mini (`inkling2`) |

Two models the client offers are deliberately not covered, so that their absence is not read as a
packaging mistake: Qwen3.6-35B-A3B needs the `qwen35moe` family, whose only implementation is CUDA
(`engine/src/qwen35/` holds `.cu` files only), and Tencent Hy4-Flash needs a `strata-hy4` program this
branch does not build. `strata.exe --families` therefore still answers `qwen4exp`, and adding Inkling does
not change it.

### Layout

```
strata-0.1.70-windows-x86_64-sycl-complete\
├─ install.ps1
├─ README.md
├─ NOTICE
└─ components\
   ├─ engine\0.1.70-windows-x86_64-sycl\                       strata-engine
   └─ shapes\inkling2\engine\0.1.70-windows-x86_64-sycl\       strata-inkling
```

`components\` mirrors the client's own component folder, so the two subtrees go where they are:

```powershell
pwsh -File .\install.ps1                 # both components
pwsh -File .\install.ps1 -EngineOnly     # Strata engine only
pwsh -File .\install.ps1 -DryRun         # say what would be written, touch nothing
```

The default target is `%LOCALAPPDATA%\Strata\components`; `-ComponentsDir` overrides it. `strata components
engines` then shows both:

```
Engines on this computer (729 MB in total)

Qwen and other models
  0.1.70         489 MB  sycl          in use, newest

inkling2
  0.1.70         240 MB  sycl          in use, newest
```

The bundle cannot be installed with `strata components install-file`: that command wants a manifest at the
archive root and installs exactly one component. The flat
`strata-engine-0.1.70-windows-x86_64-sycl.zip` on the same release page is the one that command takes.

About 225 MiB of the bundle is the same SYCL runtime shipped twice. That is deliberate: the client puts
only the component's own folder on the library path (`engine_component.package_lib_dirs` accepts that
folder and `BUILD.json` `lib_dirs` that do not climb out with `..`), so two components cannot share one set
of DLLs. A shape engine that borrows the Strata engine's DLLs exits with `0xC0000135` and no message.

### Making the client start it

Installing the component is not enough. Control 0.1.70 assumes that a native Windows package never ships
an Inkling engine, and refuses the model with

```
This model family has no engine in the native Windows Intel package.
```

even when `strata-inkling.exe` sits in `components\shapes\inkling2\engine\0.1.70-windows-x86_64-sycl\`.
Six further mismatches surface once it does start: the model folder resolves to `<install>\models` instead
of the data folder, the vision file is looked up under its 0.2.22 name, and the installer's CUDA-shaped
memory plan is passed to a backend that cannot honour it.

`patches/control/apply-inkling-patches.py` fixes all of it in the client's Python tree — thirteen edits
across five files, each marked `STRATA_WINDOWS_PATCH`. Run it with the client closed, then start the
client:

```powershell
python patches\control\apply-inkling-patches.py --dry-run   # what it would change
python patches\control\apply-inkling-patches.py             # apply
```

A Control update replaces the whole directory and the patches with it, so re-run it afterwards. The
mechanism, the per-edit table and the limits are in
[`patches/control/README.md`](patches/control/README.md).

## The port, in five groups

Every change below is marked `STRATA_WINDOWS_PATCH` in the source, so `git grep STRATA_WINDOWS_PATCH`
lists the whole port with its reasoning inline.

### 1. Toolchain: MSVC, clang-cl, icx

| Change | Why |
| --- | --- |
| `CMAKE_MSVC_RUNTIME_LIBRARY = MultiThreadedDLL` | DPC++ rejects `/MT` together with `-fsycl` |
| `NOMINMAX`, `WIN32_LEAN_AND_MEAN`, `_CRT_SECURE_NO_WARNINGS` | `windows.h` min/max macros break `std::numeric_limits<>::min()` |
| `/fp:precise`, `/Qmkl=sequential` when the frontend is MSVC | clang-cl spellings of `-fp-model=precise` and `-qmkl=sequential` |
| `IntelLLVM` added to the `Clang` checks in `quant.cmake` | the AVX-512 objects need `/clang:-mavx512vnni`; icx reports as `IntelLLVM`, not `Clang` |
| the same check in `engine/src/inkling2/CMakeLists.txt` | same cause, for the Inkling engine's AVX-512 objects (`sk_codecs_avx512.cpp`, `dot_avx512.cpp`, `act_avx512.cpp`) |
| `-ffp-contract=off` on `s2_expert_grouped.dp.cpp` | keep multiply and add rounding separate, as the other backends do |
| `strata-utf8.manifest` linked into `strata.exe` | UTF-8 console output on a non-UTF-8 code page |
| `std::ldexp` replaced by bit-built powers of two in `quant/internal.hpp` | icx 2026.1 leaves the static initializer as a runtime `ldexpf` call and the link fails with `LNK2019: __imp_ldexpf` |
| `#undef OUT` in `verify_kernels.dp.cpp` | `sal.h` defines `OUT`, which collides with `template <bool OUT>` |
| `#undef small` in `generate.cpp` | `rpcndr.h` defines `small`, which collides with a local variable |
| `memmem` shim in `generate.cpp` | not in the MSVC CRT |
| `open`/`pread`/`close` mapped to `_open`/`_lseeki64`+`_read`/`_close` | `gguf_expert_source.cpp` is POSIX-only as written; MSVC has no `ssize_t` |
| `mkdir` mapped to `_mkdir` | same reason, in `prefill.cpp` |

### 2. Two hangs that only appear on Windows

**The PCIe share guard never fired.** Upstream refuses to hand the GPU pageable expert memory when the
kernel driver is `xe`, because xe faults on it. The check reads `intel_gpu_driver()`, which parses
`sysfs` — empty on Windows. A B580 therefore kept the default 0.55 share, the GPU read the pageable
arena, and the first verify window hung at layer 0 with the card idle.

Fixed by asking the device instead of the driver: `intel_gpu_pageable_host_faults()` treats Battlemage
as faulting when no driver name is available. Linux behaviour is unchanged.

**The host wait bound ignored CPU-served experts.** In the no-`sysfs` branch, `spin_bound_for()` looked
only at `long_drafts`. A `--spec` run with the MTP layer present therefore held a 20,000-read bound while
the CPU was serving experts, and discarded the window (`the CPU took 30 ms, longer than the GPU's wait`)
whenever the CPU pool stalled. The bound now keys on `host_waits || long_drafts`, as the `xe` branch
already did.

### 3. A gap the CUDA build hid

`sliced_pin_limit()` in `pinned.dp.cpp` queried the GPU's shared-memory budget through
`cudaGetDeviceProperties()` and a DXGI adapter LUID. SYCL has neither. It now takes the `RAM / 2 - 8 GiB`
fallback that the CUDA build already uses when the budget query fails, rather than compiling a CUDA
runtime call into a SYCL binary.

### 4. Device enumeration for the Windows setup

`strata-device` (`engine/sycl/src/core/device_info_main.cpp`, new) answers a question the CUDA and HIP
builds never had to: which adapter each `ONEAPI_DEVICE_SELECTOR` ordinal names, its VRAM, and the USM
capabilities the expert pools require — as JSON, before a model is loaded. Upstream's `device_main.cpp`
prints the memory plan, which only exists after a model is open. The Windows setup refuses an engine
component without this program, so it ships beside `strata.exe` and `strata-vision.exe`.

### 5. Packaging

`wintrust.dll` and `imagehlp.dll` are added to the Windows system-DLL allowlist in
`tools/packaging/binary_deps.py`. Both are System32 libraries on Windows 10/11, imported by the bundled
`tbb12.dll` and `libiomp5md.dll`; without the entries the dependency check called a correct package
incomplete and `--verify` refused it.

## Build

Requirements: Visual Studio 2022 with the C++ desktop workload, Windows SDK, Intel oneAPI 2026.2 (DPC++
and oneMKL), CMake 3.24+, Ninja.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1
```

The script sets `INCLUDE`/`LIB`/`PATH` itself instead of calling `setvars.bat` or `vcvars64.bat`. That is
deliberate: both shell out to `reg.exe` to locate Visual Studio, and on a machine where `reg.exe` is
blocked by policy the resulting `INCLUDE` is incomplete and the build fails on `crtdbg.h`. Manual paths
produce the same binaries.

Useful switches:

```powershell
# AOT for a specific part instead of JIT SPIR-V (bmg-g21: B580/B570/Pro B60, bmg-g31: Pro B70)
... -File scripts\build-sycl-windows.ps1 -Aot bmg-g21

# pin a oneAPI version and keep its build tree separate
... -File scripts\build-sycl-windows.ps1 -OneApiVersion "2026.2" -BuildDir "build-sycl-2026.2"
```

The defaults are `STRATA_PORTABLE=ON`, `STRATA_SYCL_PARITY=OFF`, JIT, four jobs.

### The Inkling engine

`strata-inkling` is a second, separate CMake project (`engine/src/inkling2`), not a target of `engine/`:
with `STRATA_ENABLE_SYCL=ON` the root project adds `sycl/` and returns, so nothing under `inkling2` is
configured from there.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-inkling-windows.ps1 -OneApiVersion 2026.2 -Jobs 6
```

The core arguments it passes:

```
-S engine/src/inkling2 -G Ninja -DCMAKE_CXX_COMPILER=icx
-DSTRATA_ENABLE_SYCL=ON -DSTRATA_SYCL_NO_ONEMKL=ON
-DSTRATA_SYCL_TARGETS=spir64 -DCMAKE_BUILD_TYPE=Release
```

One source change was needed, and it is part of the port: `engine/src/inkling2/CMakeLists.txt` guarded the
AVX-512 objects with `STREQUAL "Clang"`, while icx reports `IntelLLVM`. Those files were therefore compiled
with `/arch:AVX512` alone and failed on *requires target feature avx512vnni*. The port matches
`Clang|IntelLLVM`, the same correction `quant.cmake` already carries. Inkling links no oneMKL, so its
package needs neither `mkl_*.dll` nor `tbb12.dll`.

## Package

```powershell
# 1. collect the SYCL / MKL runtime beside the executables (app-local deployment)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\package-runtime.ps1

# 2. write the notices for the vendor DLLs that step 1 just copied into build-sycl-windows
python tools\packaging\add_notices.py build-sycl-windows `
    --oneapi "C:\Program Files (x86)\Intel\oneAPI"

# 3. package as an engine component
python tools\packaging\package_engine.py --src build-sycl-windows `
    --backend sycl --version 0.1.70 --platform windows-x86_64 --arch spir64 `
    --out out\engine --include strata-device.exe --include "licenses/*" `
    --search "C:\Program Files (x86)\Intel\oneAPI\2026.2\bin"

# 4. verify: expected "ok (N files, manifest sha256 ...)"
python tools\packaging\package_engine.py --verify out\engine\0.1.70-windows-x86_64-sycl
```

Four arguments are not optional: `--arch spir64` (a SYCL package without an arch is refused),
`--include strata-device.exe` (the vision reader is picked up automatically, the device program is
not), `--include "licenses/*"` and `--search` (the MKL and oneAPI runtime DLLs are not on the default
search path).

Step 2 is there because a Windows package carries Intel's oneAPI runtime and Microsoft's VC runtime
DLLs. Upstream's `add_notices.py` writes `licenses/intel-oneapi.txt` and
`licenses/microsoft-vc-runtime.txt` listing the ones actually held; `package_engine.py` adds the VC one
by itself, the Intel one it does not. Without the `--include` those files never reach the manifest.

An engine component needs `strata.exe`, `strata-device.exe` and `strata-vision.exe` together; the
client refuses a package missing any of the three.

### The Inkling component

Same tool, one extra flag. `--shape inkling2` writes a shape engine's manifest (`id strata-inkling`,
`"shape": "inkling2"`), picks `strata-inkling.exe` as the entry point, and drops the `strata-vision`
requirement, because the Inkling runner reads pictures itself:

```powershell
# 1. collect the SYCL runtime beside strata-inkling.exe
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\package-runtime.ps1 `
    -BuildDir build-inkling-windows

# 2. the notices, into build-inkling-windows
python tools\packaging\add_notices.py build-inkling-windows `
    --oneapi "C:\Program Files (x86)\Intel\oneAPI"

# 3. package as the engine of the inkling2 shape
python tools\packaging\package_engine.py --src build-inkling-windows `
    --backend sycl --version 0.1.70 --platform windows-x86_64 --arch spir64 `
    --shape inkling2 --build-id 4560d0379348-inkling `
    --out out\shapes\inkling2\engine --include "licenses/*" `
    --search "C:\Program Files (x86)\Intel\oneAPI\2026.2\bin"

# 4. verify
python tools\packaging\package_engine.py --verify out\shapes\inkling2\engine\0.1.70-windows-x86_64-sycl
```

`--include "licenses/*"` only reaches files that exist: without step 2 the package carries Microsoft's
notice and nothing about Intel's runtime.

A built 0.1.70 package is attached to the
[releases page](https://github.com/vigaice/strata-sycl-windows/releases) as one complete bundle, so
building is only needed to change something. It is signed with a local key; see *Known limits*.

### The `strata_control` dependency

`package_engine.py` and `feed_tool.py` import `strata_control`, which lives in upstream's `terminal/`
and is not part of this branch. Put it on `PYTHONPATH`:

```powershell
$env:PYTHONPATH = "C:\path\to\upstream\Strata\terminal"
```

An installed Strata's Control directory carries the same package, but only at that install's version.
An older Control lacks `shape_engine` and `package_engine.py` fails on import; the `terminal/` of the
upstream commit this branch is based on is the version that matches.

## Tested configuration

One machine, stated so the numbers are not read as a general claim:

| | |
| --- | --- |
| GPU | Intel Arc B580 (Xe2 / Battlemage), WDDM |
| OS | Windows 11 |
| Toolchain | oneAPI 2026.2, MSVC 14.44, Ninja |
| Model | a Qwen3.8-Flash-Next fine-tune (Swift 1.5), IQ3_S; Inkling-2-Mini SQ-15 |

- **0.1.70**, built and tested on 2026-11-28: `strata-device` lists the B580 with `usm_host` and
  `usm_device` both true in 1.7 s; `strata-vision` encodes the test image in 7–8 s and its output is
  byte-identical to the 0.1.68 build's, so the image path did not move between the two versions;
  `strata.exe` decodes 32 tokens at 24.7 tok/s with 0.724 draft acceptance.
- **Inkling-2-Mini SQ-15 on the same card**, 2026-11-29: `strata-inkling --selfcheck` passes with
  `backend=sycl (Intel(R) Arc(TM) B580 Graphics, 11 GiB, SG16)`, the model loads in 5.34 s with 1913 of
  3072 experts in VRAM (7.07 GiB, 3 slabs) and 1159 served from host USM; prefill 76.2 tok/s, decode
  16.2 tok/s at one slot. 12 GiB does not hold all the experts, so the planner picks its hybrid mode
  (8 AVX2 threads on the host side). That is the documented behaviour for a card of this size, not a
  fault.
- **0.1.68**, 18 consecutive multi-turn runs: peak RSS 48.9 GB, spread across runs 47 MB, no discarded
  windows and no `did not finish within` timeouts. Decode 17.5–42.4 tok/s, tracking draft acceptance
  (0.232–0.703) rather than any defect. Vision, same image: GPU vs CPU RMS 4.8e-4; 3.4e-2 across two
  different images, a 71× separation.
- Both engines run with 14 environment variables and a three-entry `PATH`
  (`component dir;System32;Windows`), i.e. with oneAPI uninstalled. Re-checked on 0.1.70, for
  `strata-inkling` too.

## Settings that work on a B580

The installer's plan for a 12 GiB card is `--max-context 131072 --vram-experts-gb 6.68`, and it does not
start: on SYCL a slot's K/V cache must sit in VRAM whole, 128K needs 5.5 GiB of it, and 6.68 GiB of experts
leaves 3.0 GiB. The plan that works, measured on a B580 with SQ-15:

```
--max-context 65536 --vram-experts-gb 5.20 --ram-experts-gb 6.99 --draft off
```

1416 of 3072 experts in VRAM, 1656 on 8 AVX2 host threads, K/V 2.16 GiB, `DevAlloc` 9.86 GiB of the
11.6 GiB reported. Throughput:

| VRAM experts | Prefill, 1471 tokens | Decode, two-point fit |
| --- | --- | --- |
| 5.90 GiB (instock plan, at 64K) | 76 tok/s | 12.7 tok/s |
| **5.20 GiB** | **115.9 tok/s** | **13.7 tok/s** |
| 4.60 GiB | 114 tok/s | 13.2 tok/s |

Moving experts *off* the card helps here: during prefill the host pool runs beside the GPU instead of
behind it, and 5.20 GiB is the point where that stops paying. Details, the failed 128K attempts, why the
DFlash2 drafter is left off (decode +48%, prefill -55% and unstable) and how to scale the split to another
card are in [`settings/b580-sq15.md`](settings/b580-sq15.md).

## Moving to a newer upstream

This branch starts from a snapshot, not from upstream's history, so `git subtree pull` and
`git merge` have no common ancestor to work from — they would replay the whole engine as new files.
The update is therefore a patch replay, which is why every port change carries the
`STRATA_WINDOWS_PATCH` marker: that marker is what makes the patch identifiable after an update.

```bash
# Git Bash on Windows; the same commands work on Linux and macOS
git remote add upstream https://github.com/Niko1221/Strata.git
git fetch upstream

# 1. keep the port as a patch against the current baseline (the import commit's SHA)
BASELINE=4560d03793482ef367294cfbd86a4df8d5679e72
git diff $BASELINE..HEAD -- engine tools/packaging > ../port.patch
test -s ../port.patch || { echo "port.patch is empty, stop"; exit 1; }

# 2. replace the tree with the new upstream's, wholesale
git worktree add ../upstream upstream/main
rm -rf engine tools/packaging
cp -r ../upstream/engine .
mkdir -p tools && cp -r ../upstream/tools/packaging tools/packaging
cp ../upstream/LICENSE ../upstream/.gitattributes .
git add -A && git commit -m "Re-import engine from upstream <new-sha>"

# 3. replay the port, resolving conflicts in the marked files
git apply --3way ../port.patch
git add -A && git commit -m "Replay the Windows SYCL port onto <new-sha>"
```

Step 2 deletes the working tree before copying, which is why step 1 checks that the patch is not
empty. `device_info_main.cpp` is an added file, so it survives in `port.patch` and comes back in
step 3.

Two things to check after step 3, because they are the ones upstream is most likely to have changed
underneath:

- `intel_gpu_pageable_host_faults()` and `spin_bound_for()` may have been fixed upstream for Windows
  too. If so, drop the local version rather than keeping two answers to one question.
- The `strata-device` target: if upstream grows a Windows-capable device program, use it instead of
  `device_info_main.cpp`.

## Known limits

- **Windows only.** The port compiles elsewhere only by accident; the shims are all under `_WIN32`, but
  nothing here was tested on Linux.
- **No AOT comparison.** An AOT build (`-Aot bmg-g21`) was attempted and the compiler stalled; the
  shipped configuration is JIT SPIR-V.
- **The signature is local, not upstream's.** A locally built component cannot carry the upstream
  signing key, so it is signed with a key generated on this machine and the public half is added to the
  client's trust list (`control\strata_control\update_keys.json`). The client then treats it as signed:
  `strata components engines` reports `signed`, `components use` switches to it, and
  `components install-file` accepts the zip. Two consequences: a Control component update replaces
  `update_keys.json` and the trust has to be added again, and another machine rejects the package
  unless it trusts the same key.
- **Image conversations were not exercised end to end** through the client; the vision program was
  tested on its own.
- **Inkling was tested on one card only**, the B580. Its Intel Arc "FAST" set is switched off on
  Battlemage upstream (`intel_gpu_bmg_g21/g31` is forced to the EXACT set, after the FAST set lost the
  device on an Arc Pro B70), so the B580 runs the exact set: nothing is missing from the results, but
  five optional speedups are not used.
- **The Inkling drafter is off by default, deliberately.** `dflash2.safetensors` ships with the model.
  SYCL builds load it only for `--draft on` (`--draft dspark` looks for `mtp.safetensors`, which the
  SQ-15 download does not contain, and silently leaves drafting off). With it on, decode rises from 13.7
  to 20.3 tok/s but prefill falls from 116 to 27–53 tok/s, so the shipped settings keep it off; see
  [`settings/b580-sq15.md`](settings/b580-sq15.md).
- **The client needs `patches/control`** before it will start a locally built Inkling engine. Without it
  the model page answers "no engine in the native Windows Intel package". Re-apply after a Control update.
- The numbers in *Tested configuration* come from one machine and two models. They are not a benchmark.

## License

MIT. `LICENSE` keeps upstream's copyright notice unchanged and adds one line for this branch's port,
which is what MIT asks of a derived work; `NOTICE` records the baseline commit. "Strata" and the
upstream code are copyright Niko1221 and the Strata contributors.
