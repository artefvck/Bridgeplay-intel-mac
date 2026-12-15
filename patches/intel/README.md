# Intel Mac support — upstream NotProton patch series

These patches carry the dylib/build half of the Intel Mac port to
[NotProton](https://github.com/NotProtonNot/NotProton), whose sources have
diverged from this fork (extra hooks such as `hook_ceg.c`, different
`compat.c` probes, a differently formatted `Makefile`, a differently shaped
app). They were adapted by hand against upstream `main` at
`0da2459` (1.3.1 + 20 commits; 0002's Makefile hunk needed hand adaptation
for upstream's changed `.PHONY` context, and 0013's island hunks for its
`remap_words` rewrite plus new arm64-only islandcheck cases) — and verified
on a pristine clone of that tree: the series applies cleanly in order, the C
syntax sweep is clean on both archs, and `make dobby && make dylib` links a
real fat `notproton.dylib`. 0013 came from running the patched tree on a
real x86_64 host (see Verification).


Apply in order from the NotProton repo root (either `git apply` each file,
or `git am` the series):

```sh
for p in patches/intel/00*.patch; do git apply "$p"; done
make dobby && make dylib   # produces a fat notproton.dylib (arm64 + x86_64)
make helpers-install sigdb-install
```

## Audit map (NotProton arm64 assumptions → patch)

Breaking on Intel without a patch:

- `Makefile`: `ARCH := arm64`, single-arch Dobby, `stub_x86_64.c` slice,
  arm64-only signature staging → `0002`, `0009`.
- `dylib/hooks/hooks.h` + `hook_compat.c`: `arm64_ctx` register access
  (`x0`–`x7`, `x21`) in every instrument → `0001` (`np_hook_ctx_t`,
  `NP_HOOK_ARG0`–`ARG3`, `NP_HOOK_TOOL_REG`), `0003` (`NP_HOOK_RETVAL`
  for the `x0` writes on x86_64).
- `dylib/resolver/aob.c`: AOB scan stepped 4 bytes (arm64 alignment) →
  `0003` (byte-step on x86_64; arm64 keeps the 4-byte stride).
- `dylib/resolver/anchor.c`: ADRP/BL walker + `__objc_stubs` strides are
  arm64-only → `0001` (AOB-only stub), `0007` (the data-walking RTTI
  pass is arch-neutral and was hoisted out of the arm64 guard; the
  `fn & 3` alignment tell is arm64-only).
- `dylib/resolver/resolver.c`: prologue shape check (`stp x29,x30`) and
  4-byte alignment gate reject every x86_64 hit → `0001`.
- `dylib/core/loader.c`: signature directory hardcoded `macos.arm64` →
  `0001` (per-slice), staged by `0009`.

Fails soft without a patch (wrong results, silently degraded):

- `compat.c` probes decode arm64 instruction shapes (`mov x0,#…` heads,
  `ldr x8,[x19,#off]` layouts, `ShowLaunchOptions` frame forms) →
  `0005` (x86_64 layout probes adapted to NotProton's probe idiom —
  its head-probe detector differs from this fork's byte compares, so
  the patch parks the arm64 probes and plants NP-idiomatic fallbacks
  rather than transliterating this fork's decoders).
- `webui.c` registry walks read arm64 `adrp` chains → `0006`.
- `usershortcuts.c` tree-node walk decodes arm64 `ldr` shapes → `0007`
  (minimal ModRM/SIB decoder for the shapes the walk reads).
- `hook_compat.c` oslist gate / local-redirect instruments write
  registers the x86_64 patterns don't land on → `0004` (skipped on
  x86_64; Bridgeplay `823c688`+`b1de535`).

Correct as-is (arch-neutral, no patch):

- Engine picks in `compat_run.sh` key off `wine_unix` (`aarch64-unix` vs
  `x86_64-unix`), not host arch; the rosetta flavor already selects the
  x86_64-unix tree on Intel. The one runtime gap is Vulkan: on x86_64
  the loader enumerates MacPorts *and* Homebrew MoltenVK → `0010` pins
  one ICD (user/env selection wins, incl. `NOTPROTON_ENV_*`).

## The patches

- `0001`: per-arch Dobby hook context, x86_64 prologue detection,
  AOB-only anchor stub, per-slice signature directory, fail-soft gates
  for arm64-only probes. (Previous series' 0001, rebased.)
- `0002`: dual-arch build — `ARCH`/`OTHER_ARCH` from `uname -m`, Dobby
  per arch, real x86_64 slice, fat via `lipo`. (Previous series' 0002,
  rebased onto `bbcf0fd`.)
- `0003`: byte-step AOB scan on x86_64; `NP_HOOK_RETVAL` register
  accessor (Bridgeplay `3eef4dd`).
- `0004`: skip oslist-gate and compat-tool local-redirect instruments
  on x86_64 (Bridgeplay `823c688`, `b1de535`).
- `0005`: x86_64 compat-layout probes (Bridgeplay `fcdfe48`).
- `0006`: x86_64 WebUI registry probes (Bridgeplay `5363c3b`).
- `0007`: x86_64 shortcuts layout probe + shared RTTI walker
  (Bridgeplay `6a70dd6`).
- `0008`: `signatures/macos.x86_64/1794536281.json` — 24 AOB-only
  signatures (Bridgeplay `e0366d5`), verified below.
- `0009`: fat `iconmaker`/`appinfo`/`ownlaunch`; `macos.x86_64/`
  signature staging in `sigdb-install` and `app-payload`
  (Bridgeplay `5f46a1f` remainder).
- `0010`: pin a single MoltenVK ICD on x86_64 launches
  (Bridgeplay `3b88e36`+`82eef83`, adapted to NotProton's launcher;
  its `envok` validator is already generic).
- `0011`: skip the arm64 Wine cross-build on x86_64 hosts
  (Bridgeplay `5a52a52`).
- `0012`: don't require the arm64 lsteamclient on Intel hosts —
  `BridgePayload.entries` and `PayloadInspector.expand` gate the
  `aarch64-unix` entry to arm64 (Bridgeplay `66c64a1`).
- `0013`: x86_64 island redirects + test-harness fixes, from running
  the patched tree on a real x86_64 host. `core/island.c` gains the
  FF25 stub-slot decode, a RIP-relative direct-load scan, and a rel32
  trampoline in `np_redirect_code` (without it `hook_launch`'s
  `V_ParseShellCommandLinePOSIX` redirect stays off on Intel);
  `anchorcheck` counts AOB-kind rows as resolved by their pattern
  (the x86_64 anchor stub returns 0 by design, so the test could
  never pass an AOB-only database) and picks the per-arch sigdir;
  rumble's arm64-shape decoders are explicitly gated off on x86_64.

## Coverage of `feat/intel-mac-support`

Mapped above: `c78baec`, `4f9da85`, `bb37538` (→0001), `5f46a1f` (→0002,
0009), `3eef4dd` (→0003), `823c688`, `b1de535` (→0004), `fcdfe48`
(→0005), `5363c3b` (→0006), `6a70dd6` (→0007), `e0366d5` (→0008),
`5a52a52` (→0011), `3b88e36`, `82eef83` (→0010), `66c64a1` (→0012).

Not ported, deliberately:

- BridgeplayApp Swift (setup/WineHQ prefetch `425a944`, status rows
  `6a85358`, aurora throttle `eaf1236`, sigdb-missing warning
  `59fe855`/`2e474d1`, auto-update toggle `34106fd`, VKD3D i18n
  `548a67a`, signing identity `91e37bb`, ntdll pin `0743581`): upstream's
  app is a different codebase with different models (`BridgePayload`
  aside, ported in 0012). NotProton has no aurora `TimelineView` and no
  WineHQ/Gcenx engine; its Intel path is CrossOver's `x86_64-unix` tree
  via the rosetta flavor. The sigdb-missing warning is the main gap —
  upstream's loader fail-soft covers correctness, so this is UX only.
- Scripts/tests/docs (`b45b2eb`, `5a4cdbf`, `1890d8a`, `1e887ac`,
  `1798331`, `4f013f8`): Bridgeplay-repo artifacts, no upstream twin.
- `8519362` (Xcode 26.6 app build) and `ed3deb4` (icon schema): build
  environment / Bridgeplay icon tooling. Note upstream's app does not
  build cleanly under this machine's older Xcode (pre-existing
  `SupportedRunner`/`SystemStatus` type-check failures, identical with
  and without this series) — build the app with Xcode 26.6 per
  `8519362`'s recipe.

Known gaps in the x86_64 slice:

- The four CEG signatures (`CDRM::*`, `CClientDRMDownloadJob::*`,
  `CWorkItemFunctionCall::ThreadProcess`) are `optional` and absent
  from the x86_64 database — the RTTI type name is not present in
  either slice of build 1794536281, so no AOB could be derived
  mechanically. CEG hooks stay off on Intel; everything else resolves.
- `dylib/stub_x86_64.c` deletion (left in place; harmless).

## Verification performed here

- Pristine NotProton clone at `0da2459` + this series: `git am` applies
  cleanly in order; `make islandcheck` green on x86_64 (the adapted
  rel32 redirect lands, patched pages stay r-x); `make dobby && make
  dylib` links a fat dylib (`lipo -info`: x86_64 + arm64). At the
  previous base `bbcf0fd` the same checks plus the C syntax sweep on
  both archs (36 dylib sources) and fat helpers were verified.
- `0008` against a real Intel Steam (build 1794536281): all 24 AOBs
  sole-match (21 in `steamclient.dylib`'s x86_64 slice, 3 in
  `steamui.dylib`'s), each landing exactly on its recorded
  `func_addr_this_build` (after `match_offset` where present).
- `0010` unit-run: pins `/opt/local/.../MoltenVK_icd.json` on x86_64,
  no-ops on arm64 and when the user preset a selection.
- `0011` dry-run: `make -n bridge ARCH=x86_64` skips both arm64 steps;
  `ARCH=arm64` keeps them; `app-payload` drops the aarch64 entry on
  x86_64.
- `0012`: no new diagnostics in the touched files (the app's
  pre-existing build failures above are unchanged).
- `0013` on a real x86_64 host (Ryzen Hackintosh, macOS 15):
  `make anchorcheck` green end-to-end — anchorcheck resolves 24/24
  against the installed (dlopen'd) steamclient/steamui x86_64 slices
  and the byte-pattern fallback check passes; rumblecheck --live
  skips by design; islandcheck synthetic cases pass on x86_64
  (stub decode, direct-load scan, real redirect landing) and
  islandcheck --live decodes all 3 installed stubs with 0 direct
  loads.
- Intel Wine (earlier verification, still the pin): Gcenx
  `wine-devel-11.15-macos-x64.tar.xz` — `bin/wine`, `wineserver`,
  `winemac.so` native x86_64; `wine --version` and a `cmd` builtin run
  natively; WoW64 prefix created. DXMT's `winemetal.so` there is
  x86_64; DXVK DLLs are Windows PE.
