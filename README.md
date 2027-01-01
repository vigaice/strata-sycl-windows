# strata-sycl-windows

**English** | [简体中文](README.zh-CN.md)

Strata's inference engine for Intel GPUs on Windows: the SYCL backend built with the MSVC / clang-cl
toolchain, packaged as the engine components the desktop client loads. The **0.1.100 release upgrades
all four engines** (`strata-engine`, `strata-q4-lite`, `strata-dsv41`, `strata-nemochonk`) to the
upstream v0.2.48 baseline, compiles every one with `bmg-g21` AOT, and carries forward the local
Windows port and optimisations.

> **This is a derived branch, not an official release.**
> It carries the engine subtree of [Niko1221/Strata](https://github.com/Niko1221/Strata) at commit
> `0ad1f3d24` (v0.2.48 / Control 0.1.100 / Engine 0.1.100), plus the Windows port and local
> optimisations on top. It is not affiliated with, endorsed by, or supported by the upstream project.
> Reports about the port belong here; bugs in the engine itself belong upstream.

## Baseline

| | |
| --- | --- |
| Upstream | `https://github.com/Niko1221/Strata` |
| Commit | `0ad1f3d24` (synced from `464a7bde8` / v0.2.44; 925 commits, 3747 files) |
| Upstream version | v0.2.48 / Control 0.1.100 / Engine 0.1.100 |
| Toolchain | Intel oneAPI 2026.2, MSVC 14.44, Ninja |
| AOT target | `bmg-g21` (Intel Arc B580 / B570 / Pro B60) |
| License | MIT (see `LICENSE`, `NOTICE`) |

Every upstream upgrade is split into separate commits: import the unmodified engine subtree, replay the
`STRATA_WINDOWS_PATCH`-marked Windows port, replay the local optimisations, then update build scripts and
documentation. `git grep STRATA_WINDOWS_PATCH` lists every port point with its in-source rationale.

## Repository layout

| Path | |
| --- | --- |
| `engine/` | Engine: all backends, SYCL kernels, host runtime, tests |
| `tools/packaging/` | Tools to build engine components from compiler output |
| `scripts/` | Windows build scripts (main / q4_lite / dsv41 / nemochonk / vision), packaging scripts and A/B harness (`scripts/ab/`) |
| `patches/` | CRT/SSE4.1 patch for the vision tool, Control-side Inkling patches |
| `settings/` | Working launch profiles, including Qwen4 / B580 |
| `AB-RELEASE-0100.md` / `AB-RELEASE-0100.zh-CN.md` | Qwen4 and DeepSeek A/B results for the 0.1.100 release |
| `AB-TUNING-0183.md`, `AB-TUNING-qwen4.md` | Historical tuning logs from the 0.1.83 / 0.1.74 era |

The desktop client (`app/`), terminal (`terminal/`) and documentation set (`docs/`) are not part of this
branch. `tools/packaging/` needs `strata_control` from upstream's `terminal/` (the Control directory of an
installed client also provides this package on `PYTHONPATH`).

## 0.1.100 engine components

All four are built with oneAPI 2026.2 + Ninja + `-Aot bmg-g21`, and pass `package_engine.py --verify`
and `binary_deps.py` checks. Manifests are unsigned.

| Component id | Entry executables | exe bytes | Files | Directory size | `engine-component.json` sha256 |
| --- | --- | ---: | ---: | ---: | --- |
| `strata-engine` (main) | `strata.exe`, `strata-vision.exe` | 158,446,080 / 706,560 | 38 | 563.63 MiB | `ee7e47cf16af10bad5aa5cf6f046fd607d9629e2f1c3bf1e04dec453e06fc0a0` |
| `strata-q4-lite` | `strata.exe`, `strata-device.exe`, `strata-vision.exe` | 263,984,640 / 83,968 / 706,560 | 39 | 664.36 MiB | `f7770edb2d7d803c9dc363b942d4d6bd87d2829f50997f835e982fd82d6d58f8` |
| `strata-dsv41` | `strata-dsv41.exe` | 98,831,872 | 31 | 320.09 MiB | `b223eab69df2d7e30e72277bf56d7e55c892905e8dc09374945511eafb497236` |
| `strata-nemochonk` | `strata-nemochonk.exe` | 44,224,512 | 31 | 268.01 MiB | `418a663437f14f07cf9e1788002aad4afaf43d8e1f9b61668609543eefedbc45` |

`strata-nemochonk.exe` grew from 18.60 MiB at 0.1.96 to 42.2 MiB because upstream 0.2.48 compiles in
the CPU vision encoder (`ncsy_vision_cpu`); this is not a regression.

### Installation

