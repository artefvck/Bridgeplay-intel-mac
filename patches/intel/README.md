# Intel Mac support — upstream NotProton patch series

These patches carry the dylib/build half of the Intel Mac port to
[NotProton](https://github.com/NotProtonNot/NotProton), whose sources have
diverged from this fork (extra hooks such as `hook_ceg.c`, different
`compat.c` probes, a differently formatted `Makefile`). They were adapted by
hand against upstream `main` at `465b2d7c2a9e2338ce0aa56f111fbc744f0ce0d2`
and verified to compile (syntax check, both archs) on that tree.

Apply in order from the NotProton repo root:

```sh
git apply patches/intel/0001-dylib-arch-support.patch
git apply patches/intel/0002-build-dual-arch.patch
make dobby && make dylib   # produces a fat notproton.dylib (arm64 + x86_64)
```

## What the patches do

- `0001`: per-arch Dobby hook context (`np_hook_ctx_t`, `NP_HOOK_ARG0`–`ARG3`,
  `NP_HOOK_TOOL_REG`), x86_64 prologue detection in the resolver, an
  AOB-only anchor stub for x86_64 (the ADRP walker is arm64-only), per-slice
  signature directory (`signatures/macos.x86_64/` on Intel), and fail-soft
  gates for the arm64-only probes in `compat.c`/`usershortcuts.c`.
  `hook_ceg.c` uses `NP_HOOK_ARG1`–`ARG3`; register layout matches Dobby's
  `x86_64` context in `dobby.h`.
- `0002`: `ARCH`/`OTHER_ARCH` from `uname -m`, Dobby built per arch under
  `build/dobby-<arch>`, real x86_64 slice replaces the stub
  (`dylib/stub_x86_64.c` becomes unused), fat binary via `lipo`.

## Not in the patches

- The Swift app changes (setup flow, WineHQ engine selection, arch-aware
  signature install). Upstream's app is a different codebase; the equivalent
  there is: on Intel, offer the free WineHQ engine (Gcenx `macos-x64` Wine
  11.15, verified working natively) instead of WineCX/D3DMetal, skip the
  Graphics/GPTK step, and install signatures into `macos.x86_64/`.
- An Intel signature database. `signatures/macos.x86_64/*.json` still has to
  be authored from a real Intel Steam build — until then the x86_64 slice
  loads fail-soft with steamclient hooks off (never guesses an address).
- `dylib/stub_x86_64.c` deletion (left in place; harmless).

## Verification performed here

- Bridgeplay branch `feat/intel-mac-support`: fat dylib + helpers built for
  real (`lipo -info` shows both slices); C syntax sweep 0 fails on both archs.
- Upstream tree + these patches: C syntax sweep 0 fails on both archs.
- Intel Wine: the pinned Gcenx `wine-devel-11.15-macos-x64.tar.xz`
  (sha256 matches `FreeEngine.current`) — `bin/wine`, `wineserver` and
  `winemac.so` are native x86_64; `wine --version` and a `cmd` builtin run
  natively on x86_64 macOS, WoW64 prefix (`syswow64/`) created. DXMT's
  `winemetal.so` in the pinned archive is x86_64; DXVK DLLs are Windows PE.
