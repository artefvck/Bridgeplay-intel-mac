# OptiScaler Support in Bridgeplay Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a Bridgeplay user enable upstream OptiScaler (DLSS/XeSS→FSR upscaler swap) per game on the free engines (WineHQ+DXMT, WineCX+D3DMetal), installed as a managed proxy DLL with conflict-safe slot picking, backup/restore, and tuned defaults — no CrossOver license, no AMDNR.

**Architecture:** New `Model/OptiScaler.swift` modeled on `FreeEngine`/`BackendRelease` (pinned archive + sha256, `SetupPrefetch.Pinned` download/verify). Install copies the proxy DLL + generated ini into the game's exe dir under a chosen slot, backs up any incumbent, and activates via the existing per-game `DLLOVERRIDES` conf plumbing (`GameDefaults.dllOverrides`). Frame generation stays off by default; OptiScaler is offered as a third `FRAMEGEN_ENGINE` choice (`own`/`metalfx`/`optiscaler`) gated to dxmt/d3dmetal backends.

**Tech Stack:** Swift 6.3.3 app (SwiftPM, `app/`), shell run script (`dylib/feats/compat_run.sh`), Steam webpanel patch (`dylib/feats/webpatch.c`), upstream OptiScaler release zips (GPL-3.0).

**Spec:** This plan. Spike evidence 2026-12-12: OptiScaler v0.9.5 loaded as `winmm.dll` proxy under WineHQ 11.15 engine in Drink the Ocean Demo (Godot/Vulkan→MoltenVK): wine log lines `OptiScaler working as winmm.dll`, `OptiScaler v0.9.5-final (90d9568) loaded`, game rendered normally for minutes. Upscaler swap itself is unproven (no DLSS title installed) — Task 0 is the gate.

## Global Constraints

- Upstream OptiScaler only (`optiscaler/OptiScaler` releases). **No AMDNR binaries**: its FSR4/neural runtimes need RDNA ML hardware + Adrenalin and cannot work through MoltenVK/DXMT/D3DMetal on macOS; its source is unpublished until v0.3.6.
- Downloads are pinned: exact archive name + sha256 + base URLs, verified before install, following `FreeEngineRelease`/`BackendRelease` in `app/Sources/BridgeplayApp/Model/FreeEngine.swift`.
- FrameGen defaults **off** everywhere (`Enabled`/`FGInput`/`FGOutput` unset in generated ini = auto→off in upstream defaults). OptiScaler ships as an *upscaler swap*, not a frame-gen promise.
- Never overwrite an incumbent proxy DLL (DXMT/ReShade/Steamworks shim) in the chosen slot without backing it up first; restore byte-identical on removal.
- Offer only when backend ∈ {dxmt, d3dmetal} and title is D3D12/Vulkan. D3D11/DXVK/wined3d titles: show "not applicable", do not install.
- 64-bit titles only (OptiScaler.dll is x64). 32-bit exe → unsupported state, no install attempt.
- Online/anti-cheat titles: hard warning in UI before install (DLL injection ban risk), matching AMDNR/OptiScaler upstream guidance.

## Review Focus

