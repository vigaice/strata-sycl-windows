# strata-sycl-windows

**English** | [简体中文](README.zh-CN.md)

Strata's inference engine for Intel GPUs on Windows: the SYCL backend built with the MSVC / clang-cl
toolchain, packaged as the engine components the desktop client loads. The 0.1.74 release carries three
components: `strata.exe` (default geometry), `strata.exe` in the `q4_lite` shape for Qwen4, and
`strata-inkling.exe` for Inkling-2-Mini.

> **This is a derived branch, not an official release.**
> It carries the engine subtree of [Niko1221/Strata](https://github.com/Niko1221/Strata) at commit
> `f73230dbdb18` (engine 0.1.74.2, app 0.2.27), plus the Windows port on top. It is not affiliated with,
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

Both are fixed here. The rest is mechanical: the `/MT` versus `-fsycl` conflict, clang-cl spellings of
Intel compiler flags, a `static table` workaround for an icx `ldexpf` link failure, and the UTF-8
manifest. Upstream 0.1.74 has already absorbed the POSIX I/O shims, `memmem`, the `IntelLLVM` checks and
most of the SSE4.1 handling, so the replayed port is now 11 edits across 7 files.

## Baseline

| | |
| --- | --- |
| Upstream | `https://github.com/Niko1221/Strata` |
| Commit | `f73230dbdb18` |
| Upstream version | Control 0.2.27 / Engine 0.1.74.2 |
| Toolchain | Intel oneAPI 2026.2, MSVC 14.44, Ninja |
| License | MIT (see `LICENSE`) |

Each new upstream version is imported as an unmodified engine tree, followed by one commit that replays
the marked Windows port. Every port change carries the `STRATA_WINDOWS_PATCH` marker, so
`git grep STRATA_WINDOWS_PATCH` lists the whole port with its reasoning inline.

## What is here

| Path | |
| --- | --- |
| `engine/` | the engine: all backends, SYCL kernels, host runtime, tests |
| `tools/packaging/` | packaging tools that build a component from the binaries |
| `scripts/` | Windows build scripts: SYCL, Inkling, vision, AOT and packaging |
| `patches/terminal-vision-crt-sse41.patch` | the `CMakeLists.txt` edits the vision tool needs |
| `patches/control/` | client-side patches for locally built Inkling engines |
| `settings/` | measured launch settings, including the Qwen4 / B580 profile |

The desktop client (`app/`), the terminal (`terminal/`) and the documentation set (`docs/`) are not part
of this branch. `tools/packaging/` imports `strata_control` from upstream's `terminal/`; put that
directory on `PYTHONPATH` when packaging (an installed Control tree also carries it).

## The 0.1.74 release: three components

| | Strata engine | q4_lite shape | Inkling engine |
| --- | --- | --- | --- |
| Component id | `strata-engine` | `strata-q4-lite` (`shape: q4_lite`) | `strata-inkling` (`shape: inkling2`) |
| Entry point | `strata.exe` | `strata.exe` | `strata-inkling.exe` |
| Beside it | `strata-device.exe`, `strata-vision.exe` | `strata-device.exe`, `strata-vision.exe` | — |
| Target | `bmg-g21` AOT | `bmg-g21` AOT | `spir64` JIT |
| Manifest files | 37 | 36 | 29 |
| Size on disk | 526.13 MiB | 535.60 MiB | 232.70 MiB |
| Signature | none | none | none |

All three manifests are **unsigned**. A locally generated signing key works only on the machine that
trusts it; the client rejects a component signed with an unknown key
(`the signature was made by a key this PC does not trust`). Unsigned components load without that trust
step. Do not add a local key unless you control every machine involved.

`q4_lite` is a geometry, selected at build time with `-Geometry q4_lite`; it turns on `STRATA_KV_FP8`
and `STRATA_WITH_LOOP`. It is the engine Qwen4 needs, and it lives beside the default engine instead of
replacing it.

### Layout

```
strata-0.1.74-windows-x86_64-sycl-complete\
├─ install.ps1
├─ README.md
├─ NOTICE
└─ components\
   ├─ engine\0.1.74-windows-x86_64-sycl\                       strata-engine
   ├─ shapes\q4_lite\engine\0.1.74-windows-x86_64-sycl\        strata-q4-lite
   └─ shapes\inkling2\engine\0.1.74-windows-x86_64-sycl\       strata-inkling
```

```powershell
pwsh -File .\install.ps1                 # all three components
pwsh -File .\install.ps1 -EngineOnly     # Strata engines only (default + q4_lite)
pwsh -File .\install.ps1 -DryRun         # report only, write nothing
```

The default target is `%LOCALAPPDATA%\Strata\components`; `-ComponentsDir` overrides it. Each component
carries its own copy of the SYCL / oneMKL runtime: the client puts only the component's own folder on the
library path, so two components cannot share one set of DLLs. A shape engine that borrows the Strata
engine's DLLs exits with `0xC0000135` and no message.

## Qwen4-35B-A3B on Arc B580: measured settings

One machine, stated so the numbers are not read as a general claim:

| | |
| --- | --- |
| CPU | i7-10700K (8C16T, AVX2, no VNNI), DDR4-2400 dual channel, 64 GiB |
| GPU | Intel Arc B580, 11.597 GiB VRAM (BMG-G21) |
| Model | Qwen4-35B-A3B **UD-IQ4_XS** (`q4_lite` geometry, int8 KV) |
| Engine | 0.1.74 `bmg-g21` AOT, MTP draft layer from `blk.40` of shard 1 |

The desktop client refuses Qwen4 on a SYCL backend (`Qwen4-35B-A3B is not offered on Intel Arc cards in
this release`) and its downloader offers only three quantisations, so this profile is launched manually
through the OpenAI-compatible server with `component:strata-q4-lite`. The workable template is in
[`settings/qwen4-b580-iq4xs.json`](settings/qwen4-b580-iq4xs.json); paths must be changed to your own
model directory. The MTP draft layer is extracted from the already downloaded shard 1 (`blk.40.*`, Q5_K
native), so it costs no extra download.

The final parameters, and why each is there:

| Parameter | Value | Reason |
| --- | --- | --- |
| `STRATA_UNBUFFERED_LOAD` | `1` | 18.6 GiB of GGUF in the OS file cache plus a 16.25 GiB locked arena starved the WDDM budget: 5.29 GiB free / 3013 expert-cache slots. Unbuffered loading gives 6.69 GiB / ~3890 slots, stably. Load takes ~2 s longer. |
| `--prefill` | `auto:16384` | Up from 4096. Large chunks amortise per-chunk cost: 19k prompt 917 → 1330 tok/s; 96k reaches 1453. No effect below one chunk. |
| `--spec` / `--spec-min-p` | `3` / `0.3` | MTP window fills (draft 202 → 260); decode 64 → 68 tok/s. `--spec 5` was worse. |
| `--lookup-chain` | `2` | Prompt-lookup after the MTP draft; small but positive, no side effects. |
| `--kv` / `--kv-resident` | `int8` / `16384` | KV already hits VRAM 88–99%; larger residency and `--kv-grow` did not help. |
| `--vram-reserve-mib` | `512` | Lower values trigger `VRAM LOW: requests may stall`. |
| `--max-context` | `172032` | Streaming KV; shrinking context does not free meaningful VRAM. |
| `--mtp` | local `mtp-rt` | 2.33 tokens per verify window, 1.99 output tokens per window. |

Other settings were measured and rejected: `--stream-experts` (decode −22~−30%, PCIe 5.8 GB/s cannot
feed the experts), `--pool-workers 15` (−30%, SMT siblings fight for bandwidth), `--mtp-q4 all`,
`--kv k8v4`, `--max-context 131072`, `--kv-resident 40960`, `--prefill 2048`,
`--vram-reserve-mib 256/384/448`, `STRATA_HOST_CORE=15`, `STRATA_VERIFY_PIPE`, `STRATA_MTP_PRIORITY`,
`STRATA_PF_XMX` and `STRATA_PREFILL_MMQ=0`. Removing `--vision` changes nothing: the vision reader is a
separate process.

### Results

| Scenario | Before | After |
| --- | --- | --- |
| Expert cache | 3013 slots / 5.29 GiB / 84% hit | **3875–3893 slots / 6.65 GiB / 92% hit** |
| 2.4k prompt prefill | 447 | 448 tok/s |
| 19k prompt prefill | 917 | **1330 tok/s** (14.5 s) |
| 96k prompt prefill | — | **1453 tok/s** (66 s) |
| Short prompt, 320 token decode | 64.4 | **68.8 tok/s** |
| Multi-turn, 3.5k context | — | **65–74 tok/s** from turn 2 (checkpoint reused; only 58–95 new tokens read) |
| 96k context decode | — | 33.3 tok/s |

Reference (llama-server, UD-IQ4_NL, 168k context): **220+ tok/s prefill and 22+ tok/s decode**. On the
same machine Strata measures **6.0×–6.6× prefill and 3.0×–3.4× decode**. These are single-session
numbers from one machine, not a general benchmark. The 96k decode drop is QSA attention's O(n) cost, not
a configuration issue.

A decode window accounts for 36.06 ms: verify 26.89 (GPU wait 14.25 + host 9.68, of which CPU experts
9.26) + commit 0.24 + draft 3.69 + 5.24 ms unaccounted. Further single-session tuning is inside the
±3% noise floor; the next gains would need batch concurrency or a VNNI / higher-bandwidth platform.
Full A/B log: [`AB-TUNING-qwen4.md`](AB-TUNING-qwen4.md).

## Build

Requirements: Visual Studio 2022 (C++ desktop workload), Windows SDK, Intel oneAPI 2026.2 (DPC++ and
oneMKL), CMake 3.24+, Ninja.

```powershell
# default engine, AOT for Arc B580 / B570 / Pro B60
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry default -Aot bmg-g21

# q4_lite geometry, for the Qwen4 profile above
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-sycl-windows.ps1 -Geometry q4_lite -Aot bmg-g21

# vision reader and Inkling engine
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-vision-sycl-windows.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-inkling-windows.ps1
```

The scripts set `INCLUDE`/`LIB`/`PATH` themselves instead of calling `setvars.bat` or `vcvars64.bat`,
because those shell out to `reg.exe` and produce an incomplete `INCLUDE` when registry access is blocked
by policy. `-OneApiVersion`, `-BuildDir` and `-Jobs` are available. `scripts/package-engine-0174.ps1`
reproduces the three packaged components; it copies the load-by-name runtime DLLs (`sycl-jit.dll`,
`umf.dll`, `ur_adapter_level_zero*.dll`, `ur_loader_shared.dll`, `libhwloc-15.dll`) that
`package_engine.py` cannot find through the import table.

## Known limits

- **Windows only.** The port compiles elsewhere only by accident; nothing here was tested on Linux.
- **Unsigned components.** Works on a clean client, but a feed or distribution that requires a trusted
  signature needs the upstream key, which this branch does not have.
- **The client blocks Qwen4 on SYCL.** Use the manual JSON profile above; switching quantisation does not
  lift the block (the client recognises only UD-Q4_K_XL, UD-IQ4_XS and UD-IQ3_XXS).
- **Inkling needs `patches/control`** with a client that assumes no native Windows Inkling engine.
  Re-apply the patch after a Control update.
- **AOT is built for `bmg-g21` only** in this release. Other Arc parts need a different AOT target or
  the JIT build.
- **Vision was exercised on its own**, not through an end-to-end client image conversation.
- **The numbers come from one machine and one model.** They are not a general benchmark.

## License

MIT. `LICENSE` keeps upstream's copyright notice unchanged and adds one line for this branch's port;
`NOTICE` records the baseline commit. "Strata" and the upstream code are copyright Niko1221 and the
Strata contributors. Bundled third-party components carry their own licenses under `engine/third_party/`.
