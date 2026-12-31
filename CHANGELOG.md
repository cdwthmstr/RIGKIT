# Changelog

All notable changes to RIGKIT are documented here. The format follows Keep a Changelog and versions use semantic versioning.

## [Unreleased]

### Added

- Config-driven GPU / Performance Tweaks (`Config/LowSpec/gpu-tweaks.json`, `Modules/LowSpec/GpuTweaks.ps1`): Game Mode, Game DVR off, HAGS, Shader Cache Size (4 GB), Ultimate Performance, Fullscreen Optimization FIX, and NVIDIA / AMD gaming presets. Entries are filtered by detected GPU vendor and Low-Spec tier, appear as suggestions after a tier recommendation without auto-applying, and support dry-run preview, selective apply, snapshot before apply, and the shared Undo Last Apply engine. The vendor presets only write Windows MMCSS scheduling values; the config contains no Appx or app-removal entries.
- Expanded Network & Ping Center (`Modules/NetworkTools.ps1`, `Config/oui-vendors.json`): batch TCP port probe, live traceroute, CIDR/list batch ping, forward and reverse DNS with custom server, read-only DNS leak/resolver check, HTTP/HTTPS probe without body download, MTU discovery, ARP and routing view, subnet/IP calculator, offline MAC vendor lookup, flush DNS, DHCP preview plus release/renew, and validated gateway admin page launcher. The network menu is grouped into five submenus: Ping & Trace, Ports & HTTP, DNS & DHCP, Adapters & Routing, and Diagnostics & Calculators.
- Native Debloat & Apps module `[7]` (`Modules/Debloat/Debloat.ps1`, `Config/Debloat/debloat.json`): exact Appx allowlist, Safe default profile, Extended profile, protected system pattern guard, preview-first plan, typed `REMOVE` confirmation, per-result manifest in `Backups\Debloat_<timestamp>.json`, and removal log in `Logs\debloat.log`. It is a native RIGKIT module and does not wrap a remote WinUtil script.
- Experimental DXVK Color LOD Lab (`Modules/Dxvk/Dxvk.ps1`, `Config/Dxvk/dxvk-packages.json`, `Config/Dxvk/DXVK-LICENSE.txt`) under module `[2]` GPU Tweaks as `[D] DXVK Color LOD Lab (Experimental)`, codenamed FTexture on the `experimental/ftexture-color-lod` branch: per-game Direct3D 9, Direct3D 10, and Direct3D 11 wrapper installer with read-only Vulkan capability probing, pinned official `doitsujin/dxvk` releases `3.2.1`, `2.7.1`, and `2.6.2` with SHA256 verification, offline cache under `Cache\Dxvk\<version>`, automatic Steam, Epic, GOG, and running-process discovery plus manual `.exe` or folder targets, PE import parsing with bounded string fallback, preview-first install, typed `DXVK` confirmation, overwrite backup under `Backups\Dxvk\`, manifest-tracked restore, and `Logs\dxvk.log`.
- Read-only CLI `-GameScan [path]` with optional `-Json` output for DXVK target discovery and DX9, DX10, DX11, and DX12 detection.

### Changed

- Network-changing actions now require explicit confirmation or a dry-run preview: DNS switcher changes require typed `YES` and flush DNS, adapter restart, deep reset, and DHCP release/renew require typed `YES`, and opening the gateway admin page asks `Y/N` after validating the gateway URL.
- Low-Spec registry helpers support `MultiString` and `Binary` values, and the power action supports the Ultimate Performance profile alongside the existing power plans.
- The main hub now lists module `7` Debloat & Apps while keeping modules `1` through `6` in their existing positions. GPU Tweaks hub now includes the experimental DXVK Wrapper entry for DX9, DX10, and DX11 targets.
- README documents the GPU tweak schema, the network submenu map, the Debloat flow, the DXVK Wrapper scope and cache flow, the updated safety rails, the updated module layout, and the DXVK CLI scan. The published `v4.0.0` release tag and release assets are unchanged.

### Fixed

- DXVK Wrapper keeps the manually selected game target for the current RIGKIT session instead of resetting it after returning from GPU Tweaks, and makes the `[4]` install and download trigger explicit.
- DXVK Color LOD Lab adds an optional `[L] Color LOD Lab` menu and `dxvk.conf` generation for `d3d11.samplerLodBias` and `d3d9.samplerLodBias` from `0.0` to `+1.0`, defaulting to `0.0` with no override. The value is previewed, recorded in the install manifest, and shown in restore previews so DX11 games can reduce texture detail through DXVK where AMD `LodAdj` does not apply. Known issue: `+1.00` testing in FL84 Reborn produced neon color artifacts and green character materials.

### Safety

- Debloat apply requires an explicit `-Approved` switch plus a valid preview plan, re-validates every target against the allowlist and protected patterns, and refuses protected or non-allowlisted package IDs.
- The DNS leak/resolver check is read-only and only sends DNS queries to `whoami.akamai.net` and `o-o.myaddr.l.google.com` when the user runs it. MAC vendor lookup uses the offline OUI table and never contacts an API.
- DXVK Wrapper is limited to DX9, DX10, and DX11; DX12 targets are refused with a warning and VKD3D-Proton is not used. Downloads require explicit typed `YES` consent, only official pinned GitHub releases are accepted, archives and cached files are SHA256 verified, and installs require typed `DXVK` after preview. Existing wrapper files are refused unless `OVERWRITE` is typed, originals are backed up first, and files are written only inside the selected game folder, never to `System32`, `SysWOW64`, or `Windows`. Restore requires typed `RESTORE` and removes or restores only RIGKIT-recorded files. Optional DXVK Color LOD Lab bias is limited to `0.0` through `+1.0` (DXVK default `0.0`, no override written at `0.0`), is recorded in the manifest, makes no FPS promise, and carries a documented color artifact warning; `Cache/` is git-ignored.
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
