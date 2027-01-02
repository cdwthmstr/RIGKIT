# Changelog

All notable changes to RIGKIT are documented here. The format follows Keep a Changelog and versions use semantic versioning.

## [Unreleased]

### Added

- Clay Potato bias presets (`Config/ClayPotato/claypotato.json` `biasPresets`, `Get-ClayPotatoBiasPresets`): numbered presets with base values and descriptions (`Off +0.00`, `Subtle +1.00`, `Light +3.00`, `Medium +6.00`, `Strong +10.00`, `Max +15.99`) plus the existing custom decimal entry from `0.00` to `+15.99` in the Texture Bias menu and Change Bias flow.
- Clay Potato safe Change Bias flow (`Get-ClayPotatoManifestIntegrity`, `Get-ClayPotatoBiasChangePreview`, `Invoke-ClayPotatoBiasChange`, menu option `[7]`): lists active manifests with game name, current bias, and proxies; verifies every installed file hash from the manifest; previews old bias to new bias; requires typed `BIAS`; rewrites only `claypotato.ini`; refreshes manifest `bias`, `installedSha256`, `updatedAt`, and `biasHistory`; blocks missing or tampered files; and keeps existing restore flows working. A full game restart is required to load the new bias.
- Read-only Check for Updates (`Core/Updates.ps1`, main hub `[U]`, System Health & Tools `[U]`, CLI `-CheckUpdate` and `-CheckUpdate -Json`): makes one public GitHub latest release request on demand, compares versions, shows current vs latest with release and asset links, and handles offline, rate-limited, and missing-release responses gracefully. No telemetry, background polling, auto-download, or auto-install.
- Clay Potato dynamic D3D11 load hint detection (`ClayPotatoScanner.cs`, `Get-ClayPotatoFeatureReport`): for x64 executables with no static `d3d11.dll` imports, bounded ASCII/UTF-16LE raw string scanning looks for `d3d11.dll` plus `D3D11CreateDevice` or `D3D11CreateDeviceAndSwapChain`, combined with `LoadLibrary*`/`GetProcAddress` imports from kernel32/kernelbase/library-loader API-set DLLs. Scan, JSON, and feature reports expose `dynamicD3D11Hint`, `dynamicD3D11OptInAvailable`, and `dynamicD3D11` evidence as `DETECTED, OPT-IN REQUIRED`; the D3D11 proxy is never added automatically.
- Clay Potato explicit dynamic D3D11 opt-in (`New-ClayPotatoInstallPlan -AllowDynamicD3D11`, `Invoke-ClayPotatoInstall` metadata, `safety.dynamicOptInToken`): interactive preview/install prompts for typed `D3D11`, records `dynamicOptIn`/`detection` proxy metadata and `dynamicD3D11Hint`/`dynamicD3D11OptInUsed` in results and manifests, and works with existing tamper checks, Change Bias, and typed `RESTORE` cleanup while warning that dynamic loading is heuristic and unsigned proxies may fail or be rejected by anti-cheat/online services.
- Clay Potato interactive summary cards (`Format-ClayPotatoInstallPreviewCard`, `Format-ClayPotatoInstallResultCard`, `Format-ClayPotatoRestorePreviewCard`, `Format-ClayPotatoRestoreResultCard`, `Format-ClayPotatoBiasChangePreviewCard`, `Format-ClayPotatoBiasChangeResultCard`): compact color-coded cards with readable status labels (`[READY]`, `[BLOCKED]`, `[INSTALLED]`, `[RESTORED]`, `[BIAS UPDATED]`, `[OK]`, `[OPT-IN]`, `[OPT-IN REQUIRED]`) and concise prompts for preview, install, restore, and Change Bias. Plain `Format-*`/`preview.lines`, CLI `-GameScan`, `-Json`, redirected output, and `NO_COLOR` remain uncolored and backwards-compatible.
- Clay Potato Tested Games card and menu item `[T]` (`Config/ClayPotato/claypotato.json` `testedGames`, `Get-ClayPotatoTestedGames`, `Format-ClayPotatoTestedGamesCard`): config-driven experimental tested-game list showing executable, API/proxy setup, tested bias values, no-grass fallback state, and notes for Paladins and FL84 Reborn, plus a compact `Tested:` summary in the Clay Potato menu header. The list is informational only and does not auto-select targets or guarantee compatibility.
- Clay Potato manifest last-edit summaries (`Get-ClayPotatoManifestLastEdit`, `Format-ClayPotatoLocalTimeText`): active manifest lists, Change Bias and Restore menus, preview cards, and result cards now show the latest recorded edit as a local timestamp, such as `Installed at`, `Bias +3.00 -> +6.00 at`, or `Restored / uninstalled at`, persisted in each manifest across sessions.
- Clay Potato known-incompatible target guard (`Config/ClayPotato/claypotato.json` `incompatibleGames`, `Get-ClayPotatoIncompatibleGames`, `Get-ClayPotatoIncompatibleGame`): ROS Legacy (`ros64.exe` under a `ROS Legacy` path) is marked `[BLOCKED]` because Mirae Labs Launcher shows a graphics proxy notice and refuses gameplay when a graphics proxy DLL is attached; preview/install are blocked without bypassing the notice, existing manifests remain restorable, and the tested games card shows ROS Legacy with a `[BLOCKED]` badge.

