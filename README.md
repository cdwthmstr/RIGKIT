<div align="center">

<img src="assets/logo.png" alt="RIGKIT logo: block letters RIG in steel and KIT in blue with the subtitle Windows PC Toolkit" width="190" />

# RIGKIT: Windows PC Toolkit

**One console. Every GPU. A smarter Low-Spec Mode.**

RIGKIT is a vendor-neutral Windows 10 and 11 toolkit for diagnostics, safe cleanups,<br />
network checks, registry backups, and hardware-aware Low-Spec tuning.<br />
No installer, no dependencies, no telemetry.

[![Windows 10 / 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0b1220?style=flat-square&logo=windows&logoColor=white)](#requirements)
[![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-2563eb?style=flat-square&logo=powershell&logoColor=white)](#requirements)
[![Version 4.0.0](https://img.shields.io/badge/version-4.0.0-f59e0b?style=flat-square)](https://github.com/cdwthmstr/RIGKIT/releases/tag/v4.0.0)
[![MIT license](https://img.shields.io/badge/license-MIT-22c55e?style=flat-square)](LICENSE)
[![Vendor neutral](https://img.shields.io/badge/GPU-AMD%20%7C%20NVIDIA%20%7C%20Intel-8b5cf6?style=flat-square)](#support-matrix)
[![Created by Master J.](https://img.shields.io/badge/created%20by-Master%20J.-0ea5e9?style=flat-square)](#credits)

<sub>**English** · [Quick start](#quick-start) · [Showcases](#showcases) · [Low-Spec Mode](#low-spec-mode) · [Hardware detection](#hardware-detection) · [CLI](#cli-and-automation) · [Safety](#safety-and-privacy) · [FAQ](#faq)</sub>

<a href="#quick-start"><img alt="Quick start" src="https://img.shields.io/badge/Quick%20start-0ea5e9?style=for-the-badge&logo=windows&logoColor=white" height="40"></a> <a href="#low-spec-mode"><img alt="Explore Low-Spec Mode" src="https://img.shields.io/badge/Low--Spec%20Mode-22c55e?style=for-the-badge" height="40"></a> <a href="#cli-and-automation"><img alt="CLI reference" src="https://img.shields.io/badge/CLI%20reference-1e293b?style=for-the-badge&logo=powershell&logoColor=white" height="40"></a>

<br />

<a href="assets/readme/hero.png"><img src="assets/readme/hero.png" alt="RIGKIT Low-Spec Mode console on a Windows PC with a Ryzen 5 5600G, 31.4 GB RAM, NVMe disk, and integrated Radeon graphics. The hardware score is 65 out of 100 with RAM +58, CPU +22, Disk +4, and GPU +4. The recommended tier is Tier 4 - Full." width="1000" /></a>

<sub>RIGKIT Low-Spec Mode on a real PC. The <b>65/100</b> score comes from live hardware detection before anything is changed. Recommended tier: <b>Tier 4 - Full</b>.</sub>

</div>

## What RIGKIT does

Created by **Master J.**, RIGKIT turns a stock Windows install into a clean, diagnosed, and properly backed-up machine from one polished console. Launch it from a single `.bat` file and you get an arrow-key menu for hardware diagnostics, safe cache cleanup, network troubleshooting, system health cards, guided repairs, privacy toggles, and a registry backup vault.

The flagship feature is **Low-Spec Mode**, rebuilt in v4.0.0 to work on any GPU vendor. It reads your real CPU, RAM, disk, GPU class, and VRAM, turns those facts into a **0-100 hardware score**, and recommends one of four tiers from plain config files. Every tier is previewed before it runs, every registry and power-plan change is snapshotted first, and `[U] Undo Last Apply` restores the previous state. Temp and shader cache cleanup is the only action that cannot be undone, and the preview says so before you confirm.

RIGKIT is not an installer, not a driver mod, and not a wrapper around someone else's scripts. Everything runs locally from this folder on the built-in Windows PowerShell 5.1.

## Quick start

### Requirements

Windows 10 or Windows 11 with the built-in **Windows PowerShell 5.1**. No installer, no dependencies, no vendor SDKs, and no bundled binaries. Menu mode asks for Administrator rights once because registry backups, restore points, power plans, and HAGS need them. CLI information flags never elevate and never resize the terminal.

### Run it

1. Download **`RIGKIT-v4.0.0.zip`** from [Releases](https://github.com/cdwthmstr/RIGKIT/releases/tag/v4.0.0), use `Code` > `Download ZIP`, or clone it:

   ```powershell
   git clone https://github.com/cdwthmstr/RIGKIT.git
   cd RIGKIT
   ```

2. Double-click **`Launch_RigKit.bat`**. Approve the UAC prompt once. RIGKIT opens a centered, borderless console and sizes it for its menu grid, or uses a comfortable centered window inside Windows Terminal when available.
3. Move with the **Up/Down arrows** and press **Enter**, or press the highlighted hotkey letter directly. Press `/` in any menu to filter items, `Esc` to go back, and `Q` or `Alt+F4` to close.

**Optional zero-UAC launch:** run `Install_AdminTask.bat` once. It registers the `RIGKIT_Elevated` scheduled task, so future launches from `Launch_RigKit.bat` open elevated without a UAC prompt. Re-run it if you move the folder.

**First CLI check:** open PowerShell in the RIGKIT folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
```

The first prints every flag. The second prints a read-only hardware report and capability map for your PC.

## Showcases

Every screen below was captured from RIGKIT v4.0.0 running on a real Windows 11 machine. Click any image to open it at full resolution.

### Preview first, warnings included

<a href="assets/readme/preview.png"><img src="assets/readme/preview.png" alt="RIGKIT preview screen for Tier 1 - Aggressive showing each action as ON or ASK, followed by a Warnings - Read Before Applying block for aggressive tweaks, HAGS medium risk, and non-reversible cache cleanup." width="860" /></a>

Pick a tier and RIGKIT shows exactly what will run, what will be skipped, and what still needs an answer before a single registry value is written. The `WARNINGS - READ BEFORE APPLYING` block is part of the preview, so the sharp edges show up before the confirmation prompt, not in a wiki after the fact.

### A beginner guide inside the app

<a href="assets/readme/guide.png"><img src="assets/readme/guide.png" alt="RIGKIT Low-Spec Mode beginner guide showing the detected PC summary, a 65 out of 100 score, and a tier comparison table with ON, ASK, and off values for every action." width="860" /></a>

Press `[I]` inside Low-Spec Mode for a plain-language explanation of the score, why each action is included or left off, and a side-by-side tier table. It prints your current PC and score at the top so the recommendation makes sense in context.

### Hardware diagnostics that adapt to your GPU

<a href="assets/readme/detect.png"><img src="assets/readme/detect.png" alt="RIGKIT hardware report listing the CPU, primary GPU, VRAM, memory, NVMe system disk, display adapters, registry slots, shader caches, and capability flags." width="860" /></a>

`-Detect` prints every display adapter, real VRAM, display-class registry slots, detected shader caches, and capability flags. Add `-Json` for machine-readable output. Reports are read-only, and `-Export` redacts MAC addresses, IP addresses, user paths, computer name, and username locally.

### AMD UMD profiles stay on their own gated page

<a href="assets/readme/amd.png"><img src="assets/readme/amd.png" alt="RIGKIT GPU Tweaks screen showing the AMD UMD Profiles page with Levels 1 through 6, Hybrid Balance, live registry diff, and reset options for a Radeon slot." width="860" /></a>

The classic Levels 1-6 `LodAdj` profiles live behind `[A] AMD UMD Profiles` in the GPU Tweaks hub. That page only writes when an AMD `\UMD` slot exists. On NVIDIA, Intel, or unknown GPUs the page stays visible, explains why tuning is unavailable, and writes nothing. Low-Spec Mode stays open to every vendor on its own separate page.

## Low-Spec Mode

Low-Spec Mode is a bundle of plain **Windows-level switches**: power plan, Game DVR, Game Mode, optional HAGS, transparency and animations, background apps, and temp plus shader cache cleanup. It never touches AMD `LodAdj`, NVIDIA driver settings, or Intel graphics keys.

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

## Hardware detection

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
| AMD UMD profiles (Levels 1-6, `LodAdj`, `TFQ`, `ForceSimpleShader`) | **yes** | not yet (`gpu.tuning.nvidia = false`) | not yet (`gpu.tuning.intel = false`) | n/a |

\* NVIDIA and Intel cache paths are detected and only offered when the folder exists. Tuning on NVIDIA and Intel is deliberately gated: the AMD UMD page stays visible, every action explains why it cannot run, and nothing is written to the registry.

AMD UMD page keys: `[1]` Level 1 - Light Potato, `[H]` Level 1.5 - Hybrid Balance, `[2]` Level 2 - Soft Clay, `[3]` Level 3 - Medium Clay, `[4]` Level 4 - Heavy Clay, `[5]` Level 5 - Full Clay, `[6]` Level 6 - Max Potato, `[V]` View Live Registry Diff, `[R]` Reset to Stock Default, `[B]` Back to GPU Tweaks.

## Also in the box

### Main menu map

| Key | Menu | What is inside |
|---|---|---|
| `1` | **System & Diagnostics** | Live snapshot header, `[M]` 1s live monitor, `[I]` full system info, `[P]` top processes, `[U]` uptime and RAM, `[G]` GPU and driver diagnostics, `[R]` refresh, `[E]` export report |
| `2` | **GPU Tweaks & Low-Spec** | `[L]` Low-Spec Mode for every GPU, `[A]` AMD UMD Profiles for AMD with a `\UMD` slot, `[B]` back to hub |
| `3` | **Cleaner & Organizer** | Safe temp, D3D, shader, and thumbnail cache clean, Recycle Bin, Windows Update cache, Downloads organizer |
| `4` | **Backup & Safety Vault** | Driver and registry sanity check, timestamped `.reg` backup, system restore point, view and restore backups, activity logs |
| `5` | **Network & Ping Center** | Ping tools, IP and adapter info, flush DNS and ARP, DNS switcher, port checks, Network Health Card, Wi-Fi quality, Cloudflare speed test, proxy check, deep snapshot, DNS benchmark, bounded port scanner, cheatsheet |
| `6` | **System Health & Tools** | Quick all-in-one health check, event errors, startup manager, service health, crash dumps, firewall / Secure Boot / TPM / Defender card, time sync, guided DISM then SFC, disk health, privacy toggles, redacted export, More Tools `[9]` |
| `Q` / `0` | **Exit** | Close RIGKIT (`Alt+F4` works too) |

Theme (`Default` or `Amber`), finish sound, clipboard copy, battery report, and Windows Update status live in the More Tools submenu.

### Modules

| File | Purpose |
|---|---|
| `RigKit.ps1` | Bootstrap: params, theme, window sizing, arrow-key menus, CLI loop, AMD UMD pages, GPU Tweaks hub |
| `Core/Detect.ps1` | Vendor and GPU-kind detection, real VRAM, display registry slots, cache targets, capability map, `-Detect` report and JSON |
| `Core/Privacy.ps1` | `Protect-ToolkitReport` redaction (MAC, IPv6, IPv4, user paths, computer name, username) and `Export-RedactedToolkitBundle` |
| `Modules/GpuDiag.ps1` | All adapters, all display slots with vendor tags, AMD UMD keys when present, shader cache sizes, `.reg` backup of the primary display slot |
| `Modules/LowSpec/LowSpec.ps1` + `Actions\*.ps1` | Low-Spec engine: hardware score, tier eligibility, preview diff, warnings, backup-then-apply, undo restore, beginner guide |
| `Modules/NetworkHealth.ps1` | PASS/FAIL Network Health Card, Wi-Fi link quality, proxy check, Cloudflare download speed test |
| `Modules/RepairRunner.ps1` | Guided DISM then SFC repair with dry-run default and `-Execute` guard, event error summary, startup and service health |
| `Modules/DiskAndSystem.ps1` | Disk health with 85% warning, network deep snapshot, safe temp and shader cache cleanup |
| `Modules/SystemHealth.ps1` | Uptime and RAM, pending reboot, crash dumps, firewall / Secure Boot / TPM / Defender, W32Time, quick health check, restore point helper |
| `Modules/PrivacyToggles.ps1` | Opt-in privacy toggles with automatic `.reg` backup and undo |
| `Modules/ExtraTools.ps1` | DNS benchmark, bounded port scanner, battery report, Windows Update status, startup manager, restore point list, activity log export, finish sound |
| `Config/RigKit.config.json` | Default targets, event window, speed test size, redaction settings, saved theme, finish sound |
| `Config/LowSpec/scoring.json` | Point bands for RAM, CPU cores, disk type, and GPU class / VRAM |
| `Config/LowSpec/tier-*.json` | Tier `minScore`, label, summary, and action list for each of the four tiers |

### CLI and automation

CLI flags never request elevation and never change the terminal size. Flags can be combined, so `-Health -Export` saves a full report.

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect        # hardware report + capability map
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect -Json  # machine-readable JSON
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Health        # full health check
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -NetTest       # network PASS/FAIL card
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Export        # save redacted report to Logs\
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -History       # last 20 activity log lines
```

| Flag | Description |
|---|---|
| `-Help` | Show command-line help and attribution |
| `-Detect` | Hardware detection report and capability map for any vendor |
| `-Json` | With `-Detect`: machine-readable JSON for GUIs, dashboards, or scripts |
| `-Health` | Full health check across modules |
| `-NetTest` | Network PASS/FAIL card with adapter, gateway, ping, DNS, and TCP checks |
| `-Export` | Save the redacted report to `Logs\` (combine with `-Health` or `-NetTest`) |
| `-History` | Last 20 activity log lines |

## Safety and privacy

- Destructive actions are dry-run by default or require typing `YES`; Tier 1 - Aggressive requires typing `AGGRESSIVE`.
- Registry changes are snapshotted before writing. Low-Spec Mode writes `Backups\LowSpec_<timestamp>.json`; privacy toggles and display backups write `.reg` or JSON files to `Backups\`.
- `Logs/` and `Backups/` are git-ignored and never committed. Keep them private because they can contain machine-specific data.
- No telemetry and no cloud uploads. Network tools only contact the hosts you run them against. `-Export` reports are redacted locally for MAC addresses, IPv4 and IPv6 addresses, username, computer name, and user paths.
- Low-Spec Mode never writes GPU driver registry keys. Brand names are used only to describe hardware compatibility. No vendor SDKs, DLLs, or binaries are bundled.
- Temp and shader cache cleanup is the only Low-Spec action that is not reversible. The preview shows folder sizes before anything is deleted.

## FAQ

**Does RIGKIT need Administrator rights?**
Menu mode self-elevates because registry backups, restore points, power plan changes, HAGS (`HKLM`), and repair tools need it. CLI information flags such as `-Help`, `-Detect`, `-Detect -Json`, `-Health`, `-NetTest`, and `-History` do not elevate.

**Does it work on NVIDIA and Intel PCs?**
Yes. Diagnostics, cleaner, vault, network tools, health modules, and Low-Spec Mode are vendor-neutral. Only the AMD UMD profile page is AMD-only, and it explains itself on other vendors instead of writing anything.

**Why does HAGS warn me twice?**
Because it changes a machine-wide `HKLM` value and requires a reboot. The preview shows the risk first, and the apply step asks again with **No** as the default answer. On old or unsupported drivers it can cause stutter, crashes, or a black screen.

**Is the Low-Spec recommendation hardcoded?**
No. RAM, CPU cores, disk type, GPU class, and VRAM are detected at runtime. The score comes from `Config/LowSpec/scoring.json`, and the thresholds come from each tier's `minScore` in `Config/LowSpec/tier-*.json`.

**My GPU is classified as the wrong kind. What should I do?**
Open an issue with your `-Detect` output. The classifier uses vendor naming patterns rather than a model whitelist, so a missing naming pattern is easy to add.

**Does Low-Spec Mode replace AMD UMD potato tweaks?**
No. Low-Spec Mode only applies plain Windows settings. AMD UMD profiles remain separate on their own page and remain gated to AMD hardware with a `\UMD` slot.

## Documentation

- [CHANGELOG.md](CHANGELOG.md): release history and the v4.0.0 migration notes from AMD TOOLKIT v3.0.0-rc4.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to test, what to include in hardware reports, and the pull request checklist.
- [SECURITY.md](SECURITY.md): how to report a security issue and what to keep out of public logs.
- [LICENSE](LICENSE): MIT license text.
- `Config/LowSpec/scoring.json` and `Config/LowSpec/tier-*.json`: the live scoring and tier configuration.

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
|   |-- LowSpec/
|   |   |-- LowSpec.ps1        scoring, tiers, preview, apply, undo, guide
|   |   `-- Actions/
|   |       |-- Power.ps1      high performance power plan + restore
|   |       |-- Gaming.ps1     Game DVR, Game Mode, HAGS
|   |       |-- Visuals.ps1    transparency + animations
|   |       |-- Background.ps1 background apps switch
|   |       `-- Storage.ps1    temp + shader cache cleanup
|   |-- DiskAndSystem.ps1
|   |-- ExtraTools.ps1
|   |-- GpuDiag.ps1
|   |-- NetworkHealth.ps1
|   |-- PrivacyToggles.ps1
|   |-- RepairRunner.ps1
|   `-- SystemHealth.ps1
|-- Config/
|   |-- RigKit.config.json
|   `-- LowSpec/
|       |-- scoring.json
|       |-- tier-aggressive.json
|       |-- tier-low.json
|       |-- tier-balanced.json
|       `-- tier-full.json
|-- assets/
|   |-- logo.png               RIGKIT block logo
|   `-- readme/                README hero and showcase screenshots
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
