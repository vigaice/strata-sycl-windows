# strata-sycl-windows

**English** | [简体中文](README.zh-CN.md)

Strata's inference engine for Intel GPUs on Windows: the SYCL backend built with the MSVC / clang-cl
toolchain, packaged as the engine components the desktop client loads. The 0.1.83 release rebuilds the
`q4_lite` component (`strata.exe` for Qwen4) with prefill memory and streaming optimisations; the
default-geometry engine (`strata.exe`) and `strata-inkling.exe` from the 0.1.74 release remain valid and
are not rebuilt here.

> **This is a derived branch, not an official release.**
> It carries the engine subtree of [Niko1221/Strata](https://github.com/Niko1221/Strata) at commit
> `4f07a6b1821d` (engine 0.1.83, app 0.2.33 / Control 0.1.83), plus the Windows port and the q4_lite
> prefill changes on top. It is not affiliated with, endorsed by, or supported by the upstream project.
> Bug reports about the port belong here; bugs in the engine itself belong upstream.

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
manifest. Upstream has already absorbed the POSIX I/O shims, `memmem`, the `IntelLLVM` checks and most
of the SSE4.1 handling, so the replayed port is 11 edits across 7 files.

Separately from the port, this branch carries the Qwen4/q4_lite prefill memory and auto-chunk changes
described under "The 0.1.83 release" below (3 files under `engine/sycl/src/prefill`,
`engine/include/strata/prefill`, and `engine/sycl/src/program/generate.cpp`).

## Baseline

| | |
| --- | --- |
| Upstream | `https://github.com/Niko1221/Strata` |
| Commit | `4f07a6b1821d` |
| Upstream version | Control 0.2.33 / Engine 0.1.83 |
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

## The 0.1.83 release: q4_lite engine for Qwen4

| | q4_lite (0.1.83) | default & Inkling (still 0.1.74) |
| --- | --- | --- |
| Component id | `strata-q4-lite` (`shape: q4_lite`) | `strata-engine`, `strata-inkling` |
| Entry point | `strata.exe` | `strata.exe`, `strata-inkling.exe` |
| Beside it | `strata-device.exe`, `strata-vision.exe` | see the 0.1.74 release |
| Target | `bmg-g21` AOT | `bmg-g21` AOT / `spir64` JIT |
| Manifest files | 37 | 37 / 29 |
| Size on disk | 566.91 MiB | 526.13 / 232.70 MiB |
| Signature | none | none |
| Zip asset | `strata-q4-lite-0.1.83-windows-x86_64-sycl.zip` (191.8 MB) | `*-0.1.74-*` assets |

Extract the zip into `%LOCALAPPDATA%\Strata\components`; it already contains the
`components\shapes\q4_lite\engine\0.1.83-windows-x86_64-sycl\` path. The manifest is unsigned, and
unsigned components load without a trust step. `q4_lite` is the build-time `-Geometry q4_lite` geometry
Qwen4 needs; it enables `STRATA_KV_FP8` and `STRATA_WITH_LOOP` and lives beside the default engine
instead of replacing it.

### 0.1.83 source changes

Three files on top of the Windows port (`engine/sycl/src/prefill/prefill.cpp`,
`engine/include/strata/prefill/prefill.hpp`, `engine/sycl/src/program/generate.cpp`, +119/-38):

- **Lead-in reuse.** `m.emb` and `m.gated` sit at the start of the attention/MoE shared region instead
  of borrowing cache slots, saving `T*(D+N)*4` bytes per chunk: 40 KiB/token, about 200 cache slots at
  19K tokens.
- **PLE reuse.** `m.ple_emb` rows and the PLE block scratch share the same region (rows first), saving
  another `T*N*4` bytes (8 KiB/token).
- **Auto chunk scan.** `Prefill::ring_floor_slots(chunk, cap)` charges only the ring slots `ring_slots()`
  actually uses (STAGE when stream-all is off, the explicit `STRATA_PREFILL_RING` count otherwise);
  `generate.cpp` uses it in `plan_lend` and `pf_parts`. With a 96-slot stream-all ring the scan selects
  a 20480-token chunk on the q4_lite pack where 0.1.74 stopped at 16384/8 slots.

Recommended environment for the Qwen4 profile (see `settings/qwen4-b580-q6kxl-512k.json`):
`STRATA_PREFILL_STREAM_ALL=1`, `STRATA_PREFILL_RING=96`, `STRATA_PREFILL_STREAM_MIN=8192`,
`STRATA_PREFILL_LEND_PCT=94`, `STRATA_SELECT_XMX=1`, `STRATA_PRIVATE_MTP_Q8_SOA=0`, with
`--prefill auto:32768`.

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

## 0.1.83 vs 0.1.74.2 A/B: qwen4-35b-q6_k_xl, 512K profile

Machine: i7-10700K (8C16T, AVX2), 64 GiB DDR4-2400, Intel Arc B580 11.597 GiB, oneAPI 2026.2,
`bmg-g21` AOT. Model: Qwen4-35B-A3B UD-Q6_K_XL (`trunk40`) + engram Q8_0 PLE, int8 KV,
`--max-context 524288`, `--kv-resident 20480`, `--spec 3 --spec-min-p 0.3`, `--lookup-chain 2`,
MTP draft layer `mtp-rt` (shard 1 `blk.40`).

- **Baseline** — stock 0.1.74.2 engine, original settings: `--prefill auto:16384`, no
  stream-all/ring/XMX env. It selected a 16384-token chunk with an 8-slot ring and borrowed 2053
  cache slots (4.93 GiB); expert cache 2330 slots.
- **New** — 0.1.83 engine, env above, `--prefill auto:32768`. It selected a 20480-token chunk with a
  96-slot ring and borrowed 2176 cache slots (5.23 GiB); expert cache 2332 slots. The 19,281-token
  prompt is one chunk; stream-all staging overlaps the prompt expert copies with compute, and
  `STRATA_SELECT_XMX=1` moved QSA select from the warp kernel (668 ms) to the XMX path (358 ms).

Fresh service start for each engine, same prompt suite, one run per case:

| Case | prompt tokens | 0.1.74.2 prefill | 0.1.83 prefill | prefill change | 0.1.74.2 decode | 0.1.83 decode |
| --- | --- | --- | --- | --- | --- | --- |
| 24k context (`mid24k`) | 19,281 | 1,200.8 tok/s (16.06 s) | **1,568.5 tok/s** (12.29 s) | **+30.6%** | 32.3 | 26.7 |
| Medium (~3k) | 2,481 | 544.8 tok/s | **562.2 tok/s** | +3.2% | 43.6 | 40.4 |
| Short | 89 | 42.0 tok/s | 38.0 tok/s | -9.5% | 47.4 | 38.7 |
| Long (~30k) | 24,081 | 1,333.9 tok/s | **1,437.4 tok/s** | +7.8% | 39.2 | 32.8 |
| Huge (~96k raw)* | 79,697 / 75,601 | 1,388.5 tok/s | **1,537.6 tok/s** | +10.7% | 43.8 | 40.0 |

\* The huge case follows the long case and shares its prefix in KV. The 0.1.83 profile reused 20,480
tokens of prefix instead of 16,384, so the reported processed prompt is 75,601 tokens rather than
79,697; the processed-token rate is the comparable figure. Decode is single-run and sensitive to draft
acceptance (24k case: draft accepted 19/11 for 0.1.83 vs 47/31 for 0.1.74.2; cache hit 80.7% vs 82.9%)
and was measured with the 0.1.83 default B60 Q8 SoA cache enabled. That new default slows draft
acceptance on this profile; adding `STRATA_PRIVATE_MTP_Q8_SOA=0` restores short/medium/generation
decode to 40–48 tok/s and keeps the 19,281-token prefill at 1,602.6 tok/s (mid24k decode 36.7).
Full tuning notes: [`AB-TUNING-0183.md`](AB-TUNING-0183.md).

0.1.83 19K prompt GPU timeline (10.49 s, host staging 9.92 s, `STRATA_PREFILL_TIMING=1`): gemm gate/up
1.99 s, gemm down 1.10 s, GDN 2.56 s (recurrence 0.87), QSA 1.87 s (projections 0.60, select 0.36,
attention 0.92), dequant/staging 1.02 s, HC read 0.89 s, combine 0.38 s, host grouping 0.31 s,
gather 0.14 s, PLE 0.05 s.

## Decode regression fix: B60 Q8_0 SoA cache

0.1.83 upstream added a Battlemage-only Q8_0 SoA cache (`b60_mtp_q8_cache_requested()` in
`engine/sycl/include/b60_mtp_q8_cache.hpp`). With `STRATA_PRIVATE_MTP_Q8_SOA` unset it returns true
for any geometry whose `n_embd != 2560`, so `q4_lite` (N=2048) enables it by default for MTP and
trunk dense Q8 projections (`B60_DENSE_Q8_CACHE matrices=250 repacked_bytes=1492910080 extra_vram=0`
at startup). On this profile it lowers draft acceptance (short drafts 144–152 -> 65–98, gen 245 ->
122) and decode throughput by ~20–30%; the prefill changes above do not touch the decode path.

Add `STRATA_PRIVATE_MTP_Q8_SOA=0` to disable it (already in the recommended environment above and in
`settings/qwen4-b580-q6kxl-512k.json`): short/medium/generation decode returns to 40–48 tok/s
(versus 34–40 with it enabled; 0.1.74.2 stock measured 44–55), and the 19,281-token prefill stays
1,602.6 tok/s (mid24k decode 36.7 vs 26.7). `STRATA_SYCL_DENSE_Q8=0` alone had little effect; the
SoA path is the cause. Full table: [`AB-TUNING-0183.md`](AB-TUNING-0183.md). The engine binary and
component zip are unchanged; only the profile config sets the variable.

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
- **AOT is built for `bmg-g21` only** in the 0.1.83 q4_lite asset. Other Arc parts need a different AOT
  target or the JIT build; the 0.1.74 assets in the previous release stay as published.
- **Vision was exercised on its own**, not through an end-to-end client image conversation.
- **The numbers come from one machine and one model.** They are not a general benchmark.

## License

MIT. `LICENSE` keeps upstream's copyright notice unchanged and adds one line for this branch's port;
`NOTICE` records the baseline commit. "Strata" and the upstream code are copyright Niko1221 and the
Strata contributors. Bundled third-party components carry their own licenses under `engine/third_party/`.
