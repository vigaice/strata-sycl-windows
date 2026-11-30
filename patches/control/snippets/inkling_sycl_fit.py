# STRATA_WINDOWS_PATCH: START the K/V of strata-inkling on SYCL has to fit the card itself
# A plan made before the conversion is a CUDA plan: the K/V of a long context is counted as "goes to the mapped host"
# and the experts take the rest of the card.  SYCL has no host K/V and no paging -- every slot's caches sit in the
# card in FP16 -- so such a plan dies at start with "ERR init: sycl: --max-context N needs about X GiB ... but only
# Y GiB are free after the weights; use a shorter --max-context".  Measured on an Arc B580 (11.6 GiB, SQ-15, vision):
#   131072 + 6.68 GiB of experts -> needs 5.5, free 3.0  (refused)
#    65536 + 6.68 GiB of experts -> needs 3.5, free 3.0  (refused)
#    65536 + 5.90 GiB of experts -> starts: KV 2208 MiB, DevAlloc 10.52 GiB, 14.3 tok/s (6.68 GiB at 32K: 14.3 tok/s)
#    32768 + 6.68 GiB of experts -> starts: KV 1184 MiB, DevAlloc 10.34 GiB
# The two figures hold on every card this engine runs on (they are the allocator and the one-slot workspaces, not a
# model size): the caches themselves come from inkling_fit.kv_cache_gb(), which matches the engine's own KV line.
SYCL_KV_BUFFERS_GIB = 1.34        # one slot's buffers beside the K/V caches (5.5 - 4.16 at 128K, 3.5 - 2.16 at 64K)
SYCL_DEVICE_RESERVE_GIB = 1.93    # allocator + workspaces kept off the weights (3.0 free at 6.68, 5.5 at 4.15)
SYCL_CTX_MARGIN_GIB = 0.15        # a start that lands exactly on the line is what the engine refuses
SYCL_EXPERTS_FLOOR = 0.80         # the shortest context may take at most a fifth of the plan's experts out of the card


def _arg_value(args: list, name: str):
    try:
        at = args.index(name)
    except ValueError:
        return None
    return args[at + 1] if at + 1 < len(args) else None


def card_vram_gib(card: dict) -> float:
    """The card's VRAM in GiB: what select_device() read from Level Zero, else the engine's device list (0: unknown)."""
    try:
        vram = float(card.get("vram_gb") or 0.0)
    except (TypeError, ValueError):
        vram = 0.0
    if vram > 0.0:
        return vram
    eng = ROOT / "engine"
    if not (eng / "strata-device.exe").is_file():
        return 0.0
    try:
        return float(select_device(eng, card).get("vram_gb") or 0.0)
    except (Exception, SystemExit):   # S.fail exits; a card that cannot be probed leaves the arguments alone
        return 0.0


def inkling_sycl_fit(cfg: dict, card: dict) -> None:
    """Keep a startable `--max-context` for strata-inkling on SYCL: the longest configured context whose K/V fits beside
    the experts, giving back the room from `--vram-experts-gb` when a shorter context alone would cost too much speed."""
    args = cfg.get("args")
    if not isinstance(args, list) or not str(cfg.get("arch", "")).startswith("inkling"):
        return
    ctx_s, experts_s = _arg_value(args, "--max-context"), _arg_value(args, "--vram-experts-gb")
    if not ctx_s or not experts_s:
        return
    vram = card_vram_gib(card)
    try:
        want, experts = int(ctx_s), float(experts_s)
    except (TypeError, ValueError):
        return
    if vram <= 0.0 or experts <= 0.0 or want <= 0:
        return
    from strata_control import inkling_fit as F
    par = cfg.get("parallel") if isinstance(cfg.get("parallel"), int) and cfg["parallel"] > 1 else 1

    def kv_gib(ctx: int) -> float:
        return F.kv_cache_gb(ctx, par, False, "sycl") / F.GIB_TO_GB

    def starts(ctx: int, cap: float) -> bool:
        return vram - cap - SYCL_DEVICE_RESERVE_GIB - SYCL_KV_BUFFERS_GIB - SYCL_CTX_MARGIN_GIB >= kv_gib(ctx)

    picked: tuple[int, float] | None = None
    for ctx in [c for c in sorted(F.CONTEXTS, reverse=True) if c <= want]:
        if starts(ctx, experts):
            picked = (ctx, experts)
            break
        # the room this context still needs, taken from the experts -- but never more than a fifth of them
        cap = vram - SYCL_DEVICE_RESERVE_GIB - SYCL_KV_BUFFERS_GIB - SYCL_CTX_MARGIN_GIB - kv_gib(ctx) - 0.05
        if cap >= experts * SYCL_EXPERTS_FLOOR:
            picked = (ctx, round(cap, 2))
            break
    if picked is None:
        return
    ctx, cap = picked
    if ctx == want and cap == experts:
        return
    out = list(args)
    out[out.index("--max-context") + 1] = str(ctx)
    if cap != experts:
        out[out.index("--vram-experts-gb") + 1] = f"{cap:.2f}"
        ram_s = _arg_value(out, "--ram-experts-gb")
        try:
            if ram_s is not None:
                out[out.index("--ram-experts-gb") + 1] = f"{float(ram_s) + (experts - cap):.2f}"
        except (TypeError, ValueError):
            pass
    cfg["args"] = out
    S.warn(f"the K/V of {want} tokens does not fit this card on SYCL (no host offload): starting at {ctx} tokens "
           f"with {cap:g} GiB of experts in the card")
# STRATA_WINDOWS_PATCH: END