### Changed

- Clay Potato Lab, README, and CLI help document bias presets, the hash-checked Change Bias flow, the explicit update check, dynamic D3D11 hint evidence and opt-in requirements, manifest fields, interactive summary cards, the experimental tested games list, and anti-cheat/online policy caveats.

### Fixed

- Clay Potato No Grass discovery now selects a valid plaintext `Engine.ini` even when an unrelated `Engine.ini.Encrypt` profile exists elsewhere (such as FL84 Reborn's launcher profile), showing an informational warning while keeping encrypted files untouched; games with no plaintext `Engine.ini` or with an encrypted sibling beside the plaintext config remain blocked or unavailable with clay-only fallback.

## [4.1.0] - 2027-01-02

### Added

- Config-driven GPU / Performance Tweaks (`Config/LowSpec/gpu-tweaks.json`, `Modules/LowSpec/GpuTweaks.ps1`): Game Mode, Game DVR off, HAGS, Shader Cache Size (4 GB), Ultimate Performance, Fullscreen Optimization FIX, and NVIDIA / AMD gaming presets. Entries are filtered by detected GPU vendor and Low-Spec tier, appear as suggestions after a tier recommendation without auto-applying, and support dry-run preview, selective apply, snapshot before apply, and the shared Undo Last Apply engine. The vendor presets only write Windows MMCSS scheduling values; the config contains no Appx or app-removal entries.
- Expanded Network & Ping Center (`Modules/NetworkTools.ps1`, `Config/oui-vendors.json`): batch TCP port probe, live traceroute, CIDR/list batch ping, forward and reverse DNS with custom server, read-only DNS leak/resolver check, HTTP/HTTPS probe without body download, MTU discovery, ARP and routing view, subnet/IP calculator, offline MAC vendor lookup, flush DNS, DHCP preview plus release/renew, and validated gateway admin page launcher. The network menu is grouped into five submenus: Ping & Trace, Ports & HTTP, DNS & DHCP, Adapters & Routing, and Diagnostics & Calculators.
- Native Debloat & Apps module `[7]` (`Modules/Debloat/Debloat.ps1`, `Config/Debloat/debloat.json`): exact Appx allowlist, Safe default profile, Extended profile, protected system pattern guard, preview-first plan, typed `REMOVE` confirmation, per-result manifest in `Backups\Debloat_<timestamp>.json`, and removal log in `Logs\debloat.log`. It is a native RIGKIT module and does not wrap a remote WinUtil script.
- Experimental Clay Potato Lab (`Modules/ClayPotato/ClayPotato.ps1`, `Modules/ClayPotato/ClayPotatoScanner.cs`, `Config/ClayPotato/claypotato.json`, `Config/ClayPotato/signatures.json`) under GPU Tweaks `[C]`: read-only PE import scanning with IAT RVA, IAT file offset, and hint/name RVA reporting; bounded ASCII/UTF-16LE signature catalog scanning with file offsets, RVAs, and sections; plaintext versus encrypted UE4 config discovery; and per-feature availability reporting for Full Clay Potato and No Grass / Vegetation. It never attaches to processes, never reads or patches live memory, and never decrypts or bypasses `.ini.Encrypt` configs.
- CLI `-GameScan [path]` and `-GameScan [path] -Json`: read-only Clay Potato game scan for an optional `.exe` or folder, emitting static offset and feature-availability results.
- Full Clay Potato experimental local x64 `d3d11.dll` sampler-bias proxy (`Modules/ClayPotato/Native/d3d11_proxy.cpp`, `probe.cpp`, pinned `x64/d3d11.dll`): a local proxy, not official DXVK, that forwards `D3D11CreateDevice` and `D3D11CreateDeviceAndSwapChain` to `System32\d3d11.dll`, patches `ID3D11Device` vtable index 23 (`CreateSamplerState`), adjusts `MipLODBias` from `claypotato.ini`, skips mip-less and comparison samplers by default, and supports bias `0.00` to `+15.99` with native D3D11 clamping. Pinned by SHA256 in `Config/ClayPotato/claypotato.json`.
- Full Clay Potato experimental local x64 `d3d9.dll` sampler-bias proxy (`Modules/ClayPotato/Native/d3d9_proxy.cpp`, `probe9.cpp`, pinned `x64/d3d9.dll`): a local proxy, not official DXVK, that exports all 17 standard `System32\d3d9.dll` entry points and forwards them to the real system DLL, patches `IDirect3D9` vtable index 16 (`CreateDevice`) and `IDirect3D9Ex` index 20 (`CreateDeviceEx`), hooks `IDirect3DDevice9` index 69 (`SetSamplerState`), index 16 (`Reset`), and state-block create/end hooks plus `IDirect3DStateBlock9` index 5 (`Apply`) to re-enforce bias, and adjusts `D3DSAMP_MIPMAPLODBIAS` for stages 0 through 15 from the shared `claypotato.ini`. Pinned by SHA256 in `Config/ClayPotato/claypotato.json` (`proxy9`).
- Clay Potato scanner and planner now report static `d3d9.dll` imports and IAT/file offsets alongside `d3d11.dll`, include bounded D3D9 `Direct3DCreate9` and `D3DPERF_*` signature markers, select `d3d9.dll`, `d3d11.dll`, or both proxies from the target's supported static imports, install both DLLs plus one shared `claypotato.ini` for DX9+DX11 targets, skip an API with unsupported imports with a warning when the other API is supported, and record the full proxy list in manifests and restore allowlists.
- No Grass / Vegetation config-only feature: appends a marked `[SystemSettings]` block with UE4 grass/foliage discard and density cvars to a plaintext `Engine.ini`, marks encrypted `.ini.Encrypt` profiles as blocked, and records the original config backup in the per-game manifest. If no-grass is requested but blocked or unavailable, the preview warns and the install falls back to clay-only with no config edit, recording `requestedNoGrass`, `noGrassSkipped`, and the effective `includeNoGrass=false` in the manifest; encrypted configs are never decrypted or bypassed.
- Clay Potato install and restore safety flow: preview-first plan with blockers, warnings, and conflicts; typed `OVERWRITE` for existing wrapper files; typed `CLAY` to install; per-game manifest in `Backups\ClayPotato\`; typed `RESTORE` preview with tamper checks; and logging in `Logs\claypotato.log`.

### Changed

- Network-changing actions now require explicit confirmation or a dry-run preview: DNS switcher changes require typed `YES` and flush DNS, adapter restart, deep reset, and DHCP release/renew require typed `YES`, and opening the gateway admin page asks `Y/N` after validating the gateway URL.
- Low-Spec registry helpers support `MultiString` and `Binary` values, and the power action supports the Ultimate Performance profile alongside the existing power plans.
- The main hub now lists module `7` Debloat & Apps while keeping modules `1` through `6` in their existing positions.
- GPU Tweaks menu now includes `[C] Clay Potato Lab (Experimental)` and documents its read-only offset scan, local D3D9/D3D11 proxies, no-grass config flow, and clay-only fallback.
- README documents the GPU tweak schema, the network submenu map, the Debloat flow, Clay Potato Lab, the `-GameScan` CLI flag, the updated safety rails, and the updated module layout. The published `v4.0.0` release tag and release assets remain unchanged, and `v4.1.0` is the new release for these changes.

### Safety

- Debloat apply requires an explicit `-Approved` switch plus a valid preview plan, re-validates every target against the allowlist and protected patterns, and refuses protected or non-allowlisted package IDs.
- The DNS leak/resolver check is read-only and only sends DNS queries to `whoami.akamai.net` and `o-o.myaddr.l.google.com` when the user runs it. MAC vendor lookup uses the offline OUI table and never contacts an API.
- Clay Potato Lab is experimental and educational only with user-accepted risk: read-only static PE/config/signature scans, bounded dynamic-hint string checks, no live process memory access, no anti-cheat bypass, and no encrypted config decryption. Dynamic D3D11 hint detection is heuristic only and never automatic: it requires explicit typed `D3D11` opt-in, still warns that runtime loading may fail and unsigned proxies may trigger anti-cheat/online rejection, and is recorded in the manifest for reversible typed `RESTORE`. Installs refuse Windows system folders, write only the selected game's proxy files (`d3d9.dll` and/or `d3d11.dll` plus shared `claypotato.ini`) and selected plaintext `Engine.ini`, back up conflicts/config originals, require typed `OVERWRITE` (when needed) and `CLAY`, and restore only manifest-recorded files after typed `RESTORE` with hash/tamper checks. Blocked or unavailable no-grass falls back to clay-only with no config edit and manifest metadata, and encrypted configs are never decrypted or bypassed. The local unsigned proxy DLLs may conflict with overlays or anti-cheat/online policies, and no FPS gain is promised.
- Existing Low-Spec guarantees remain: vendor-neutral Windows-level tweaks only, HAGS default-No double confirmation, Tier 1 `AGGRESSIVE` confirmation, snapshot and undo, and AMD UMD profiles gated to AMD `\UMD` slots.

## [4.0.0] - 2026-12-28

### Added

- Smart hardware scoring for Low-Spec Mode (`Config/LowSpec/scoring.json`): RAM, CPU cores, system disk type, GPU class, and VRAM are detected and normalized to a 0-100 score.
- GPU classification (`Integrated`, `Discrete`, `Virtual`, `Generic`, `Unknown`) and real VRAM detection from the driver registry (`HardwareInformation.qwMemorySize`) with WMI fallback.
- Hybrid GPU handling: the strongest adapter (discrete over integrated) is used for scoring on laptops with both.
- Low-Spec warning system: preview warnings, a dedicated HAGS medium-risk warning with default-No confirmation, an extra confirmation for Tier 1 - Aggressive, and a non-reversible cache clean notice.
- Beginner guide `[I]` with a tier comparison matrix, per-tier ON/OFF with why/pros/cons, and an action reference table.
- New GitHub-ready README with pixel-art logo, badges, a hub hero, real UI showcase screenshots for every main toolkit module, setup guide, scoring tables, FAQ, and documentation.
- Contributing guide, security policy, and GitHub issue and pull request templates.
- `-Detect -Json` now includes `gpu.kind`, `gpu.vramMB`, `hasDiscrete`, `bestName`, `bestKind`, `bestVramMB`, `diskType`, and `osBuild`.

### Changed

- Renamed from AMD TOOLKIT v3.0.0-rc4 to RIGKIT v4.0.0 and moved hardware detection into `Core/Detect.ps1`.
- GPU Tweaks is now a two-page hub: `[L]` Low-Spec Mode (all GPUs) and `[A]` AMD UMD Profiles (AMD only).
- Low-Spec tiers use `minScore` thresholds from `Config/LowSpec/tier-*.json`; legacy `when` rules remain as a fallback.
- System disk detection reports `NVMe` separately from `SSD`, matching the scoring configuration.
- Low-Spec preview subtitle uses plain English for consistent UI copy across all modules.
- Borderless console keeps its resize frame, so dragging any window edge or corner resizes the UI when display scaling makes the layout cramped.

### Fixed

- Microsoft Basic Display Adapters are classified as Generic before virtual-adapter checks.
- Vendor suffix tokens such as `(TM)` and `(R)` are normalized before GPU kind matching, fixing devices like Radeon R5 Graphics and integrated Intel Arc graphics.
- `UmdSlot` prefers the active AMD slot on multi-GPU systems.
- Low-Spec guide and preview line widths stay within the 118-character console target.

### Safety

- Low-Spec undo snapshot is saved to `Backups\LowSpec_<timestamp>.json` before any write.
- Registry values are snapshotted with their existence state so undo can remove values that did not exist before.
- `Logs/` and `Backups/` are git-ignored so personal logs and registry backups stay out of the repository.

## [3.0.0-rc4] - Previous AMD-only toolkit

- AMD UMD potato profiles (Levels 1-6, Hybrid, live registry diff, reset to stock).
- Diagnostics, cleaner, network tools, health modules, privacy toggles, and backup vault.
