# Inkling on Windows: the client-side patches

`strata-inkling.exe` is a *shape* engine. It sits beside the Strata engine and is discovered through
`components\shapes\inkling2\engine\<version>\` — but the stock Control (0.1.70) is written on the
assumption that a native Windows package never ships one, and says so in four places. With a hand-built
engine installed, the client still answers

```
This model family has no engine in the native Windows Intel package.
```

and never starts it. This script rewrites those four judgements, plus six smaller mismatches that show up
once the engine does start, into "look at what is actually installed here".

Nothing in `engine/` changes. All of it is in the client's Python tree, under
`%LOCALAPPDATA%\Programs\Strata\control`.

## Run it

```powershell
# apply; already-applied spots are skipped
python .\apply-inkling-patches.py

# report only, change nothing
python .\apply-inkling-patches.py --dry-run

# put the backups back
python .\apply-inkling-patches.py --restore
```

Use the Python that ships with the client (`%LOCALAPPDATA%\Programs\Strata\control\python\python.exe`);
any 3.10+ interpreter works, the script only uses the standard library.

Close the client first, or restart it afterwards: Control is a long-lived Python process and reads these
files at import time.

**Every Control update replaces the whole `control` directory and these patches with it.** Re-run the
script after an update. It matches on anchor text rather than line numbers, and reports
`锚点未匹配` (anchor not found) instead of editing blind when upstream has moved the code.

`--restore` reads the `*.orig` files the script writes next to itself on first application, so keep this
directory in place between runs.

## What it changes

Thirteen edits in five files. Every one carries the marker `STRATA_WINDOWS_PATCH`, so

```powershell
Select-String -Path "$env:LOCALAPPDATA\Programs\Strata\control\**\*.py" -Pattern STRATA_WINDOWS_PATCH
```

lists exactly what is applied.

| # | File | Change |
| --- | --- | --- |
| 1 | `sycl/setup_windows.py` | `unsupported_family()`: an Inkling family is supported when `shape_engine.find()` finds the component, instead of being refused outright |
| 2 | `sycl/setup_windows.py` | `ONEAPI_DEVICE_SELECTOR`: accept `index` when `sycl_index` is missing |
| 3 | `sycl/setup_windows.py` | new `native_card()`: the shape-engine path never reaches `control_engine_step`, so the chosen card can still be empty when the config is written |
| 4 | `sycl/setup_windows.py` | `write_setup_config(...)`: use `native_card()` |
| 5 | `sycl/setup_windows.py` | the second `to_native(cfg, ...)` call site: same |
| 6 | `strata_control/shape_engine.py` | `ensure()`: an installed, verified component keeps working when the update feed has nothing for this PC |
| 7 | `setup.py` | `inkling_folder()`: under `STRATA_CONTROL_INSTALL`, `home()` is the install folder, not the data folder — resolve `<data>\models` instead |
| 8 | `setup.py` | the images line prints `inkling_family.VISION_FILE` instead of a hard-coded name |
| 9 | `strata_control/inkling_family.py` | `VISION_FILE` names the 16 KiB-aligned shard `Inkling-2-Mini-Vision-v2.strata` the 0.1.70 engine reads |
| 10 | `strata_control/inkling_family.py` | the size and sha256 of that file (636,551,168 B, `34a1765…`), old name kept as accepted |
| 11 | `tools/strata_mcp.py` | always pass `--data-dir`, so setup does not compute `<install>\models` |
| 12 | `sycl/setup_windows.py` | new `inkling_sycl_fit()`: re-plan context and VRAM experts against the SYCL budget (see below) |
| 13 | `sycl/setup_windows.py` | `to_native()` calls `inkling_sycl_fit()` on the finished plan |

### Why 12 and 13 exist

The installer plans for CUDA first and converts at the end. CUDA lets a long context keep its K/V caches
in host memory and spends the card on experts; SYCL has no host K/V and no paging, so a single slot's FP16
cache must sit in VRAM whole. The converted plan then asks for more than the card has, and the engine
exits at init with

```
ERR init: sycl: --max-context 131072 needs about 5.5 GiB of this card for the K/V caches
and buffers even for one slot, but only 3.0 GiB are free after the weights; use a shorter --max-context
```

`inkling_sycl_fit()` walks the context down until the plan fits, and only trades experts for context when
shortening it would cost more than a fifth of them. On a 12 GiB B580 the stock `131072 / 6.68 GiB` becomes
`65536 / 5.20 GiB`, which starts and decodes at the same speed as the shorter-context plan. See
[`settings/b580-sq15.md`](../../settings/b580-sq15.md) for the measured table.

The error text is on stderr and `serve` only copies the first two lines of stdout into its log, so the
client shows `exit code 1` with no reason. When that happens, take the command line from
`%LOCALAPPDATA%\Strata\install\strata-inkling-*.log` and run the engine by hand to see it.

## Limits

- Tested against Control **0.1.70** only. A newer Control may move these functions; the script says so
  rather than guessing.
- The patches make the client *accept and start* a local Inkling engine. They do not add model files, do
  not register the model in the client's catalogue, and do not change how the engine itself plans memory.
- The client may still show Inkling as "no engine in the native package" on the model page until it is
  restarted once after patching.
