# OptiScaler spike evidence (Task 0 gate)

Date: 2026-12-12. Machine: Intel Mac (x86_64), Bridgeplay WineHQ 11.15 engine
(DXMT backend). Pinned payload: upstream OptiScaler v0.9.5
(`OptiScaler.current`, archive sha256
`77e3ed76bed04e1fb32bacb5a72799ff172f3da22ed5231c0cf3e84fe6761662`).

## Run 1 — Drink the Ocean Demo (Godot, Vulkan→MoltenVK)

Proxy installed as `winmm.dll` next to the exe, ini `LogLevel=0`, FG unset
(upstream default off). Wine log:

```
Util::DllPath S:\steamapps\common\Drink the Ocean Demo\WINMM.dll
CheckWorkingMode OptiScaler working as winmm.dll, system dll loaded
Config::Reload Trying to load ini from: ...\Drink the Ocean Demo\OptiScaler.ini
OptiScaler v0.9.5-final (90d9568) loaded
```

Game rendered normally for minutes afterwards (MoltenVK swapchain lines
continue in the log). Godot makes no DLSS calls, so no upscaler swap was
exercised — load/init only. Files left in place (removal: delete
`winmm.dll`, `OptiScaler.ini`, `amd_fidelityfx*.dll` from the game dir).

## Run 2 — Black Myth: Wukong Benchmark Tool (UE5, D3D12 via DXMT)

Appid 3132990. Streamline + nvngx_dlss present under
`Engine/Plugins/Runtime/Nvidia/`. Same proxy install into
`b1/Binaries/Win64/`, launched via Steam → `bridgeplay-proton-winehq`.
Launcher wine log:

```
Config::Reload Trying to load ini from: ...\b1\Binaries\Win64\OptiScaler.ini
OptiScaler v0.9.5-final (90d9568) loaded
CheckWorkingMode OptiScaler working as winmm.dll, system dll loaded
HookFSR2ExeInputs Trying to hook FSR2 methods
HookFSR3ExeInputs Trying to hook FSR3 methods
Init done
DLL_PROCESS_DETACH / Unloading OptiScaler        (~1.1s after Init done)
```

The game then exited. **Control run** (same launch, OptiScaler files
removed): also exited pre-window — `bridgeplay-run.log`:
`backend=dxmt (auto-detected)`, `game exited status=46 after 42s`,
`no first window noted`. Identical failure without OptiScaler.

## Verdict

- **Proxy load + full init under both WineHQ/DXMT titles: proven.**
  OptiScaler hooks FSR2/FSR3 inputs and completes init (`Init done`) inside
  real games on this stack.
- **Menu: proven on DXMT/Vulkan** (DTO, 2026-12-12 evening, see Addendum);
  upscaler swap still unverified. The only DLSS-capable
  title available (Wukong benchmark, UE5) dies during early D3D12 init
  under DXMT on Intel hardware with or without OptiScaler — exit 46, no
  window ever appears. This is a title/backend limitation, not an
  OptiScaler failure: identical behaviour in the control run.
- **D3DMetal backend: untestable on Intel** (WineCX engine is
  Apple-silicon-only; see StatusView). Needs an Apple-silicon Mac.
- Frame generation remains assumed-broken under Metal translation and is
  shipped off (generated ini), unchanged by this spike.

Next gate attempt needs a DLSS D3D12 title that survives DXMT early init on
Intel (or an Apple-silicon run for the D3DMetal column).

## Addendum — menu confirmed (2026-12-12, same evening)

After launch-time placement (`compat_run.sh` `optiscaler_stage`, commit
305c971) landed DTO's files automatically, the user opened the OptiScaler
menu in-game (Home key, `fn+←`; screenshot by user 21:23): full ImGui menu
renders over the running game on the DXMT/Vulkan path — Frame Generation
None, FSR hook inputs listed, live frametime graph. The menu's own banner
notes DTO has no XeSS/DLSS option to swap from ("Please select XeSS as
upscaler from game options…"), so the swap itself remains unverified; the
present-path menu verdict for DXMT is positive.

DX12 path confirmed the same evening: switching DTO's Graphics API to
DirectX 12 and relaunching shows full OptiScaler init (`Init done`, FSR2/3
hooks, no `vkQueueSubmit` Vulkan hook line) and the menu opens there too
(user screenshot, Keybinds section visible). Menu verdict: positive on
both renderer paths under DXMT.
