# OptiScaler in Bridgeplay

Per-game DLSS/XeSS upscaling swap (FSR/XeSS inside the game) on the free
engines, using **upstream OptiScaler only** — GPL-3.0, pinned by sha256
(`OptiScaler.current` in `Model/OptiScaler.swift`, v0.9.5).

What this is not: AMDNR. Its FSR4/neural runtimes need RDNA ML hardware and
Adrenalin driver paths that do not exist through MoltenVK/DXMT/D3DMetal on
macOS, and its source is unpublished until v0.3.6. Frame generation is also
off by default: OptiScaler's FG present-path hooks are unproven under Metal
translation, so Bridgeplay ships it as an upscaler swap, not an FG promise.

## How it works

1. **Stage once** (Status page → OptiScaler → Download & Set Up): the pinned
   archive is downloaded, hash-verified, and staged flat in
   `~/Library/Application Support/bridgeplay/optiscaler/`.
2. **Pick the engine, either way** (like a native drop-in, the files land
   next to the exe; you choose where the pick lives):
   - *Per game*: right-click the game in Prefixes → OptiScaler → Enable.
     Places the proxy immediately and pins `FRAMEGEN_ENGINE=optiscaler` +
     `DLLOVERRIDES=<slot>=n,b` in the game's `<appid>.conf`. Disable
     reverses both.
   - *Everywhere*: Game Defaults → Advanced → Frame Generation Engine =
     OptiScaler. The run script then stages the proxy next to each game's
     exe at launch (and exports the slot override for that run only).
     Switching the default back stops loading it; files stay harmlessly
     in place, like a native install you chose not to use.
3. **Slot + backup**: the proxy file is `OptiScaler.dll` renamed to the slot
   — `winmm` first, then `version`, `dxgi`, `d3d12`, `winhttp`. An
   incumbent file in the slot is backed up first; removal restores it only
   if the slot file is still exactly what was installed (a game update that
   touched it is reported, never clobbered). 32-bit titles are refused.

## Defaults Bridgeplay ships

Generated `OptiScaler.ini`: upscalers `auto` (DLSS/XeSS requests fall back to
FSR/XeSS), frame generation explicitly off (`Enabled=false`, `nofg` in/out),
normal logging. Open the in-game menu (Insert) to change per game.

## Support matrix

| Backend | Proxy load | Menu (Insert) | Upscaler swap | Frame gen |
|---|---|---|---|---|
| WineHQ + DXMT | proven, 2 titles (DTO demo, Wukong benchmark) | proven — DTO menu renders in-game on Vulkan and DX12 paths (2026-12-12) | unverified (needs a DLSS/XeSS-option title; DTO has none, Wukong exits pre-window) | assumed broken, off |
| WineCX + D3DMetal | unverified (Apple-silicon only; needs an AS Mac) | unverified | unverified | assumed broken, off |

Evidence: `docs/optiscaler-spike.md` (Task 0 gate, 2026-12-12).

## Warnings

- **Anti-cheat:** never inject into online competitive titles (BattlEye/EAC/
  Vanguard…). Ban risk is the user's, and Bridgeplay warns before install.
- **Slot conflicts:** `dxgi`/`winhttp`/`version` may already belong to DXMT,
  ReShade, or the Steamworks shim. The installer backs up incumbents and
  the doctor (`OptiScalerInstaller.doctor`) reports conflicts.

## Provenance

Spike evidence: `docs/superpowers/plans/2026-12-12-optiscaler-bridgeplay.md`
(Task 0). Pinned hashes computed from the v0.9.5 release archive extracted
2026-12-12; `/usr/bin/tar` (bsdtar/libarchive) reads the .7z.
