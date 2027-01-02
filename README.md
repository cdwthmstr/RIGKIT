<div align="center">

<img src="assets/logo.png" alt="RIGKIT logo: block letters RIG in steel and KIT in blue with the subtitle Windows PC Toolkit" width="190" />

# RIGKIT: Windows PC Toolkit

**One console. Every PC job. Low-Spec Mode included.**

RIGKIT is a vendor-neutral Windows 10 and 11 toolkit for diagnostics, safe cleanups,<br />
network checks, registry backups, system health tools, and hardware-aware Low-Spec tuning.<br />
No installer, no dependencies, no telemetry.

[![Windows 10 / 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0b1220?style=flat-square&logo=windows&logoColor=white)](#requirements)
[![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-2563eb?style=flat-square&logo=powershell&logoColor=white)](#requirements)
[![Version 4.1.0](https://img.shields.io/badge/version-4.1.0-f59e0b?style=flat-square)](https://github.com/cdwthmstr/RIGKIT/releases/tag/v4.1.0)
[![MIT license](https://img.shields.io/badge/license-MIT-22c55e?style=flat-square)](LICENSE)
[![Vendor neutral](https://img.shields.io/badge/GPU-AMD%20%7C%20NVIDIA%20%7C%20Intel-8b5cf6?style=flat-square)](#support-matrix)
[![Created by Master J.](https://img.shields.io/badge/created%20by-Master%20J.-0ea5e9?style=flat-square)](#credits)

<sub>**English** · [Quick start](#quick-start) · [Toolkit tour](#toolkit-tour) · [Low-Spec Mode](#low-spec-mode) · [Hardware detection](#hardware-detection) · [CLI](#cli-and-automation) · [Safety](#safety-and-privacy) · [FAQ](#faq)</sub>

<a href="#quick-start"><img alt="Quick start" src="https://img.shields.io/badge/Quick%20start-0ea5e9?style=for-the-badge&logo=windows&logoColor=white" height="40"></a> <a href="#toolkit-tour"><img alt="Toolkit tour" src="https://img.shields.io/badge/Toolkit%20tour-22c55e?style=for-the-badge" height="40"></a> <a href="#cli-and-automation"><img alt="CLI reference" src="https://img.shields.io/badge/CLI%20reference-1e293b?style=for-the-badge&logo=powershell&logoColor=white" height="40"></a>

<br />

<a href="assets/readme/hub-hero.png"><img src="assets/readme/hub-hero.png" alt="RIGKIT v4.0.0 main hub on a Windows PC showing six modules: System and Diagnostics, GPU Tweaks and Low-Spec, Cleaner and Organizer, Backup and Safety Vault, Network and Ping Center, and System Health and Tools, with a side card summarizing the whole toolkit." width="1000" /></a>

<sub>The RIGKIT v4.0.0 main hub capture shows the original six modules; v4.1.0 adds module 7, Debloat &amp; Apps. One console, arrow keys or hotkeys. Hardware is detected before you pick anything.</sub>

</div>

## What RIGKIT does

Created by **Master J.**, RIGKIT turns a stock Windows install into a clean, diagnosed, and properly backed-up machine from one polished console. Launch it from a single `.bat` file and pick from seven modules: **System & Diagnostics**, **GPU Tweaks & Low-Spec**, **Cleaner & Organizer**, **Backup & Safety Vault**, **Network & Ping Center**, **System Health & Tools**, and **Debloat & Apps**. Each one opens a live dashboard header with real numbers from your PC, then an arrow-key menu with hotkeys, `/` search, and plain-language descriptions.

Version **4.1.0** adds module 7 (**Debloat & Apps**), config-driven **GPU / Performance Tweaks** inside module 2, the experimental **Clay Potato Lab** (read-only game offset detection, local D3D9/D3D11 texture-bias proxies, and config-only no-grass/vegetation with clay-only fallback) also under module 2, and expanded **Network & Ping Center** workbenches inside module 5. The version badges and download links point to **v4.1.0**, while **v4.0.0** remains available as the previous release.

The flagship inside module 2 is **Low-Spec Mode**, rebuilt in v4.0.0 to work on any GPU vendor. It reads your real CPU, RAM, disk, GPU class, and VRAM, turns those facts into a **0-100 hardware score**, and recommends one of four tiers from plain config files. Every tier is previewed before it runs, every registry and power-plan change is snapshotted first, and `[U] Undo Last Apply` restores the previous state. Temp and shader cache cleanup is the only action that cannot be undone, and the preview says so before you confirm.

RIGKIT is not an installer, not a driver mod, and not a wrapper around someone else's scripts. Everything runs locally from this folder on the built-in Windows PowerShell 5.1.

## Quick start

### Requirements

Windows 10 or Windows 11 with the built-in **Windows PowerShell 5.1**. No installer, no external dependencies, and no vendor SDKs. Two small pinned experimental proxy DLLs (D3D9 and D3D11) are included with full sources and runtime probes under `Modules\ClayPotato\Native` for Clay Potato Lab. Menu mode asks for Administrator rights once because registry backups, restore points, power plans, and HAGS need them. CLI information flags never elevate and never resize the terminal.

### Run it

1. Download **`RIGKIT-v4.1.0.zip`** from [Releases](https://github.com/cdwthmstr/RIGKIT/releases/tag/v4.1.0), use `Code` > `Download ZIP`, or clone it:

   ```powershell
   git clone https://github.com/cdwthmstr/RIGKIT.git
   cd RIGKIT
   ```

2. Double-click **`Launch_RigKit.bat`**. Approve the UAC prompt once. RIGKIT opens a centered, borderless console sized for its menu grid, or uses a comfortable centered window inside Windows Terminal when available.
3. If display scaling or a small screen makes the layout look cramped or cut off, **drag any window edge or corner to resize it**. RIGKIT keeps its resize frame even without a title bar, so the window stays resizable.
4. Move with the **Up/Down arrows** and press **Enter**, or press the highlighted hotkey letter directly. Press `/` in any menu to filter items, `Esc` to go back, and `Q` or `Alt+F4` to close.

**Optional zero-UAC launch:** run `Install_AdminTask.bat` once. It registers the `RIGKIT_Elevated` scheduled task, so future launches from `Launch_RigKit.bat` open elevated without a UAC prompt. Re-run it if you move the folder.

**First CLI check:** open PowerShell in the RIGKIT folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
```

The first prints every flag. The second prints a read-only hardware report and capability map for your PC.

## Toolkit tour

The screens below were captured from RIGKIT v4.0.0 running on a real Windows 11 machine. These are read-only views and headers, so nothing was changed on the test PC. Version 4.1.0 adds Debloat & Apps, GPU Performance Tweaks, and Clay Potato Lab with the same preview-first flow. Click any image to open it at full resolution.

### System & Diagnostics

<a href="assets/readme/diagnostics.png"><img src="assets/readme/diagnostics.png" alt="RIGKIT System and Diagnostics screen with CPU load, RAM usage bar, uptime, power plan, GPU driver info, shader cache sizes, storage drive bars, and menu options for live monitor, full system info, top processes, GPU diagnostics, refresh, and report export." width="860" /></a>

Module `[1]` opens with a live snapshot header: CPU load, RAM usage, uptime, active power plan, GPU and driver slot, shader cache sizes, temp folder size, and per-drive storage bars. From there you can run the `[M]` 1s Live Monitor, `[I]` Full System Info, `[P]` Top Processes, `[U]` Uptime & RAM Snapshot, `[G]` GPU & Driver Diagnostics, `[R]` Refresh Snapshot, or `[E]` Export Report to `Logs\`.

### GPU Tweaks & Low-Spec

<a href="assets/readme/low-spec.png"><img src="assets/readme/low-spec.png" alt="RIGKIT Low-Spec Mode console on a Windows PC with a Ryzen 5 5600G, 31.4 GB RAM, NVMe disk, and integrated Radeon graphics. The hardware score is 65 out of 100 with RAM +58, CPU +22, Disk +4, and GPU +4. The recommended tier is Tier 4 - Full." width="860" /></a>

Module `[2]` is the GPU page. `[L]` opens **Low-Spec Mode** for every GPU vendor, with hardware scoring, four tiers, preview diff, warnings, undo snapshots, and an in-app beginner guide. `[P]` opens **GPU / Performance Tweaks**, a config-driven list loaded from `Config\LowSpec\gpu-tweaks.json` and filtered by detected GPU vendor and Low-Spec tier. It supports dry-run preview, selective apply, snapshot before apply, and the shared Undo Last Apply. `[A]` opens the separate **AMD UMD Profiles** page, which stays gated to AMD machines with a `\UMD` slot. `[C]` opens the experimental **Clay Potato Lab**, described below. The main Low-Spec screen above shows the live score, the recommended tier, and the action menu before you touch anything.

### Cleaner & Organizer

<a href="assets/readme/cleaner.png"><img src="assets/readme/cleaner.png" alt="RIGKIT Cleaner and Organizer screen showing drive storage bars, scanned sizes for Temp, Shader, and Thumbs caches, Recycle Bin, Windows Update cache, loose Downloads files, and cleanup plus Downloads organizer options." width="860" /></a>

Module `[3]` scans first and shows sizes before anything is deleted: User Temp, Windows Temp, DirectX and vendor shader caches, thumbnail cache, Recycle Bin, and Windows Update plus Delivery Optimization caches. Pick safe cache only, safe plus Recycle Bin, update cache only, or everything, and `[O]` runs the Downloads Organizer to sort loose files into Images, Videos, Audio, Documents, Archives, Installers, and more. Locked files are skipped automatically.

### Backup & Safety Vault

<a href="assets/readme/vault.png"><img src="assets/readme/vault.png" alt="RIGKIT Backup and Safety Vault screen showing options to run a driver and registry sanity check, create a timestamped backup, create or view system restore points, restore a .reg backup, and view or export activity logs." width="860" /></a>

Module `[4]` is your undo drawer. It runs a driver and registry sanity check across display slots and UMD health, creates timestamped `.reg` backups of the active display slot in `Backups\`, creates and lists System Restore Points, verifies and restores backups, and shows or exports the activity history from `rigkit_history.log`. Low-Spec snapshots land in the same `Backups\` folder.

### Network & Ping Center

<a href="assets/readme/network.png"><img src="assets/readme/network.png" alt="RIGKIT Network and Ping Center screen showing a live network header with adapter, ping, DNS, proxy, and link speed, followed by ping tests, IP info, DNS switcher, port tools, Network Health Card, Wi-Fi quality, speed test, DNS benchmark, and bounded port scanner." width="860" /></a>

Module `[5]` is a full network workbench with a live status header for adapter, ping, DNS, proxy, and link speed. The menu is grouped into five submenus. **Ping & Trace** has quick, continuous, gateway, custom host, CIDR/list batch ping, live traceroute, and MTU discovery. **Ports & HTTP** has active TCP ports, single host and port checks, batch TCP port probe, the bounded scanner, and an HTTP/HTTPS probe that reads status, redirect, server, and remote IP without downloading the body. **DNS & DHCP** has forward and reverse lookup with a custom DNS server option, DNS benchmark, read-only DNS leak/resolver check, flush DNS, the DNS switcher, DHCP lease preview, and DHCP release/renew. **Adapters & Routing** has IP summaries, ARP and routing view, flush ARP, adapter restart, a validated gateway admin page launcher, and deep reset. **Diagnostics & Calculators** has the Network Health Card, Wi-Fi quality, Cloudflare speed test, proxy check, deep snapshot, subnet and IP calculator, offline MAC vendor lookup, and the command cheatsheet. Read-only tools are marked `[SAFE]`, and riskier ones carry their own tags plus typed `YES` confirmation or a dry-run preview.

### System Health & Tools

<a href="assets/readme/tools.png"><img src="assets/readme/tools.png" alt="RIGKIT System Health and Tools screen showing quick all-in-one health check, Event Viewer errors, startup manager, service health, crash dumps, firewall and Secure Boot and Defender card, time sync, guided DISM then SFC repair, disk health, privacy toggles, redacted export, and More Tools." width="860" /></a>

Module `[6]` bundles the daily-driver checks: `[K]` Quick Health Check across network, security, reboot, time, disk, and RAM; `[E]` Event Viewer errors for the last 24 hours; `[S]` Startup Manager with backup; `[V]` Automatic services health; `[C]` crash dumps and bugchecks; `[F]` Firewall, Secure Boot, TPM, and Defender card; `[M]` W32Time status; `[R]` guided DISM then SFC repair with a dry-run default; `[D]` disk health with an 85% warning; `[Y]` privacy quick toggles with automatic backup and undo; and `[X]` redacted report export. Press `[9]` for More Tools such as battery report, Windows Update status, theme, and finish sound.

### Debloat & Apps

Module `[7]` is RIGKIT's native Appx allowlist remover. It is not a wrapper around a remote WinUtil script and it never downloads or runs code from the internet. Everything is driven by `Config\Debloat\debloat.json`: an exact allowlist of package IDs, a `Safe` default profile, an optional `Extended` profile, and protected system patterns that always block removal even if someone edits the allowlist.

The flow is preview first. Pick a profile and RIGKIT lists installed and provisioned packages that match, what would be removed, and what is skipped. Nothing happens until you type `REMOVE`. After confirmation the engine re-checks every target against the allowlist and protected patterns, writes a manifest to `Backups\Debloat_<timestamp>.json`, logs each result to `Logs\debloat.log`, removes current-user packages and provisioned packages when elevated, and reports removed, failed, and skipped counts. Safe keeps Store, Terminal, browsers, runtimes, security, Calculator, Notepad, Photos, and shell components. `[3]` shows the allowlist and protected patterns, `[4]` shows the recent removal log, and `[5]` shows the last manifest.

## Low-Spec Mode

Low-Spec Mode is a bundle of plain **Windows-level switches**: power plan, Game DVR, Game Mode, optional HAGS, transparency and animations, background apps, and temp plus shader cache cleanup. It never touches AMD `LodAdj`, NVIDIA driver settings, or Intel graphics keys.

Next to it, `[P] GPU / Performance Tweaks` is a separate config-driven page. It reads `Config\LowSpec\gpu-tweaks.json`, filters entries by detected GPU vendor and Low-Spec tier, and converts them into the same LowSpec engine actions. It has its own dry-run preview and selective apply, snapshots to `Backups\` before writing, and shares `Undo Last Apply`. After a tier recommendation, matching tweaks are listed as suggestions only and are never auto-applied. The seeded entries cover Game Mode, Game DVR off, HAGS, Shader Cache Size (4 GB), Ultimate Performance, Fullscreen Optimization FIX, and NVIDIA and AMD gaming presets. The vendor presets only set Windows MMCSS scheduling values, not NVIDIA or AMD driver keys. The config contains no Appx or app-removal entries.

### Clay Potato Lab (Experimental)

`[C]` inside GPU Tweaks opens **Clay Potato Lab**, an educational and experimental page that separates two per-game features from Low-Spec Mode. It is not a cheat, does not attach to game processes, does not read or patch live game memory, and does not decrypt or bypass encrypted configs.

The **mini CLI offset scanner** is read-only. It inspects a plaintext `Engine.ini` location and scans the executable's static PE import table for `d3d9.dll` and `d3d11.dll` imports, recording the IAT RVA, IAT file offset, and hint/name RVA for each API. A bounded string scan in `Config\ClayPotato\signatures.json` reports file offsets, RVAs, sections, and ASCII or UTF-16LE encoding for D3D9, D3D11/DXGI, UE4 markers, and UE4 grass/foliage cvars. The scanner also collects `LoadLibrary*` and `GetProcAddress` imports from `kernel32.dll`, `kernelbase.dll`, and API-set library-loader DLLs without adding them to the D3D import list. For x64 executables with no static `d3d11.dll` imports, a bounded raw ASCII/UTF-16LE string scan looks for `d3d11.dll` together with `D3D11CreateDevice` or `D3D11CreateDeviceAndSwapChain`; when combined with those loader imports, it reports a heuristic dynamic D3D11 load hint as `DETECTED, OPT-IN REQUIRED`. The hint never selects a proxy by itself. `-GameScan [path]` runs the same scan from the CLI, and `-GameScan [path] -Json` prints the report as JSON.

**Full Clay Potato** uses local x64 `d3d9.dll` and/or `d3d11.dll` sampler-bias proxies, not official DXVK. The D3D9 proxy exports all 17 standard `System32\d3d9.dll` entry points, forwards them to the real system DLL, patches `IDirect3D9` / `IDirect3D9Ex` device creation, and hooks `IDirect3DDevice9` vtable index 69 (`SetSamplerState`) plus `Reset` and state-block hooks so `D3DSAMP_MIPMAPLODBIAS` is adjusted and re-enforced. The D3D11 proxy forwards `D3D11CreateDevice` and `D3D11CreateDeviceAndSwapChain` to the real `System32\d3d11.dll`, then patches the created device's `ID3D11Device` vtable at index 23 (`CreateSamplerState`) and adjusts `MipLODBias`. Both read a shared sibling `claypotato.ini`. The bias picker offers numbered presets with descriptions and base values from `Config/ClayPotato/claypotato.json` (`Off +0.00`, `Subtle +1.00`, `Light +3.00`, `Medium +6.00`, `Strong +10.00`, `Max +15.99`) plus a custom decimal entry for any value from `0.00` to `+15.99` (wider than DXVK's `+1.0` clamp). The DLLs clamp to the native Direct3D range `-16.0` to `+15.99`. Mip-less samplers and comparison samplers are skipped by default on D3D11. Native resolution is preserved; there is no resolution scaling and no automatic clay preset. The page blocks non-x64 targets and targets with no supported static `d3d9.dll` or `d3d11.dll` imports, except that x64 targets with the heuristic dynamic D3D11 hint stay `[BLOCKED]` until the user explicitly opts in. Targets using both APIs receive both proxy DLLs and one `claypotato.ini`; if one API has unsupported imports it is skipped with a warning while the other installs. Interactive preview and install screens show compact color-coded summary cards with readable status labels, and a detected dynamic hint never adds `d3d11.dll` automatically: preview shows `DETECTED, OPT-IN REQUIRED` and install asks for typed `D3D11` opt-in (`safety.dynamicOptInToken` in `Config/ClayPotato/claypotato.json`). Opting in adds the experimental `d3d11.dll` proxy alongside any static proxy selection and records `dynamicD3D11Hint`, `dynamicD3D11OptInUsed`, and proxy metadata (`dynamicOptIn`, `detection`) in the manifest. Treat the hint as experimental only: runtime dynamic loading may still fail, and the unsigned proxy may be rejected by anti-cheat or online game services.

**No Grass / Vegetation** is config-file only. It appends a marked `[SystemSettings]` block with `grass.DiscardDataOnLoad=1`, `foliage.DiscardDataOnLoad=1`, `grass.DensityScale=0`, `foliage.DensityScale=0`, and `foliage.LODDistanceScale=0` to a plaintext UE4 `Engine.ini`. If no plaintext `Engine.ini` exists or an `Engine.ini.Encrypt` sits beside the selected plaintext config, the feature is marked `[BLOCKED]`; RIGKIT never decrypts, edits, or bypasses encrypted game configs. When a separate encrypted profile config exists elsewhere, the feature still uses the valid plaintext `Engine.ini` and shows a warning that the encrypted file is left untouched. When no-grass is requested but blocked or unavailable, the preview warns and the install falls back to clay-only with no config edit, recording the requested and skipped state in the manifest. Results vary by game, and some titles may ignore cvars or regenerate configs on launch.

Every install starts with a preview. Existing `d3d9.dll`, `d3d11.dll`, or `claypotato.ini` files need typed `OVERWRITE`, and install itself requires typed `CLAY`; a heuristic dynamic D3D11 hint needs typed `D3D11` opt-in and is never added automatically. Interactive preview, install, restore, and Change Bias screens use compact color-coded summary cards with labels such as `[READY]`, `[BLOCKED]`, `[INSTALLED]`, `[RESTORED]`, `[BIAS UPDATED]`, `[OK]`, `[OPT-IN]`, and `[OPT-IN REQUIRED]`. RIGKIT backs up replaced files and the original `Engine.ini`, writes a per-game manifest to `Backups\ClayPotato\` including the selected proxy list, dynamic opt-in state, and logs to `Logs\claypotato.log`. The `[7] Change Bias (Installed...)` flow lists active manifests with their current bias, last edit summary, and proxies, verifies every installed file hash first, shows an old bias to new bias preview, and requires typed `BIAS`. It rewrites only `claypotato.ini` and refreshes the manifest bias, `installedSha256`, `updatedAt`, and `biasHistory`; proxy DLLs and `Engine.ini` stay untouched, and a full game restart is required to load the new bias. Active manifest lists and preview/result cards display the persisted latest edit with a local timestamp (`Installed at`, `Bias +old -> +new at`, or `Restored / uninstalled at`), so the recorded state remains visible after closing and reopening RIGKIT. Tampered or missing files block the change until the manifest is restored or inspected. Restore requires typed `RESTORE`, touches only files recorded in that manifest, and refuses to overwrite files that changed after install; dynamic opt-in installs restore through the same manifest flow. RIGKIT never writes to `System32`, `SysWOW64`, or the Windows folder. Plain `Format-*`/preview line output, `-GameScan`, and `-Json` stay uncolored and backwards-compatible, and interactive color is disabled when output is redirected or `NO_COLOR` is set. The local proxy DLLs are unsigned, so overlays and anti-cheat or online game policies may reject them; use them only on games you own and accept the risk. The proxy sources, probes, and pinned x64 builds live in `Modules\ClayPotato\Native` with SHA256 metadata in `Config\ClayPotato\claypotato.json`.

`[T] Tested Games (Experimental)` opens a config-driven card list from `testedGames` in `Config/ClayPotato/claypotato.json`, also summarized in the Clay Potato menu header. It currently records Paladins and FL84 Reborn as experimentally tested setups with their executable, API/proxy selection, tested bias values, and no-grass fallback state, plus ROS Legacy with a `[BLOCKED]` badge. The list is informational only: it does not auto-select targets or guarantee compatibility, and existing install previews still perform their own read-only detection and typed confirmations. Results vary by game version and system, and unsigned proxies may be rejected by anti-cheat or online services.

Known-incompatible targets are config-driven through `incompatibleGames` in `Config/ClayPotato/claypotato.json`. ROS Legacy (`ros64.exe` under a `ROS Legacy` path) is marked `[BLOCKED]` because Mirae Labs Launcher shows a graphics proxy notice and refuses gameplay when a graphics proxy DLL is attached; RIGKIT refuses proxy installs there and never bypasses the notice. Existing manifests for such targets remain restorable through the normal `[8]` restore flow.

### Preview first, warnings included

<a href="assets/readme/preview.png"><img src="assets/readme/preview.png" alt="RIGKIT preview screen for Tier 1 - Aggressive showing each action as ON or ASK, followed by a Warnings - Read Before Applying block for aggressive tweaks, HAGS medium risk, and non-reversible cache cleanup." width="860" /></a>

Pick a tier and RIGKIT shows exactly what will run, what will be skipped, and what still needs an answer before a single registry value is written. The `WARNINGS - READ BEFORE APPLYING` block is part of the preview, so the sharp edges show up before the confirmation prompt, not in a wiki after the fact.

### A beginner guide inside the app

<a href="assets/readme/guide.png"><img src="assets/readme/guide.png" alt="RIGKIT Low-Spec Mode beginner guide showing the detected PC summary, a 65 out of 100 score, and a tier comparison table with ON, ASK, and off values for every action." width="860" /></a>

Press `[I]` inside Low-Spec Mode for a plain-language explanation of the score, why each action is included or left off, and a side-by-side tier table. It prints your current PC and score at the top so the recommendation makes sense in context.

### How the smart detection works

1. `Core/Detect.ps1` reads the real facts: RAM, CPU cores, system disk type (`NVMe`, `SSD`, `HDD`), OS build, every display adapter, GPU class, and real VRAM from the driver registry. On a hybrid laptop, a discrete GPU beats the integrated GPU for scoring even if the integrated GPU is driving the display.
2. `Modules/LowSpec/LowSpec.ps1` scores each category with the point bands in `Config/LowSpec/scoring.json`, sums them, and normalizes the total to **0-100**.
3. The tier with the highest `minScore` that your score reaches is recommended. Thresholds and action lists live in `Config/LowSpec/tier-*.json`, so tuning the system never requires touching code.
4. Nothing applies until you preview and confirm. Before the first write, RIGKIT saves a complete undo snapshot to `Backups\LowSpec_<yyyyMMdd_HHmmss>.json`.

No PC model is hardcoded. A 4 GB dual-core laptop with an HDD scores 0 and gets Tier 1. A 32 GB six-core desktop with NVMe storage scores 65 and gets Tier 4. Change the JSON weights, and the recommendation changes with them.

### Scoring bands

The raw maximum is **136 points** (RAM 58 + CPU 40 + Disk 4 + GPU 34). The final score is `round(raw / 136 * 100)`, clamped to 0-100.

| Category | Detected value (best GPU wins) | Points |
|---|---|---|
| **RAM** | up to 4 GB / 6 GB / 8 GB / 12 GB / 15 GB / 24 GB / above 24 GB | 0 / 8 / 18 / 30 / 38 / 48 / 58 |
| **CPU cores** | up to 2 / 4 / 6 / 8 / 12 / above 12 | 0 / 8 / 22 / 30 / 36 / 40 |
| **System disk** | HDD / SSD / NVMe / Unknown | -12 / 0 / 4 / 0 |
| **GPU** | Integrated / Unknown or Virtual / Generic | 4 / 0 |
| **Discrete GPU VRAM** | up to 2 GB / 4 GB / 6 GB / 8 GB / above 8 GB | 8 / 16 / 22 / 28 / 34 |

Example results:

| Hardware profile | Raw / 136 | Score | Recommended tier |
|---|---|---|---|
| 4 GB RAM, 2 cores, HDD, integrated GPU | -8 | 0 (clamped) | Tier 1 - Aggressive |
| 8 GB RAM, 4 cores, SSD, integrated GPU | 30 | 22 | Tier 2 - Low |
| 12 GB RAM, 6 cores, SSD, integrated GPU | 56 | 41 | Tier 3 - Balanced |
| 15.9 GB RAM, 6 cores, NVMe, RTX 3060 12 GB | 108 | 79 | Tier 4 - Full |
| 31.4 GB RAM, 6 cores, NVMe, integrated Radeon | 88 | 65 | Tier 4 - Full |

### Tiers and actions

`ON` means included, `ASK` means RIGKIT asks during apply with a warning and defaults to No, and `-` means the action is left at its current setting.

| Tier | Score range | `minScore` | Power plan | Game DVR off | Game Mode on | HAGS | Visuals | Background apps | Cache clean |
|---|---|---:|---|---|---|---|---|---|---|
| **Tier 1 - Aggressive** | 0-19 | 0 | ON | ON | ON | ASK | ON | ON | ON |
| **Tier 2 - Low** | 20-37 | 20 | ON | ON | ON | - | ON | ON | ON |
| **Tier 3 - Balanced** | 38-57 | 38 | ON | ON | ON | - | ON | - | ON |
| **Tier 4 - Full** | 58-100 | 58 | - | ON | ON | - | - | - | ON |

A tier only decides which actions are included. Each action still checks your PC before running, so an ineligible action is marked `[SKIP]` in the preview.

## Low-Spec action reference

### What each action changes

| Action ID | What it changes | Risk | Reversible? |
|---|---|---|---|
| `power.high_performance` | Switches the active power plan to High Performance with `powercfg.exe`. Expect more power draw and heat, especially on laptops. | Low | Yes, the previous scheme GUID is restored by Undo |
| `gaming.gamedvr_off` | Disables Game DVR background recording (`GameDVR_Enabled`, `AppCaptureEnabled`, `HistoricalCaptureEnabled`). `Win+Alt+R` capture stops working. | Low | Yes |
| `gaming.gamemode_on` | Enables Windows Game Mode (`AllowAutoGameMode`, `AutoGameModeEnabled`). | Low | Yes |
| `gaming.hags_on` | Sets `HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\HwSchMode = 2`. Requires Windows 10 2004+ (build 19041+) and a reboot. Can cause stutter, crashes, or a black screen on old or unsupported drivers. | **Medium** | Yes, with a reboot after restoring |
| `visuals.reduce` | Turns off transparency, window animations, and taskbar animations. The UI looks plainer. | Low | Yes |
| `background.apps_off` | Disables background execution for Store/UWP apps (`GlobalUserDisabled = 1`). Background apps stop notifying until you open them. | Low | Yes |
| `storage.clean` | Deletes files inside User Temp, `D3DSCache`, and detected vendor shader caches (AMD DxCache/GLCache, NVIDIA DXCache/GLCache/NV_Cache, Intel ShaderCache). Only folders that exist are touched. | Low | **No**, deleted files cannot be restored; shader cache rebuilds on the next game launch |

### Warnings and safety rails

- **Preview warnings:** `[V]` Preview Diff and every apply preview print a `WARNINGS - READ BEFORE APPLYING` block for overkill settings on strong PCs, laptop battery and heat impact, non-reversible cache cleaning, and HAGS medium risk.
- **HAGS double-check:** HAGS is never auto-applied. During apply it prints a dedicated warning, explains the reboot requirement and possible instability, and defaults to **No**.
- **Tier 1 confirmation:** Choosing Tier 1 - Aggressive, including when it is auto-recommended, requires typing `AGGRESSIVE` before anything runs. Pressing Enter cancels.
- **Undo snapshot:** Every apply writes `Backups\LowSpec_<timestamp>.json` with the previous power plan, registry values, whether each value existed before, and the action list. `[U] Undo Last Apply` restores registry values and the old power plan.
- **Custom toggles:** `[C]` lets you mark individual actions ON or OFF, then previews and applies only your selection.
- **Read-only preview:** `[V]` shows current versus target values for every action without writing anything.

### Tune it without code

Every weight and threshold is data-driven. Edit `Config/LowSpec/scoring.json` to change point bands:

```json
{
  "categories": {
    "ram":   { "label": "RAM", "bands": [ { "max": 8, "points": 18 }, { "max": 24, "points": 48 } ] },
    "cores": { "label": "CPU cores", "bands": [ { "max": 4, "points": 8 }, { "max": 8, "points": 30 } ] },
    "disk":  { "label": "System disk", "points": { "HDD": -12, "SSD": 0, "NVMe": 4, "Unknown": 0 } },
    "gpu":   {
      "label": "GPU",
      "integratedPoints": 4,
      "unknownPoints": 0,
      "discreteBands": [ { "maxVramMB": 4096, "points": 16 }, { "maxVramMB": 999999, "points": 34 } ]
    }
  }
}
```

Edit a tier file to move its threshold or change its action list:

```json
{
  "id": "balanced",
  "order": 3,
  "label": "Tier 3 - Balanced",
  "summary": "Score 38-57: mid-range PC, decent CPU/RAM or entry GPU",
  "minScore": 38,
  "actions": [
    "power.high_performance",
    "gaming.gamedvr_off",
    "gaming.gamemode_on",
    "visuals.reduce",
    "storage.clean"
  ]
}
```

### GPU / Performance Tweaks config

`Config/LowSpec/gpu-tweaks.json` uses the same idea for the `[P]` page. Add, remove, or retune entries without touching code. Each entry supports these fields:

| Field | Purpose |
|---|---|
| `id`, `label`, `description` | Unique tweak ID and the text shown in the preview and menu |
| `vendor`, `tierMin` | Filter by detected GPU vendor (`All`, `AMD`, `NVIDIA`, `Intel`) and the lowest Low-Spec tier order (1-4) where it is offered |
| `registryPath`, `valueName`, `valueType`, `valueData` | Registry target and data for a direct entry. Supported types include `DWord`, `QWord`, `String`, `ExpandString`, `MultiString`, and `Binary` |
| `requiresAdmin`, `reversible`, `category` | Shown in the preview and used by the apply safety checks |
| `actionRef` | Optional existing Low-Spec action ID to reuse, such as `gaming.hags_on` or `power.ultimate_performance` |
| `risk`, `warning`, `defaultNo`, `ops` | Optional risk label, extra warning text, ask-with-default-No behavior, and multi-value operations |

Example direct entry:

```json
{
  "id": "storage.shadercache_size",
  "label": "Shader Cache Size (4 GB)",
  "description": "Sets Windows GraphicsDrivers ShaderCacheSize to 4096 MB.",
  "vendor": "All",
  "registryPath": "HKLM:\\SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers",
  "valueName": "ShaderCacheSize",
  "valueType": "DWord",
  "valueData": 4096,
  "requiresAdmin": true,
  "reversible": true,
  "tierMin": 2,
  "category": "Storage"
}
```

GPU / Performance Tweaks preview shows current versus target values, `[A]` previews and asks for typed `YES` before applying, and `[U]` restores the latest `Backups\LowSpec_<timestamp>.json` snapshot, including the previous power plan. HAGS still keeps its default-No double warning.

## Hardware detection

<a href="assets/readme/detect.png"><img src="assets/readme/detect.png" alt="RIGKIT hardware report listing the CPU, primary GPU, VRAM, memory, NVMe system disk, display adapters, registry slots, shader caches, and capability flags." width="860" /></a>

`-Detect` prints every display adapter, real VRAM, display-class registry slots, detected shader caches, and capability flags. Add `-Json` for machine-readable output. Reports are read-only, and `-Export` redacts MAC addresses, IP addresses, user paths, computer name, and username locally.

`Get-RigKitHardware` in `Core/Detect.ps1` returns one object that every module can use:

| Field | Meaning |
|---|---|
| `GpuVendor` | `AMD`, `NVIDIA`, `Intel`, `GENERIC`, `OTHER`, or `UNKNOWN` |
| `GpuKind`, `GpuVramMB` | Primary GPU class (`Integrated`, `Discrete`, `Virtual`, `Generic`, `Unknown`) and real VRAM read from the driver registry `HardwareInformation.qwMemorySize`, falling back to `MemorySize` and then WMI `AdapterRAM` because the 32-bit WMI field wraps above 4 GB |
| `HasDiscreteGpu`, `BestGpuName`, `BestGpuKind`, `BestGpuVramMB` | Strongest adapter on the machine. Any discrete GPU beats an integrated GPU on hybrid laptops, and Low-Spec scoring uses these fields |
| `CpuCores`, `CpuThreads`, `RamGB`, `DiskType`, `IsLaptop`, `OsBuild` | System facts used by Low-Spec Mode. `DiskType` is `NVMe`, `SSD`, `HDD`, or `Unknown` |
| `Adapters[]` | Every display adapter, including virtual ones, each with `Kind` and `VramMB`. Virtual adapters are listed but never treated as the primary GPU |
| `Slots[]` | Every display-class registry slot `0000` to `0015`, with its vendor and whether a `\UMD` key exists |
| `ActiveSlot` | Registry slot of the primary GPU, any vendor |
| `UmdSlot` | AMD slot that actually carries `\UMD`, the only target AMD tuning profiles write to |
| `CacheTargets[]` | Shader-cache folders for the vendors present on this PC |
| `Capabilities` | `cpu.info`, `ram.info`, `gpu.enumerate`, `display.registry.slots`, `display.registry.backup`, `gpu.cache.clean`, `gpu.tuning.umd`, `gpu.tuning.nvidia`, `gpu.tuning.intel`, `lowspec.mode` |

### GPU classification

GPU class is decided by vendor naming patterns, not a hardcoded model whitelist:

- **NVIDIA:** GeForce, Quadro, TITAN, RTX, GTX, and Tesla names are classified as Discrete.
- **AMD:** RX, Pro, FirePro, VII, R9, and HD 5000-series or newer are Discrete. Radeon Graphics, Vega, R5 Graphics, 610M-890M, 8060S, and HD 2000-4000 series are Integrated.
- **Intel:** Arc A-series, Arc B-series, Arc Pro, DG1, and DG2 are Discrete. Graphics, HD, UHD, and Iris are Integrated.
- **Other:** Virtual display drivers are Virtual, Microsoft Basic adapters are Generic, and anything unrecognized is Unknown.

No module matches vendor strings on its own. Adding deeper NVIDIA or Intel tuning later means adding a branch in `Detect.ps1` plus a provider function, while the menus stay the same.

### Support matrix

| Feature | AMD | NVIDIA | Intel | Generic / unknown |
|---|---|---|---|---|
| System diagnostics, health, network, cleaner, vault, privacy, repair | yes | yes | yes | yes |
| GPU and driver diagnostics (read-only, all adapters and slots) | yes | yes | yes | yes |
| Shader cache discovery and cleaning | DxCache / GLCache | DXCache / GLCache / NV_Cache* | ShaderCache* | D3DSCache only |
| Display registry slot backup (`.reg`) | yes | yes | yes | if a slot exists |
| Low-Spec Mode (Windows-level tiers, preview diff, undo) | **yes** | **yes** | **yes** | **yes** |
| GPU / Performance Tweaks (config-driven, vendor and tier filters, shared undo) | **yes** | **yes** | **yes** | **yes** (generic entries) |
| AMD UMD profiles (Levels 1-6, `LodAdj`, `TFQ`, `ForceSimpleShader`) | **yes** | not yet (`gpu.tuning.nvidia = false`) | not yet (`gpu.tuning.intel = false`) | n/a |

\* NVIDIA and Intel cache paths are detected and only offered when the folder exists. Tuning on NVIDIA and Intel is deliberately gated: the AMD UMD page stays visible, every action explains why it cannot run, and nothing is written to the registry.

## AMD UMD profiles

<a href="assets/readme/amd.png"><img src="assets/readme/amd.png" alt="RIGKIT GPU Tweaks screen showing the AMD UMD Profiles page with Levels 1 through 6, Hybrid Balance, live registry diff, and reset options for a Radeon slot." width="860" /></a>

The classic Levels 1-6 `LodAdj` profiles live behind `[A] AMD UMD Profiles` in the GPU Tweaks hub. That page only writes when an AMD `\UMD` slot exists. On NVIDIA, Intel, or unknown GPUs the page stays visible, explains why tuning is unavailable, and writes nothing. Low-Spec Mode stays open to every vendor on its own separate page.

AMD UMD page keys: `[1]` Level 1 - Light Potato, `[H]` Level 1.5 - Hybrid Balance, `[2]` Level 2 - Soft Clay, `[3]` Level 3 - Medium Clay, `[4]` Level 4 - Heavy Clay, `[5]` Level 5 - Full Clay, `[6]` Level 6 - Max Potato, `[V]` View Live Registry Diff, `[R]` Reset to Stock Default, `[B]` Back to GPU Tweaks.

## Also in the box

### Main menu map

| Key | Menu | What is inside |
|---|---|---|
| `1` | **System & Diagnostics** | Live snapshot header, `[M]` 1s live monitor, `[I]` full system info, `[P]` top processes, `[U]` uptime and RAM, `[G]` GPU and driver diagnostics, `[R]` refresh, `[E]` export report |
| `2` | **GPU Tweaks & Low-Spec** | `[L]` Low-Spec Mode for every GPU, `[P]` config-driven GPU / Performance Tweaks, `[A]` AMD UMD Profiles for AMD with a `\UMD` slot, `[B]` back to hub |
| `3` | **Cleaner & Organizer** | Safe temp, D3D, shader, and thumbnail cache clean, Recycle Bin, Windows Update cache, Downloads organizer |
| `4` | **Backup & Safety Vault** | Driver and registry sanity check, timestamped `.reg` backup, system restore point, view and restore backups, activity logs |
| `5` | **Network & Ping Center** | Five submenus: Ping & Trace, Ports & HTTP, DNS & DHCP, Adapters & Routing, Diagnostics & Calculators, plus the read-only health card, speed test, subnet calculator, offline MAC lookup, and cheatsheet |
| `6` | **System Health & Tools** | Quick all-in-one health check, event errors, startup manager, service health, crash dumps, firewall / Secure Boot / TPM / Defender card, time sync, guided DISM then SFC, disk health, privacy toggles, redacted export, More Tools `[9]` |
| `7` | **Debloat & Apps** | Native Appx allowlist remover: Safe default profile, Extended profile, preview-first plan, typed `REMOVE` confirmation, protected patterns, manifest in `Backups\`, removal log in `Logs\debloat.log` |
| `Q` / `0` | **Exit** | Close RIGKIT (`Alt+F4` works too) |

Theme (`Default` or `Amber`), finish sound, clipboard copy, battery report, and Windows Update status live in the More Tools submenu.

### Modules

| File | Purpose |
|---|---|
| `RigKit.ps1` | Bootstrap: params, theme, window sizing, arrow-key menus, CLI loop, AMD UMD pages, GPU Tweaks hub, network workbenches, Debloat & Apps hub |
| `Core/Detect.ps1` | Vendor and GPU-kind detection, real VRAM, display registry slots, cache targets, capability map, `-Detect` report and JSON |
| `Core/Privacy.ps1` | `Protect-ToolkitReport` redaction (MAC, IPv6, IPv4, user paths, computer name, username) and `Export-RedactedToolkitBundle` |
| `Modules/GpuDiag.ps1` | All adapters, all display slots with vendor tags, AMD UMD keys when present, shader cache sizes, `.reg` backup of the primary display slot |
| `Modules/LowSpec/LowSpec.ps1` + `Actions\*.ps1` | Low-Spec engine: hardware score, tier eligibility, preview diff, warnings, backup-then-apply, undo restore, beginner guide |
| `Modules/LowSpec/GpuTweaks.ps1` | Config loader, vendor and tier filtering, preview suggestions, and menu for GPU / Performance Tweaks |
| `Modules/NetworkTools.ps1` | Network helpers: batch TCP probe, async batch ping, live traceroute, custom DNS lookup, leak/resolver check, HTTP/HTTPS probe, MTU discovery, ARP and routing view, subnet calculator, offline MAC lookup, DHCP preview/release/renew, gateway admin URL |
| `Modules/Debloat/Debloat.ps1` | Native Debloat & Apps engine: config validation, protected-pattern guard, installed and provisioned package plan, preview, typed `REMOVE` apply gate, manifest, removal log |
| `Modules/NetworkHealth.ps1` | PASS/FAIL Network Health Card, Wi-Fi link quality, proxy check, Cloudflare download speed test |
| `Modules/RepairRunner.ps1` | Guided DISM then SFC repair with dry-run default and `-Execute` guard, event error summary, startup and service health |
| `Modules/DiskAndSystem.ps1` | Disk health with 85% warning, network deep snapshot, safe temp and shader cache cleanup |
| `Modules/SystemHealth.ps1` | Uptime and RAM, pending reboot, crash dumps, firewall / Secure Boot / TPM / Defender, W32Time, quick health check, restore point helper |
| `Modules/PrivacyToggles.ps1` | Opt-in privacy toggles with automatic `.reg` backup and undo |
| `Modules/ExtraTools.ps1` | DNS benchmark, bounded port scanner, battery report, Windows Update status, startup manager, restore point list, activity log export, finish sound |
| `Config/RigKit.config.json` | Default targets, event window, speed test size, redaction settings, saved theme, finish sound |
| `Config/LowSpec/scoring.json` | Point bands for RAM, CPU cores, disk type, and GPU class / VRAM |
| `Config/LowSpec/tier-*.json` | Tier `minScore`, label, summary, and action list for each of the four tiers |
| `Config/LowSpec/gpu-tweaks.json` | Config-driven GPU / Performance Tweaks entries with vendor, tier, registry or `actionRef` data |
| `Config/oui-vendors.json` | Offline curated OUI prefix table for MAC vendor lookup (subset of IEEE registry, no API call) |
| `Config/Debloat/debloat.json` | Exact Appx allowlist, Safe and Extended profiles, and protected system patterns |
| `Config/ClayPotato/claypotato.json` | Experimental Clay Potato proxy metadata for D3D9 and D3D11, SHA256 pins, bias presets and limits, tested games list, safety tokens (including dynamic D3D11 opt-in), and no-grass overrides |
| `Config/ClayPotato/signatures.json` | Bounded read-only signature catalog for PE/D3D/UE4 offsets and feature availability |

### CLI and automation

CLI flags never request elevation and never change the terminal size. Flags can be combined, so `-Health -Export` saves a full report.

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect        # hardware report + capability map
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect -Json  # machine-readable JSON
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -GameScan "C:\Games\MyGame"        # read-only Clay Potato scan
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -GameScan "C:\Games\MyGame" -Json  # machine-readable JSON
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -CheckUpdate   # read-only GitHub latest release check
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -CheckUpdate -Json
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Health        # full health check
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -NetTest       # network PASS/FAIL card
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Export        # save redacted report to Logs\
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -History       # last 20 activity log lines
```

| Flag | Description |
|---|---|
| `-Help` | Show command-line help and attribution |
| `-Detect` | Hardware detection report and capability map for any vendor |
| `-GameScan [path]` | Read-only Clay Potato game scan for an optional `.exe` or folder; reports static PE import offsets, opt-in dynamic D3D11 load hints, and feature availability |
| `-CheckUpdate` | Read-only GitHub latest release check with current vs latest version and release link; never downloads or installs |
| `-Json` | With `-Detect`, `-GameScan`, or `-CheckUpdate`: machine-readable JSON for GUIs, dashboards, or scripts |
| `-Health` | Full health check across modules |
| `-NetTest` | Network PASS/FAIL card with adapter, gateway, ping, DNS, and TCP checks |
| `-Export` | Save the redacted report to `Logs\` (combine with `-Health` or `-NetTest`) |
| `-History` | Last 20 activity log lines |

## Safety and privacy

- Network-changing actions require typed `YES` or a dry-run preview. DNS switcher, adapter restart, deep reset, and DHCP release/renew all ask for typed `YES`; the gateway admin page asks `Y/N` before opening a validated URL. Debloat & Apps requires typed `REMOVE` after a preview. Tier 1 - Aggressive requires typing `AGGRESSIVE`.
- Registry changes are snapshotted before writing. Low-Spec Mode and GPU / Performance Tweaks write `Backups\LowSpec_<timestamp>.json`; privacy toggles and display backups write `.reg` or JSON files to `Backups\`. Debloat writes `Backups\Debloat_<timestamp>.json` and logs each result to `Logs\debloat.log`.
- `Logs/` and `Backups/` are git-ignored and never committed. Keep them private because they can contain machine-specific data.
- No telemetry and no cloud uploads. Network tools only contact the hosts you run them against; the read-only DNS leak/resolver check sends DNS queries to the public resolver echo endpoints `whoami.akamai.net` and `o-o.myaddr.l.google.com` only when you run it, and MAC vendor lookup uses the offline `Config\oui-vendors.json` table. `-Export` reports are redacted locally for MAC addresses, IPv4 and IPv6 addresses, username, computer name, and user paths. Check for Updates only runs when you pick `[U]` in the main hub or System Health & Tools, or pass `-CheckUpdate`; it makes one public GET request to the GitHub latest release API, has no background polling, and never auto-downloads or auto-installs. The result is logged locally like other app actions.
- Low-Spec Mode and GPU / Performance Tweaks never write GPU driver registry keys. Brand names are used only to describe hardware compatibility. No vendor SDKs are used. Clay Potato Lab ships two pinned, source-included experimental proxy DLLs (D3D9 and D3D11) for its own per-game feature and never copies them to `System32`, `SysWOW64`, or the Windows folder.
- Clay Potato Lab detection is read-only: static PE imports for `d3d9.dll` and `d3d11.dll`, loader imports (`LoadLibrary*`/`GetProcAddress`), config section offsets, bounded string signatures, and bounded raw ASCII/UTF-16LE dynamic-hint string evidence only. Dynamic D3D11 hints are heuristic, require explicit typed `D3D11` opt-in, and never add a proxy automatically; runtime loading may still fail and unsigned proxies may be rejected by anti-cheat or online game policies. It never attaches to a game process, never reads or patches live game memory, and never decrypts or bypasses `.ini.Encrypt` configs. Installs need typed `CLAY` (plus typed `OVERWRITE` for existing files), changing bias verifies every installed file hash and needs typed `BIAS` while rewriting only `claypotato.ini` and its manifest record, restore needs typed `RESTORE`, and every write is recorded in `Backups\ClayPotato\` with tamper checks. When no-grass is blocked or unavailable, it falls back to clay-only with a warning and leaves game configs untouched. The tested games list is informational and experimental only, based on user testing on this PC, and is not a guarantee of support or anti-cheat acceptance. The local proxy DLLs are unsigned, experimental, and used at your own risk on games you own; no anti-cheat bypass is provided or supported.
- Debloat & Apps is a native RIGKIT module, not a remote WinUtil wrapper. Only exact package IDs in the allowlist can be removed, protected patterns always win, and the apply engine refuses to run without its explicit `-Approved` gate.
- Temp and shader cache cleanup is the only Low-Spec action that is not reversible. The preview shows folder sizes before anything is deleted. Removed Store apps can be reinstalled from Microsoft Store if needed.

## FAQ

**Does RIGKIT need Administrator rights?**
Menu mode self-elevates because registry backups, restore points, power plan changes, HAGS (`HKLM`), and repair tools need it. CLI information flags such as `-Help`, `-Detect`, `-Detect -Json`, `-GameScan`, `-GameScan -Json`, `-CheckUpdate`, `-CheckUpdate -Json`, `-Health`, `-NetTest`, and `-History` do not elevate.

**Is Clay Potato Lab a cheat or anti-cheat bypass?**
No. It is an educational graphics/config experiment. The offset scanner is read-only static PE and config analysis plus bounded dynamic-hint string checks, there is no live memory patching, no process attach, and no encrypted-config decryption. The optional local D3D9/D3D11 proxies only adjust texture sampler mip bias, dynamic D3D11 hints stay opt-in only, and the no-grass feature only edits plaintext UE4 config files. Both may violate a game's or anti-cheat's policy, so they stay opt-in with previews, typed confirmations, per-game manifests, and restore; use them only on games you own and accept the risk.

**Does it work on NVIDIA and Intel PCs?**
Yes. Diagnostics, cleaner, vault, network tools, health modules, Low-Spec Mode, and GPU / Performance Tweaks are vendor-neutral. The AMD and NVIDIA preset entries in `gpu-tweaks.json` only set Windows scheduling values, not driver keys. Only the AMD UMD profile page is AMD-only, and it explains itself on other vendors instead of writing anything.

**Why does HAGS warn me twice?**
Because it changes a machine-wide `HKLM` value and requires a reboot. The preview shows the risk first, and the apply step asks again with **No** as the default answer. On old or unsupported drivers it can cause stutter, crashes, or a black screen.

**Is the Low-Spec recommendation hardcoded?**
No. RAM, CPU cores, disk type, GPU class, and VRAM are detected at runtime. The score comes from `Config/LowSpec/scoring.json`, and the thresholds come from each tier's `minScore` in `Config/LowSpec/tier-*.json`.

**My GPU is classified as the wrong kind. What should I do?**
Open an issue with your `-Detect` output. The classifier uses vendor naming patterns rather than a model whitelist, so a missing naming pattern is easy to add.

**Does Low-Spec Mode replace AMD UMD potato tweaks?**
No. Low-Spec Mode only applies plain Windows settings. AMD UMD profiles remain separate on their own page and remain gated to AMD hardware with a `\UMD` slot.

**Does GPU / Performance Tweaks auto-apply after a tier recommendation?**
No. Matching tweaks appear as suggestions only. They stay outside the Low-Spec tier apply plan until you review them on the `[P]` page, run the dry-run preview, and confirm with typed `YES`. Applying snapshots to `Backups\` first, and `[U]` restores the latest LowSpec snapshot.

**Is Debloat & Apps safe?**
It is a native RIGKIT module limited to the exact allowlist in `Config\Debloat\debloat.json`. Safe is the default profile, protected system patterns always win, every run is preview-first with a typed `REMOVE` confirmation, and every result is written to `Backups\Debloat_<timestamp>.json` and `Logs\debloat.log`. It does not wrap WinUtil or download a remote script. Removed Store apps can usually be reinstalled from Microsoft Store if needed.

**Does the DNS leak check test my browser?**
No. It is a read-only resolver diagnostic: it lists adapter DNS servers, classifies known providers, and compares configured DNS egress through public resolver echo queries to `whoami.akamai.net` and `o-o.myaddr.l.google.com`. It does not inspect browser traffic, VPN leaks, or proxy configuration.

**Is MAC vendor lookup online?**
No. It uses the offline curated table in `Config\oui-vendors.json`, which is a subset of common prefixes rather than the full IEEE registry. Add your own 6-hex-digit OUI prefixes there if you need more.

**The layout looks cramped or cut off on my display. Can I resize the window?**
Yes. RIGKIT keeps its window resize frame even with the title bar removed, so drag any window edge or corner to resize it. This is handy on laptops or high display scaling where the default console grid feels too tight. Window resizing works the same way inside Windows Terminal.

## Documentation

- [CHANGELOG.md](CHANGELOG.md): release history, the v4.0.0 migration notes from AMD TOOLKIT v3.0.0-rc4, and the v4.1.0 notes for GPU / Performance Tweaks, expanded network workbenches, Debloat & Apps, and experimental Clay Potato Lab.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to test, what to include in hardware reports, and the pull request checklist.
- [SECURITY.md](SECURITY.md): how to report a security issue and what to keep out of public logs.
- [LICENSE](LICENSE): MIT license text.
- `Config/LowSpec/scoring.json`, `Config/LowSpec/tier-*.json`, and `Config/LowSpec/gpu-tweaks.json`: the live scoring, tier, and GPU tweak configuration.
- `Config/Debloat/debloat.json` and `Config/oui-vendors.json`: the Debloat allowlist and profiles, plus the offline OUI vendor table.

Project layout:

```text
RIGKIT/
|-- Launch_RigKit.bat          one-click launcher (self-elevates, optional zero-UAC task)
|-- Install_AdminTask.bat      registers the RIGKIT_Elevated scheduled task
|-- RigKit.ps1                 main script: theme, window, menus, CLI
|-- Core/
|   |-- Detect.ps1             hardware detection + capability map
|   `-- Privacy.ps1            report redaction + export
|-- Modules/
|   |-- Debloat/
|   |   `-- Debloat.ps1        native Appx allowlist remover, preview, manifest, log
|   |-- ClayPotato/
|   |   |-- ClayPotato.ps1     read-only game scan, proxy install, no-grass, restore
|   |   |-- ClayPotatoScanner.cs static PE/import + bounded signature scanner
|   |   `-- Native/            d3d9/d3d11 proxy sources, probes, pinned x64 builds, notes
|   |-- LowSpec/
|   |   |-- LowSpec.ps1        scoring, tiers, preview, apply, undo, guide
|   |   |-- GpuTweaks.ps1      config-driven GPU / Performance Tweaks
|   |   `-- Actions/
|   |       |-- Power.ps1      power plans, Ultimate Performance + restore
|   |       |-- Gaming.ps1     Game DVR, Game Mode, HAGS, fullscreen opt fix
|   |       |-- Visuals.ps1    transparency + animations
|   |       |-- Background.ps1 background apps switch
|   |       `-- Storage.ps1    temp + shader cache cleanup
|   |-- DiskAndSystem.ps1
|   |-- ExtraTools.ps1
|   |-- GpuDiag.ps1
|   |-- NetworkHealth.ps1
|   |-- NetworkTools.ps1       batch ping/TCP, traceroute, DNS, DHCP, MTU, HTTP, subnet, OUI
|   |-- PrivacyToggles.ps1
|   |-- RepairRunner.ps1
|   `-- SystemHealth.ps1
|-- Config/
|   |-- RigKit.config.json
|   |-- oui-vendors.json
|   |-- Debloat/
|   |   `-- debloat.json
|   |-- ClayPotato/
|   |   |-- claypotato.json    D3D9/D3D11 proxy SHA256 pins, bias limits, no-grass overrides
|   |   `-- signatures.json    bounded read-only offset/signature catalog
|   `-- LowSpec/
|       |-- scoring.json
|       |-- gpu-tweaks.json
|       |-- tier-aggressive.json
|       |-- tier-low.json
|       |-- tier-balanced.json
|       `-- tier-full.json
|-- assets/
|   |-- logo.png               RIGKIT block logo
|   `-- readme/                hub hero and module showcase screenshots
|-- Backups/                   git-ignored undo snapshots, backups, restore copies
|-- Logs/                      git-ignored activity log and exported reports
|-- CHANGELOG.md
|-- CONTRIBUTING.md
|-- SECURITY.md
|-- LICENSE
`-- README.md
```

## Contributing

Issues and pull requests are welcome. To ask for support for new hardware or a new GPU naming pattern, run this and paste the output in an issue:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
```

It lists adapters, GPU kinds, VRAM, display registry slots, detected shader caches, and capability flags. Remove anything you consider private before posting, or run `-Health -Export` for a redacted report.

When changing code, keep Windows PowerShell 5.1 compatibility (no PS7-only syntax) and keep Low-Spec changes config-driven where possible. Parse check every `.ps1` and `.json` file before opening a pull request, and see [CONTRIBUTING.md](CONTRIBUTING.md) for the full checklist.

## Credits

Created and maintained by **Master J.**

Pattern sources and inspiration (MIT-licensed projects):

- ChrisTitusTech/winutil: preset mindset and repair ordering (DISM before SFC)
- Raphire/Win11Debloat: opt-in toggles with apply and undo discipline
- 0x0bug/windows-diagnostics-toolkit: read-only diagnostics, privacy redaction, module evidence cards
- johninfra/windows-it-diagnostic-toolkit: PASS/FAIL connectivity checks
- muratpalak/Windows-IT-Support-Toolkit: threshold warnings and report viewing

## License

[MIT](LICENSE)

Copyright (c) 2026 Master J.