1. **Slot conflict with incumbent proxy** (DXMT ships its own dxgi/d3d12 builtins; ReShade may own winmm/dxgi): user expects install to refuse or back up — never silently replace. → Task 2 tests.
2. **Unreal exe subdir** (`Game\Binaries\Win64\` game exe ≠ Steam root exe): user expects the DLL next to the *real* exe. → Task 2 exe resolution + tests.
3. **Vulkan present-path menu crash** (upstream ini warns of black-overlay/menu crashes on some Vulkan stacks): user expects menu toggle to never black-screen the game; fallback = ini key shipped off. → Task 0 gate + Task 2 ini defaults.
4. **32-bit title selected**: user expects a clean "unsupported" state, not a broken launch (wrong-arch DLL → loader crash). → Task 2 arch check + test.
5. **Removal after game update** (files changed since install): user expects restore to not clobber the game's updated files; mismatch = report, don't overwrite. → Task 5 hash check + test.

---

### Task 0: Spike gate — menu + upscaler swap on a real DLSS D3D12 title

**Files:**
- Create: `docs/optiscaler-spike.md` (evidence log: title, backend, ini used, log excerpts, screenshots, fps before/after)

**Interfaces:**
- Consumes: Spike installs already proven (winmm proxy under WineHQ engine, DTO demo, 2026-12-12).
- Produces: Go/no-go per backend (dxmt, d3dmetal): menu renders on Insert, DLSS→FSR3.1/XeSS swap engages, no black screen, crash-rate acceptable. Tasks 1+ do not start on a backend that fails.

- [ ] **Step 1:** Acquire one owned/free DLSS-capable D3D12 title (Steam demo with DLSS setting preferred; document appid + exe path). If none can be obtained, record that and stop the plan at the gate.
- [ ] **Step 2:** Manual install exactly as spike: upstream OptiScaler pinned release, proxy as `winmm.dll` next to real exe, ini with `LogLevel=0`, FG unset. Repeat under each backend (dxmt via WineHQ engine, d3dmetal via WineCX engine).
- [ ] **Step 3:** Verify in `bridgeplay-wine.log` (launcher dir): `working as <slot>.dll`, upscaler init lines naming FSR3.1 or XeSS, no loader errors; screenshot Insert menu open; record fps (game's own counter or DXMT present stats) DLSS vs swapped.
- [ ] **Step 4:** Write `docs/optiscaler-spike.md` with per-backend verdict. **Gate:** any backend failing menu or swap is excluded from Task 4's offered backends.

### Task 1: Pinned OptiScaler release model + download

**Files:**
- Create: `app/Sources/BridgeplayApp/Model/OptiScaler.swift`
- Test: `app/Tests/BridgeplayAppTests/OptiScalerReleaseTests.swift`

**Interfaces:**
- Consumes: `BackendRelease` shape (`FreeEngine.swift`: name/archive/sha256/bases/tree/files), `SetupPrefetch.Pinned` (`Model/SetupPrefetch.swift:7`).
- Produces: `OptiScalerRelease.current` (pinned to the exact release proven in Task 0) with `files: [String: String]` (relative path → sha256) covering `OptiScaler.dll`, `amd_fidelityfx_*.dll` set, `libxess*.dll` as needed; `OptiScaler.downloads`/`SupportPaths`-style install root var; `func installPayload(into: URL) async throws` (download via Pinned, verify all hashes, stage into support dir — **not** into any game dir).

- [ ] **Step 1:** Write failing tests: pinned archive sha256 matches Task 0 release; `files` manifest excludes `fakenvapi.*` and setup scripts; install into temp dir verifies each file hash and refuses a corrupted archive.
- [ ] **Step 2:** Run `swift test --package-path app --filter OptiScalerRelease` — expect FAIL (type missing).
- [ ] **Step 3:** Implement `OptiScalerRelease` + download/stage following `FreeEngine`'s pinned-download flow; GPL-3.0 attribution string for UI credit.
- [ ] **Step 4:** Run tests — PASS. Clean.
- [ ] **Step 5:** Commit `feat(optiscaler): pinned upstream release model + verified staging`.

### Task 2: Per-game install/uninstall — slot picking, backup, ini generation

**Files:**
- Create: `app/Sources/BridgeplayApp/Model/OptiScalerInstaller.swift`
- Test: `app/Tests/BridgeplayAppTests/OptiScalerInstallerTests.swift`

**Interfaces:**
- Consumes: Task 1 staged payload; game identity (appid, Steam common dir, exe path) from existing prefix/launcher models; incumbent-hash knowledge pattern from `FreeEngineRelease.stock` (path→sha256 dict).
- Produces: `OptiScalerInstaller.state(app:) -> OptiScalerState` (`.missing`, `.installed(slot:)`, `.conflict(slot:)`, `.unsupported(archOrBackend)`); `install(app:slot:) throws` — resolves real exe dir (UE `Binaries/Win64` rule), backs up incumbent file (if any) to `SupportPaths` backups with original hash recorded, copies payload with proxy renamed to slot, writes generated ini; `remove(app:) throws` — restores backup iff current file hash still equals installed hash (Review Focus #5), else reports without overwriting; `generatedINI(slot:) -> String` with FG keys unset, `LogLevel=auto`, Vulkan menu workaround key (per Task 0 finding) set from day one.
- Slot candidates in order: `winmm`, `version`, `dxgi`, `d3d12`, `winhttp` — first free-or-backup-able wins; default recommendation `winmm` (DTO spike used it: Godot imports it early, no incumbent).

- [ ] **Step 1:** Write failing tests over temp game dirs: free slot installs + ini contents exact; incumbent file → backed up, install proceeds, remove restores byte-identical; incumbent modified after install → remove refuses overwrite; 32-bit exe (PE machine field fixture) → `.unsupported`, no files written; UE layout fixture → DLL lands in `Binaries/Win64`.
- [ ] **Step 2:** Run tests — FAIL.
- [ ] **Step 3:** Implement installer + state machine; exe-dir resolution reuses existing game-path helpers, do not invent a second locator.
- [ ] **Step 4:** Run tests — PASS.
- [ ] **Step 5:** Commit `feat(optiscaler): conflict-safe per-game proxy install with backup/restore`.

### Task 3: Activation plumbing — conf key + run script + Steam panel

**Files:**
- Modify: `app/Sources/BridgeplayApp/Support/GameDefaults.swift` (`.frameGenEngine` choice list + `.dllOverrides` value)
- Modify: `dylib/feats/compat_run.sh` (`FRAMEGEN_ENGINE` acceptance ~line 621, allowlist ~line 766)
- Modify: `dylib/feats/webpatch.c` (`NP_TIP_FG_ENGINE` copy ~line 718, exposed-key list ~line 796/1436)
- Test: `app/Tests/BridgeplayAppTests/GameDefaultsOptiScalerTests.swift`; existing `runcheck`/`scriptcheck` make targets

**Interfaces:**
- Consumes: Task 2 `state(app:)` + chosen slot.
- Produces: choosing engine `optiscaler` for a game writes conf `FRAMEGEN_ENGINE=optiscaler` and `DLLOVERRIDES=<slot>=n,b` (existing `.dllOverrides` kind); run script accepts `optiscaler` and passes overrides through; Steam-side panel shows the third engine choice with tip text (localized strings follow existing `npL(...)` pattern).

- [ ] **Step 1:** Write failing tests: conf writing emits both keys for optiscaler; accepted-values list includes `optiscaler`; engine choice offered only for dxmt/d3dmetal backends (gate from Task 0).
- [ ] **Step 2:** Run tests + `make runcheck scriptcheck` — FAIL (value rejected).
- [ ] **Step 3:** Implement the three-file change; keep `own`/`metalfx` behavior byte-identical.
- [ ] **Step 4:** Run tests + checks — PASS.
- [ ] **Step 5:** Commit `feat(optiscaler): FRAMEGEN_ENGINE=optiscaler plumbing (conf, run script, panel)`.

### Task 4: UI — Status row, setup step, per-game toggle

**Files:**
- Modify: `app/Sources/BridgeplayApp/SystemStatus.swift` (`OptiScalerState` mirroring `FreeEngineState`:92, capture in status)
- Modify: `app/Sources/BridgeplayApp/Views/StatusView.swift` (row beside winehq/winecx free-engine rows ~736-780)
- Modify: `app/Sources/BridgeplayApp/SetupAssistant.swift` (install step mirroring `installFreeEngine` flow)
- Modify: per-game page where `FRAMEGEN_ENGINE` is edited (follow existing own/metalfx control)
- Test: `app/Tests/BridgeplayAppTests/OptiScalerStatusTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3. Produces: status text/state the user sees ("OptiScaler — not installed / ready / slot conflict / unsupported backend"), anti-cheat warning copy before install, per-game toggle bound to Task 3 conf keys + Task 2 install/remove.

- [ ] **Step 1:** Write failing tests: state mapping (payload absent→missing; slot file hash==payload→installed; incumbent hash differs→conflict; backend=wined3d→unsupported).
- [ ] **Step 2:** Run tests — FAIL.
- [ ] **Step 3:** Implement status capture, Status row, SetupAssistant step, per-game toggle (install runs Task 2; toggle off runs remove + clears conf keys).
- [ ] **Step 4:** Run tests; manual smoke: fresh prefix → setup installs payload; game toggle on → files + conf appear; toggle off → restored.
- [ ] **Step 5:** Commit `feat(optiscaler): status row, setup step, per-game toggle`.

### Task 5: Doctor/verify + docs

**Files:**
- Modify: `app/Sources/BridgeplayApp/SystemStatus.swift` (verify runs Task 2 state capture; surface last OptiScaler log lines from launcher `bridgeplay-wine.log`)
- Create: `docs/optiscaler.md` (how it works, slot/backup semantics, per-backend support matrix from Task 0, anti-cheat warning, GPL attribution)
- Test: `app/Tests/BridgeplayAppTests/OptiScalerDoctorTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4. Produces: one-click verify (proxy present? slot ours? ini matches generated? log shows init?) with actionable messages; docs page linked from Status row.

- [ ] **Step 1:** Write failing tests: tampered ini → doctor reports mismatch; missing backup after manual DLL delete → doctor reports orphaned state (install offer), remove stays safe.
- [ ] **Step 2:** Run tests — FAIL.
- [ ] **Step 3:** Implement verify + log tail (`working as…` / version lines) + docs.
- [ ] **Step 4:** Run full app test suite (`swift test --package-path app`) + `make -C dylib` syntax sanity if run script touched.
- [ ] **Step 5:** Commit `feat(optiscaler): verify/doctor + docs`.

---

## Self-review notes

- Spike coverage: load-as-proxy proven (Task 0 weekday evidence); menu/swap/FG explicitly gated, not assumed.
- Every Review Focus item maps to a test: #1/#2/#4 → Task 2, #3 → Task 0 + Task 2 ini, #5 → Task 2/5.
- Type consistency: `OptiScalerRelease.current`, `OptiScalerInstaller.state/install/remove/generatedINI`, `FRAMEGEN_ENGINE=optiscaler`, slot names (`winmm`…) used identically across tasks.
- Open decision for implementer (recorded, not blocking): payload staging root — follow `FreeEngine`'s `SupportPaths.engines` sibling convention (`optiscaler/` under downloads/support) rather than inventing a new root.
