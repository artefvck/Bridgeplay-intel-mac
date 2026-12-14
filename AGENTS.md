# Repository Guidelines

## Project Overview

Bridgeplay (GPL-3.0, fork of [NotProton](https://github.com/NotProtonNot/NotProton)) runs
Windows-only Steam games on Apple silicon and Intel Macs inside the native macOS Steam client.
It enables Steam Play there and launches games via CodeWeavers WineCX with Apple Game Porting
Toolkit (D3DMetal) on Apple silicon, or the free WineHQ engine with DXMT/DXVK on Intel.
User overview: [README.md](README.md). Folder map and code-placement rules:
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

Read the sub-guides before touching their areas: [app/AGENTS.md](app/AGENTS.md),
[dylib/AGENTS.md](dylib/AGENTS.md), [ntdll-patch/AGENTS.md](ntdll-patch/AGENTS.md).

### Non-negotiable rules

- **Never lose save/prefix data.** Rebuilds park old prefixes in Backups, never delete.
- **Never rewrite `Steam.app` or Steam configs (`config.vdf`, `localconfig.vdf`) while Steam is
  running** — Steam rewrites them on quit, with no lock. Use existing guards
  (`SteamDefaultTool`, `PostUpdateRefresh.decide`; `scripts/steam-launch-options.py` exits 3).
  `make deploy` and launching a built app mutate the real Steam/engines on this Mac — not dry runs.
- **Native Mac games stay native.** Never run a game with a native Mac version through Bridgeplay,
  not even to test an engine (a per-game compat tool swaps the Windows depot over the Mac install).
  `scripts/np-test-game.sh` refuses such games.
- **Legacy names stay:** `notproton.dylib`, `NOTPROTON_*` vars, `com.notproton.*` ids
  (`com.notproton.launcher.<appid>`), `NotProtonVersion` key, `notproton-build`/`-backend` prefix
  markers, fallback to the old `notproton` support folder. Renaming needs a migration. New
  user-facing names are Bridgeplay's (`BRIDGEPLAY_*`, `bridgeplay-proton-*`, `bridgeplay` paths/logs).
- **Design for real setups:** several Steam accounts, several library folders (external drives),
  several macOS users sharing one `/Applications/Steam.app`, case-sensitive / non-APFS volumes.
- **Shipped Wine binaries:** a patch/shim change is unfinished until rebuilt per its folder README /
  [docs/WINECX.md](docs/WINECX.md), the binary committed under
  `app/Sources/BridgeplayApp/Resources/`, and its sha256 updated in `docs/WINECX.md`,
  `Model/FreeEngineWinecx.swift` (or `FreeEngine.swift`), `NtdllPatcher` pins, `Support/SignedPin.swift`
  for `.so`/`.dylib`, and [NOTICE](NOTICE). Never commit a binary without its source.
- **Credit/licence:** GPL-3.0 unless a file says otherwise (`*-patch/` LGPL-2.1+). Keep authors
  (`git cherry-pick -x` / `Co-authored-by:`); new third-party code goes in `NOTICE`.
- **Upstream:** changes belonging in NotProton go there; port an upstream PR only after merge
  (`scripts/sync-upstream.sh` merges, never rebases). Large changes: issue first, check duplicates.

## Architecture & Data Flow

Three moving parts — an app that sets everything up, a dylib inside Steam, patched Wine engines:

1. **Setup (app).** `app/Sources/BridgeplayApp/Support/Launch.swift` (`Launch.main()`) dispatches CLI
   flags (`--install-into-steam`, `--setup-winecx`, `--remove-everything`, `--rebuild-prefix`,
   `--uninstall-plan`, …) before the SwiftUI app (`App.swift: BridgeplayApp`). The app copies
   `notproton.dylib` into `Steam.app/Contents/MacOS`, sets `DYLD_INSERT_LIBRARIES` in Steam's
   Info.plist, re-signs Steam (`Model/SteamInstaller.swift`), clones/patches Wine runners
   (`RunnerInstaller`/`RunnerPatcher`), and re-applies its patch when Steam self-updates
   (`SteamPatchKeeper`, `PostUpdateRefresh`). Every downloaded/shipped engine file is sha256-pinned
   (`Model/FreeEngine*.swift`); a pin change shows as "Update & Set Up".
2. **Steam launch → dylib.** `dylib/core/loader.c: np_init()` runs in every Steam process: in the
   main `Steam Helper` it only installs the spawn hook; full work happens in `steam_osx`. It checks
   the pause-list breaker (`feats/breaker.c`), registers compat tools **before** Steam scans
   `compatibilitytools.d` (`feats/compat.c` writes `bridgeplay-proton-*` dirs with `toolmanifest.vdf`
   `"commandline" "/run %verb%"` + the embedded run script), then installs hooks.
   `hooks/hook_spawn.c` strips `DYLD_INSERT_LIBRARIES` from child processes — keep true for any new
   spawn path (`make spawn-env`).
3. **Signatures → hooks.** Steam addresses come **only** from the running slice's database,
   `signatures/macos.arm64/<build>.json` (or `macos.x86_64/` on Intel — one database ships,
   build 1794536281, so Intel hooks are on for that build only), highest-numbered wins, resolved by
   `dylib/resolver/` (`np_resolve_signatures`). Never guess an address: unresolved
   `steamclient.dylib` signature ⇒ none of its hooks; unresolved `steamui` signature ⇒ only
   that hook off. Hooks (`hooks/hooks.c: np_hooks_install_all`, Dobby) group as steamclient
   `compat`/`webui`/`launch`, steamui `shortcut`/`icon`/`bundle`; `webpatch` is via dyld
   interpose. New/renamed signature ⇒ entry in the sig files + `make sigcheck`.
4. **Game launch → run script.** `dylib/feats/compat_run.sh` (POSIX `sh`, embedded at build time via
   `dylib/embed_script.py` → `out/generated/compat_run.h`; run `make` after editing) handles verbs
   `run`/`waitforexitandrun` (the real launch), `runinprefix`, `getcompatpath`, helpers via
   `steam.exe`. It maps user-facing `BRIDGEPLAY_<X>` onto internal `NOTPROTON_<X>` (both set ⇒
   `NOTPROTON_` wins), applies per-game gamefixes (data, never shell code — see
   [docs/GAMEFIXES.md](docs/GAMEFIXES.md)), picks the backend (`select_backend()`: `BRIDGEPLAY_BACKEND`
   > `CX_GRAPHICS_BACKEND` > gamefix `BACKEND=` > auto-detect > default), builds a per-game launcher
   bundle, and execs it directly (not via `open`, so HID/Input-Monitoring charges to Steam;
   `BRIDGEPLAY_LAUNCH_SERVICES=1` restores `open`).
5. **Wine bridge.** Patched `ntdll.dll` detours (`Model/NtdllPatcher.swift` applies prebuilt
   `detour*.bin`) redirect the game's `steamclient` load to Proton's lsteamclient (`lsteamclient/`,
   `steam-shim/`), inside WineCX/WineHQ engines. Game-side shims are staged per gamefix:
   `overlay-shim/` (Mac dylib: HDR, Metal 4, framegen, perf overlay, quick settings), `nvapi-shim/`
   (DLSS reporting), `hwgl-shim/`, `rockstar-shim/`, `int2e-shim/`, `d3d12-stub/`. Native Mac games
   use `native-launch/` + `native-shim/` via a Steam launch option — they stay native.

| Change | Where |
|---|---|
| Setup, Status, prefixes, updates | `app/` |
| Something Steam does/shows | `dylib/` (+ `signatures/` for a new Steam function) |
| Launch behaviour, per-game env | `dylib/feats/compat_run.sh`, `gamefixes/` |
| Fix inside Wine | matching `*-patch/` (patch + README recipe + rebuilt binary in Resources) |
| Inside the game process, Mac side | `overlay-shim/` |

## Key Directories

| Folder | Runs in / purpose |
|---|---|
| `app/` | SwiftUI app, CLI, native installer (SwiftPM, Sparkle). Targets `BridgeplayApp`, `BridgeplayUI`, `BridgeplayInstallerCore`, `BridgeplayInstaller`. See [app/AGENTS.md](app/AGENTS.md). |
| `dylib/` | `notproton.dylib` (C, Dobby) injected into Steam: `core/` loader, `resolver/`, `hooks/`, `feats/` (compat, run script, pauselist, breaker, webui), `util/`. See [dylib/AGENTS.md](dylib/AGENTS.md). |
| `signatures/macos.arm64/` | Per-Steam-build signature JSON the dylib resolves at runtime. |
| `lsteamclient/`, `steam-shim/` | Wine-side steamclient bridge + Windows `steam.exe`; built against Wine tree in `bridge/`. |
| `ntdll-patch/` | Detours patched into engine `ntdll.dll` (prebuilt `detour*.bin` in app Resources). See its AGENTS.md. |
| `*-patch/` (`win32u-`, `winemac-`, `winebus-`, `wined3d-`, `ws2_32-`, `d3dx*`, …) | Replacement Wine files; each has patch + README build recipe + sha256 pins. |
| `nvapi-shim/`, `hwgl-shim/`, `rockstar-shim/`, `int2e-shim/`, `d3d12-stub/`, `overlay-shim/` | Small per-game Windows DLLs / Mac overlay dylib, prebuilt in Resources. |
| `native-launch/`, `native-shim/` | Native Mac game launch (`np-native`, `libnp_gamepad.dylib`). |
| `helpers/` | Small CLIs called by dylib/run script (`iconmaker`, `appinfo`). |
| `gamefixes/` | `<appid>.conf`/`.seed` per-game defaults (allow-list-parsed data). Spec: [docs/GAMEFIXES.md](docs/GAMEFIXES.md). |
| `pause-list/` | Signed list of Steam builds where Bridgeplay stays off; fetched at Steam start, Ed25519-checked next start. |
| `installer/` | Legacy `Bridgeplay-Installer.zip` payload + `Install.command`. Contract: changes mirror `BridgeplayInstallerCore` `ComponentsPlacement`. |
| `compat/` | `games.json` (handwritten truth); `README.md` is **generated** (`scripts/compat-table.py`) — don't hand-edit. `runs/` is gitignored test output. |
| `bridge/`, `scripts/`, `fonts/`, `vendor/` | Wine build glue, build/release/test scripts, Proton font build, vendored code (Dobby, cJSON, ed25519). Build-time only. |

## Development Commands

Full build needs an Apple Silicon Mac with Xcode 27 ([docs/BUILD-LOCAL.md](docs/BUILD-LOCAL.md)):

```sh
scripts/build-local.sh            # full build in CI order -> build/Bridgeplay.app + .zip (cold ~15m, warm <1m)
scripts/build-local.sh --checks   # same, then make ci-checks
scripts/worktree-seed.sh          # new worktree only, before first build (APFS clones; Wine trees are path-bound)
make ci-checks                    # every check the app workflow runs (CI_CHECKS in Makefile)
make ci-checks-built              # mincheck l10ncheck app-tests stablecheck betacheck (needs built app)
make ci-checks-source             # the rest of CI_CHECKS, run in a parallel CI job
make <target>                     # one check by name, e.g. make runcheck sigcheck warmcheck detourcheck
make tests-list                   # prints TEST_PATHS (all test folders)
make scriptcheck runcheck         # shell lint (shellcheck 0.12.0 + sh -n); works on Linux
make app-tests                    # Swift tests (canonical — NOT bare `swift test`, see Testing)
make fonts && make deploy         # try in Steam: quit Steam in ALL login sessions first (deploy refuses otherwise)
scripts/np-test-game.sh <appid>   # real-game launch test (manual only; refuses native-Mac games)
```

Build phases mirror CI: `dobby → all → overlay-shim → iconmaker+appinfo → bridge → fonts → app-payload → app`
(`make all|dylib|overlay-shim|bridge|fonts|app-payload|app|app-zip|native-installer|clean` in the
`Makefile`). Missing bridge files or `build/fonts` fail `app-payload` loudly. Logs: `build/logs/`.
Debug UI without touching Steam: `BridgeplayApp --setup-preview`, `BridgeplayInstaller --preview <state>`
— a built app is **not** a dry run; once idle it re-applies its Steam patch and updates engines.
More: [docs/DEVELOPING.md](docs/DEVELOPING.md), [docs/BUILD-LOCAL.md](docs/BUILD-LOCAL.md).

## Code Conventions & Common Patterns

**Swift (`app/`, Swift 6 language mode, `swift-tools-version: 6.2`):** caseless `enum` namespaces of
statics (`enum Shell`, `enum SteamInstaller`, `enum NtdllPatcher`); value data as `struct …: Sendable`
with `let`s; app state as `@MainActor @Observable final class` (`SystemStatus`, `PrefixesModel`,
`GamesModel`) held in `@State` in `App.swift` and passed via `.environment(...)` — no
`ObservableObject`, no DI framework. Test seams are closure params with defaults and `.shared`
singletons. Async is structured (`Task {}`, `.task {}`, `onChange`, `while !Task.isCancelled` polling);
long work reports progress via `@escaping @Sendable (String) -> Void`. Errors `throws`
(`CommandFailure: LocalizedError`). 4-space indent, one-line file-purpose comment, short *why* comments
only. No swift-format gate — match surrounding code. Follow [docs/DESIGN.md](docs/DESIGN.md) for UI.

**C (`dylib/`, `overlay-shim/`, `native-*`):** `np_` functions, `NP_` macros, snake_case, file-local
`static`, globals `g_` prefixed, include guards `NOTPROTON_<PATH>_H`. Fail-soft inside Steam — return
0/-1, log via `NP_LOG/NP_WARN/NP_ERR` (`util/log.h`, `[bridgeplay]` prefix), never crash/hang/leak.
Hook install is per-entry (one failure doesn't block others). Temp-file + `rename` for writes a launch
might read mid-write.

**Shell:** POSIX `#!/bin/sh` + `set -eu` (bash only in `build-dxmt.sh`, `np-test-*.sh`,
`compat-reported-commit.sh`); Python `#!/usr/bin/env python3`, stdlib only. Quote everything;
logging idiom `echo "…" >> "$log" 2>&1 || true` (logging never kills a launch); `# shellcheck disable=`
only with justification. The run script never evals gamefix data — confs/seeds are allow-list-parsed
(`gamefix_reason`); a new gamefix key needs a case there + a row in [docs/GAMEFIXES.md](docs/GAMEFIXES.md)
+ `make gamefixescheck`. Document run-script settings as `BRIDGEPLAY_<X>`; conf files reject
`NOTPROTON_*` (launch options still accept both).

**Gamefixes:** files only with evidence cited in a header comment (PCGamingWiki, umu-protonfixes, or a
`compat/runs/` test run). Read order (later wins): shipped `default.conf` < user `default.conf` <
shipped `<appid>.conf` < user `<appid>.conf` < Steam launch options. Never write user `gamefixes/`.

**Localization:** every user-facing string in both `Localizable.xcstrings` (app + installer) in
en, it, ru, zh-Hans; run-script alerts are English keys with `{1}`…`{9}` placeholders, commented
"Run script". Gate: `make l10ncheck` (`make alertcheck` for run-script strings).

**Commits/PRs/versions:** Conventional Commits (`feat(setup): …`, `fix(migration): …`, `docs: …`).
Fill every section of [.github/pull_request_template.md](.github/pull_request_template.md) with checks
actually run and what wasn't tested. Versions live only in `dylib/version.h`
(`BRIDGEPLAY_VERSION`/`BRIDGEPLAY_BUILD`; `NOTPROTON_VERSION` stays upstream-verbatim); never hand-edit
`Info.plist` versions. Bumps are separate `chore(release)` commits via `scripts/bump-version.sh`
(edits the file only — you commit). Committed version is always plain `X.Y.Z`; beta labels are stamped
at build time (`scripts/stamp-beta.sh`). See [docs/RELEASING.md](docs/RELEASING.md).

## Important Files

| File | Role |
|---|---|
| `Makefile` | Build graph + `CI_CHECKS` registry (new checks are targets added here), `MIN_VER`/`MINCHECK_VER`, `PAYLOAD_SIGN_IDS`, `TEST_PATHS`. |
| `scripts/build-local.sh` | Local full build in CI order; check-pass stamps; `scripts/worktree-seed.sh` for new worktrees. |
| `app/Package.swift` (+ `Package.resolved`) | SwiftPM targets/deps (Sparkle exact 2.10.1); prebuilt Wine resources enumerated here. `payload/` resource is conditional — missing payload builds, `InstallPayload` reports it. |
| `app/Sources/BridgeplayApp/Support/Launch.swift` | `@main` CLI/GUI dispatch. |
| `app/Sources/BridgeplayApp/App.swift` | SwiftUI `App` scene; `@State` models passed via `.environment(...)`. |
| `app/Sources/BridgeplayApp/Model/SteamInstaller.swift` | Patching Steam (`installIfChanged`, `allowsResigning`). |
| `app/Sources/BridgeplayApp/Model/FreeEngine*.swift`, `Support/SignedPin.swift`, `Model/NtdllPatcher.swift` | sha256 pins for engines/shipped binaries; pin mismatch throws / shows "Update & Set Up". |
| `app/Info.plist` | Bundle id `com.bridgeplay.Bridgeplay`, `LSMinimumSystemVersion 15.0`, Sparkle feed/key. |
| `dylib/core/loader.c` | `np_init` constructor / `np_fini`; sigdb pick (highest wins). |
| `dylib/feats/compat.c` | Compat-tool manifest emission (`bridgeplay-proton*`). |
| `dylib/feats/compat_run.sh` | Per-launch everything (6343 lines): verbs, `select_backend()`, `gamefix_reason`, launcher bundle, exec. |
| `dylib/embed_script.py`, `dylib/alert_strings.py` | Build-time codegen into `out/generated/*.h` — run `make` after editing their inputs. |
| `dylib/version.h` | Single version source. |
| `signatures/macos.arm64/*.json` | Steam function signatures (data). |
| `docs/ARCHITECTURE.md` | Folder→process map, "where new code goes". Start here for placement. |
| `docs/DEVELOPING.md` / `docs/BUILD-LOCAL.md` | Build/deploy/logs/checks tables; prerequisites, caches, timings. |
| `docs/WINECX.md` / `docs/GAMEFIXES.md` / `docs/RELEASING.md` | Wine pins + shipped-binaries table; gamefix spec; versions/signing/releases. |
| `compat/games.json` | Handwritten compat source of truth (`compat/README.md` is generated from it). |
| `pause-list/pause-list.json` | Handwritten; validate with `python3 scripts/pause-list.py check`. |

Generated, never hand-edit: `out/generated/compat_run.h`/`alert_strings.h`,
`app/Sources/BridgeplayApp/Resources/payload/**`, `compat/README.md`, Sparkle `appcast.xml` feeds,
`out/`, `build/`, `scratch/`, `app/.build/`. Secrets (`.env*`, `*.p12/key/cer`, Sparkle private key)
are gitignored — never commit.

## Runtime/Tooling Preferences

- **Machine:** Apple Silicon Mac, macOS 26+, **Xcode 27** (CI: `/Applications/Xcode_27.0.app`).
  Command Line Tools cannot build the app (no `actool`/`xcstringstool`); `Makefile` and
  `build-local.sh` auto-export `DEVELOPER_DIR` for their own process — never run `xcode-select`.
- **Version floors differ — don't conflate:** dylib/helpers compile for macOS 15.0 (`MIN_VER`);
  SwiftPM `platforms: [.macOS("15.0")]`; the app bundle minimum is also **15.0**
  (`LSMinimumSystemVersion`, `SetupChecks.minimumMacOS` — this branch's Intel floor), while
  `make mincheck` fails any bundle binary needing more than 26.0 and requires the main binary
  built against SDK 26.0+ (`MINCHECK_VER`/`GLASS_SDK`).
- **Package manager:** SwiftPM only. No Brewfile, `*.toml`, `.swiftlint.yml`, `*.xcconfig`, or
  entitlements file, and none is needed. Homebrew is ad hoc (`cmake mingw-w64 bison flex fontforge
  gpatch`); Python deps go in pinned venvs (`dmgbuild==1.6.7`, fonttools). Prerequisites gate in
  `scripts/build-local.sh`: `git make cmake curl python3 rsync lipo codesign ditto shasum`
  `i686-/x86_64-w64-mingw32-gcc`, keg-only bison. First build needs network (Dobby, Wine 11.15 pinned
  `2df1ee2…`, Proton tarball, Sparkle).
- **C toolchain:** `clang -std=c17 -O2 -Wall -Wextra -Werror=unguarded-availability-new`,
  frameworks CoreFoundation/CoreGraphics/IOKit; the Makefile cross-builds the non-host arch
  (`ARCH`/`OTHER_ARCH` from `uname -m`) so `notproton.dylib`, `iconmaker` and `appinfo` ship
  fat (real arm64 + x86_64 slices, `@rpath/notproton.dylib`); Dobby built static via cmake
  per arch (`build/dobby-<arch>`). The Swift app itself is host-arch (`swift build`); a place
  that ships both needs a per-arch app build.
- **Signing:** `make app` signs inside-out (payload Mach-O under explicit ids in `PAYLOAD_SIGN_IDS` —
  exhaustive, new helper ⇒ add entry — then Sparkle, then app; `--options runtime --timestamp` only
  for Developer ID). Ad hoc locally. No entitlements file exists. Release signing/notarization/Sparkle
  EdDSA key: [docs/RELEASING.md](docs/RELEASING.md) (`scripts/notarize.sh`, `scripts/release-local.sh`).
- **Env vars:** build/release use `BRIDGEPLAY_*` (`BRIDGEPLAY_SIGN_IDENTITY`, `_BETA*`, `_NOTARY_PROFILE`,
  `BRIDGEPLAY_FORCE_CHECKS=1`, `CHECK_JOBS`); runtime launch settings accept both `BRIDGEPLAY_*` and
  legacy `NOTPROTON_*`. Test-only gates: `NOTPROTON_OFFLINE=1`, `NOTPROTON_KEYCHAIN_TEST`,
  `NOTPROTON_TEST_WINE=1`, `BRIDGEPLAY_LIVE_DOWNLOAD=1` (see Testing).

## Testing & QA

The Makefile is the test registry — there is no per-suite runner. `make tests-list` prints `TEST_PATHS`:
`dylib/tests overlay-shim/tests app/Tests scripts/tests ntdll-patch/tests native-launch/tests
native-shim/tests installer/tests compat/tests` (plus `winemac-patch/tests`, `hwgl-shim/tests` wired
into checks but not listed). No coverage tooling anywhere — QA is pass/fail gates, not percentages.

```sh
make ci-checks        # ~70 checks in CI_CHECKS; parallel (CHECK_JOBS, default hw.ncpu), logs out/check-logs/
make <check>          # one suite: sigcheck envcheck warmcheck gamefixescheck detourcheck l10ncheck …
make app-tests        # Swift tests — canonical, links Sparkle where the test bundle looks for it
make scriptcheck runcheck   # lint workflow (Linux OK, shellcheck 0.12.0 pinned in CI)
make g1check          # strict subset where a skipped suite FAILS
```

**`skipped` ≠ passed.** A check missing its tool/input prints `==> <target>: … skipped` and exits 0.
Install the tool or report it didn't run. Only aggregates enforce this: `make ci-checks` exits 2 if any
check skipped; `g1check` fails skipped suites. Known skippers: `shellcheck`, `node`
(`panel-behavior`), `capstone`/`$CX_ROOT` (`ntdll-resolve`), Sparkle tools (`stablecheck`/`betacheck`
— build the app first or set `SPARKLE_BIN`).

**Frameworks by area:**

- **Swift:** Swift Testing (`import Testing`, `@Suite`/`@Test("sentence")`, `#expect`) in
  `BridgeplayAppTests` + `BridgeplayInstallerCoreTests`; `<Feature>Tests.swift`, sentence test names.
  Never bare `swift test` — `make app-tests` works around an Xcode 27 Sparkle rpath bug. Fixtures via
  `TestSupport.swift` (`scratchDirectory`, `scratchDefaults`). Heavy tests are env-gated
  (`NOTPROTON_OFFLINE=1` skips a real DXMT download; keychain/Wine/live-download/trash tests need their
  opt-in var named in the test file).
- **C (dylib):** standalone `*check.c` in `dylib/tests/`, often `#include`ing the `.c` under test so
  they run without Steam/Dobby; some build with ASan/UBSan. Exit code can be the assertion
  (`sigdb-fixtures` vs `EXPECTED`).
- **Shell (run script):** `dylib/tests/*check.sh` take `compat_run.sh` as `$1`, extract functions,
  stub PATH binaries in a `mktemp -d` sandbox (`warmcheck` fakes `wine`/`wineserver`).
- **Python:** stdlib `unittest` only; subject loaded by path, fixtures as JSON under `tests/fixtures/`.
  **Node:** `panel-behavior` runs 14 JS suites against `emit.c`. **Obj-C:** `overlay-shim/tests/*.m`.
  **ntdll:** `make detourcheck` (`shimcheck.py` over shipped payloads + unit tests).

**Excluded/manual by design:** `overlay-shim-tests` (needs Metal GPU), `anchorcheck`/`sigdb-fixtures`/
`ntdll-resolve` (need real Steam/CrossOver — covered hourly by `steam-canary.yml`), and actually
launching a game (`scripts/np-test-game.sh`, manual only, never CI). A new/significant engine needs a
real 32-bit game-from-Steam smoke test — `detourcheck` only proves register choice.

**Adding a check:** Makefile target in `CI_CHECKS` (folder in `TEST_PATHS` if new), keep the `SKIP`
guard idiom, make it finish in seconds. Run the checks your change touches; in PRs list checks run,
what wasn't tested, and macOS/Steam-build/engine/games tested on.