Unzip the component archive from the Release into `%LOCALAPPDATA%\Strata\components` (the archive
already contains the `components\` prefix). Unsigned manifests load on a clean client without a trust
step. Check resolution with Control:

```python
import strata_control.engine_component as ec
import strata_control.shape_engine as se
print(ec.resolve(component_id="strata-engine", backend="sycl", target="windows-x86_64", full=False))
for shape in ("q4_lite", "dsv41", "nemochonk"):
    print(shape, se.find(shape, backend="sycl", full=True).version)
```

## Upstream 0.2.45–0.2.48: what changed and compatibility

- **SYCL NemoChonk**: upstream `94a90e46c` adds vision (`--vision PACK --vision-mode cpu`, `e.vis`,
  `img_rows`, static library `ncsy_vision_cpu`); `1e8bf5f73` fixes the Windows icx CPUID link. Also
  DMTP5 / MTP scheduling updates, solo-decode DMTP-5 enabled by default under `--parallel`
  (`NCSY_SOLO_MTP=0` to disable), BMG pinned expert grouping and hybrid CPU+GPU short prefill.
  TP=2 (`71430ea67`) does not apply to this single-GPU machine.
- **SYCL main engine**: B70 / B70 KQP, TP=2, continuous batching, `bm_default` decode controls; the
  Windows pageable-host-fault check was inlined as `intel_gpu_gen(...) == Battlemage`, semantically
  equivalent to this branch's `intel_gpu_pageable_host_faults()`.
- **dsv41 (DeepSeek-V4.1)**: Xe2 Wave-4 prompt MoE, Q5_K verify GEMM, fused LM head (`1299b48b6`),
  plus `DS4_STREAM=1` CPU/PCIe probing before VRAM reduction, unused landing-slot reclamation
  (`02a2bc703`) and image-conversation preservation (`39ba2b510`).
- **Control and packaging**: Control is now 0.1.100.
  `terminal/strata_control/nemochonk_family.py` pins `chat_template.jinja` to `(3117, e4e23e1b…)`.
  The local Chinese-instruction template is `(3321, 430c430a…)`, so the pin conflicts: a Control
  install overwrites `control/data/nemochonk-chat_template.jinja` and needs manual restoration (or a
  local pin change). Upstream files were **not** modified here; decide per deployment.

## Local port and optimisations: kept, adapted, dropped

### Kept and replayed

| Area | Change | Rationale |
| --- | --- | --- |
| Windows SYCL build | `engine/sycl/CMakeLists.txt`: MSVC `MultiThreadedDLL`, `NOMINMAX` / `WIN32_LEAN_AND_MEAN` / `_CRT_SECURE_NO_WARNINGS`, `/clang:-ffp-contract=off` on `s2_expert_grouped.dp.cpp`, `/Qmkl=sequential`, UTF-8 manifest, `strata-device` target; `engine/sycl/src/core/device_info_main.cpp` | Upstream remains Linux-centric; required for oneAPI 2026.2 + MSVC / clang-cl on this machine |
| Quant and scheduling | `pow2i` static table in `engine/src/quant/internal.hpp`; `sycl_doorbell.hpp` raises the B580 host-wait bound to 2,000,000 reads when `host_waits \|\| long_drafts`; `intel_gpu_pageable_host_faults()` in `sycl_queue.hpp` | Avoids icx 2026.1 `ldexpf` link failure; prevents discarding decode windows while the CPU pool serves experts/MTP drafts (upstream lacks the `host_waits` branch); pageable-host-fault helper kept as reusable (upstream inlined the equivalent condition) |
| Prefill memory and chunking | `prefill.hpp`/`prefill.cpp`: `lead_in_region`, `ple_emb_in_region`, `stream_all_on`, `ring_floor_slots`; both chunk scans in `generate.cpp`; `STRATA_PREFILL_SCAN_DBG` | Shares the attention/MoE region for `m.emb`/`m.gated`/`m.ple_emb` and prices scans by actual ring slots so 20480-token chunks are selected; no regression measured |
| NemoChonk local features | `--look-only` / `mtp_look_init` (zero-VRAM LOOK-only drafting, scheme C), `NCSY_MTP_CPU_VERIFY` (CPU pool in MTP verify, scheme B), `--vision-test` | Still absent upstream at 0.2.48; replayed across `ncsy_engine`, `ncsy_mtp`, `ncsy_moe`, `ncsy_serve`, `ncsy_main` and compile-verified |
| Packaging | `libimalloc*` and `tbb*.dll` in `tools/packaging/lib_notices.py` | Runtime dependencies on this machine need notice coverage |

### Dropped / superseded by upstream

- Local `ncx_vision_cpu.cpp` icx CPUID fix → absorbed upstream in `1e8bf5f73`.
- Local SYCL vision implementation (`ncsy/CMakeLists.txt` direct sources, `ServeOpts.vis` in
  `ncsy_serve.hpp`, `--vision` CPU loading and `e.vis` plumbing in `ncsy_main.cpp`) → replaced by
  upstream `94a90e46c` (`--vision` / `e.vis` / `img_rows` / `ncsy_vision_cpu`).
- The local Chinese chat template and `nemochonk_dialect.py` pin live in `terminal/`, outside this
  engine-subtree repository; keep the Control pin conflict above in mind.

## AOT is required

Upstream `docs/INTEL_ARC.md` states that Windows `q4_lite` components are AOT-built with no SPIR-V
fallback. A non-AOT 0.1.100 `q4_lite` build measured **9.4%–21.7% slower** prefill on long prompts
(mid24k 1464.7 vs 1616.0, long 1197.2 vs 1347.6, huge 1617.2 vs 2064.8 tok/s); engine logs show
`qsa select` rising from 57–289 ms to 281–1835 ms and the PLE host stage from 2–10 ms to 554–561 ms.
`scripts/build-sycl-windows.ps1` therefore defaults `-Aot` to `bmg-g21` (pass `-Aot ""` for JIT); the
dsv41 and nemochonk scripts already defaulted to AOT.

## Building

Requirements: Visual Studio 2022 (C++ desktop workload), Windows SDK, Intel oneAPI 2026.2 (DPC++ and
oneMKL), CMake 3.24+, Ninja.

```powershell
# All four engines (default geometry / q4_lite / dsv41 / nemochonk), all bmg-g21 AOT by default
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry default -BuildDir build-0.1.100-main -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry q4_lite -BuildDir build-0.1.100-q4lite -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-dsv41-sycl-windows.ps1 -BuildDir build-0.1.100-dsv41 -Jobs 8
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-nemochonk-sycl-windows.ps1 -BuildDir build-0.1.100-nemochonk -Jobs 8

# Vision tool
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-vision-sycl-windows.ps1 -BuildDir build-0.1.100-vision -Jobs 4
```

The scripts set `INCLUDE`/`LIB`/`PATH` themselves rather than calling `setvars.bat` / `vcvars64.bat`.
Packaging is done with `scripts/package-01100.py` (main / q4_lite / dsv41) and
`scripts/package-nemochonk-01100.py`, producing the four components under `deliver/0.1.100-components`
and verifying manifests plus binary dependencies.

## A/B summary (0.1.100 vs 0.1.93)

All numbers are script-generated; see [`AB-RELEASE-0100.md`](AB-RELEASE-0100.md) for the full log.
Platform: i7-10700K (8C16T, AVX2), 64 GiB DDR4-2400, Intel Arc B580 11.597 GiB, oneAPI 2026.2,
`bmg-g21` AOT.

### Qwen4-35B-A3B (UD-Q6_K_XL, `strata-q4-lite`)

Two-run average, tok/s:

| Case | 0.1.93 prefill | 0.1.100 prefill | Delta | 0.1.93 decode | 0.1.100 decode | Delta |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| short (89) | 31.9 | 32.0 | +0.3% | 31.9 | 32.9 | +3.3% |
| medium (2481) | 567.4 | 566.5 | -0.2% | 31.8 | 33.6 | +5.8% |
| mid24k (19281) | 1616.0 | 1647.9 | +2.0% | 34.0 | 38.5 | +13.2% |
| long (7441 / 6673) | 1347.6 | 1297.7 | -3.7% | 36.6 | 34.3 | -6.1% |
| huge (79441 / 78673) | 2064.8 | 2038.2 | -1.3% | 34.0 | 36.8 | +8.2% |

Overall flat to slightly better; 0.1.96 vs 0.1.100 is also flat, so v0.2.48 brings neither extra gain
nor regression for Qwen4 on the B580.

### DeepSeek-V4.1-Flash-1214 (`strata-dsv41`, IQ1_S)

Two-run average, pure-compute engine-log figures, tok/s:

| Metric | 0.1.93 | 0.1.100 | Delta |
| --- | ---: | ---: | ---: |
| prompt 50 prefill | 11.65 | 19.85 | **+70.4%** |
| prompt 50 decode | 8.73 | 11.55 | **+32.2%** |
| prompt 3532 prefill | 111.25 | 113.85 | +2.3% (flat) |
| prompt 3532 decode | 8.10 | 10.11 | **+24.8%** |

Decode improves about 25–32%, short-prompt prefill improves markedly, and long-prompt prefill is flat,
consistent with upstream's 0.2.48 dsv41 SYCL work. Upgrade recommended.

## Known limitations

- **Windows only**: tuned for oneAPI 2026.2 + MSVC / clang-cl; not tested on other platforms.
- **Unsigned components**: they load on a clean client; signed distribution would require upstream keys.
- **Control template pin conflict**: see the compatibility section; upstream files were not changed.
- **Only four engines built for 0.1.100**: main (Qwen3.8 / Swift) and nemochonk were compile- and
  docs-verified only, without A/B runs. Scripts in `scripts/ab/` contain local absolute paths and API
  key file paths that must be adapted.
- **Single-machine numbers**: not a general benchmark.

## Earlier releases

- `v0.1.83-windows-x86_64-sycl`: q4_lite 0.1.83, including the B60 Q8 SoA cache override
  (`AB-TUNING-0183.md`).
- `v0.1.74-windows-x86_64-sycl`: main / q4_lite / inkling 0.1.74 (`AB-TUNING-qwen4.md`).
- See the Releases page for older artifacts.

## License

MIT. `LICENSE` preserves upstream's copyright notice and adds one line for this branch's port; `NOTICE`
records the baseline and scope of the port. "Strata" and the upstream code are copyright Niko1221 and
the Strata contributors. Third-party components under `engine/third_party/` carry their own licenses.
