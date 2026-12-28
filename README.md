<div align="center">
  <img src="assets/banner.svg" alt="RIGKIT v4.0.0 - Universal Windows PC Toolkit" width="100%">
  <br><br>

  <img alt="Windows 10 / 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?style=for-the-badge">
  <img alt="PowerShell 5.1+" src="https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=for-the-badge">
  <img alt="Version 4.0.0" src="https://img.shields.io/badge/version-4.0.0-F59E0B?style=for-the-badge">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-22C55E?style=for-the-badge">
  <img alt="Vendor neutral" src="https://img.shields.io/badge/GPU-AMD%20%7C%20NVIDIA%20%7C%20Intel-8B5CF6?style=for-the-badge">
  <img alt="Created by Master J." src="https://img.shields.io/badge/created%20by-Master%20J.-0EA5E9?style=for-the-badge">

  <p>
    <b>One CLI. One menu. One output style. Any GPU vendor.</b><br>
    A Windows 10 / 11 power toolkit for diagnostics, safe cleanup, network checks,
    backups, and a smart, vendor-neutral Low-Spec Mode.
  </p>

  <p>
    <a href="#quick-start">Quick start</a> ·
    <a href="#low-spec-mode">Low-Spec Mode</a> ·
    <a href="#hardware-detection">Hardware detection</a> ·
    <a href="#cli-flags">CLI flags</a> ·
    <a href="#faq">FAQ</a> ·
    <a href="#credits">Credits</a>
  </p>
</div>

## Overview

**RIGKIT v4.0.0** (formerly AMD TOOLKIT v3.0.0-rc4) is a vendor-neutral Windows PC toolkit written for Windows PowerShell 5.1. Launch it from one `.bat` file and you get a centered, borderless arrow-key console that brings together hardware diagnostics, a safe cache cleaner, a `.reg` backup vault, network troubleshooting, system health cards, and a **Low-Spec Mode** that reads your real hardware before recommending anything.

It is not an installer, not a driver mod, and not a wrapper for someone else's scripts. Everything runs locally from this folder, every change is previewed first, and every registry or power-plan change is snapshotted before it is applied so it can be undone.

Created by **Master J.** · MIT License · Windows 10 / 11 · Windows PowerShell 5.1+

## Highlights

| Feature | What it means |
|---|---|
| **Smart hardware detection** | Reads CPU, cores, threads, RAM, system disk type (`NVMe` / `SSD` / `HDD`), OS build, every display adapter, GPU class (`Integrated` / `Discrete` / `Virtual` / `Generic`), real VRAM from the driver registry, and display-class registry slots. No PC model is hardcoded. |
| **Vendor-neutral Low-Spec Mode** | Four tiers driven by a **0-100 hardware score** from `Config/LowSpec/scoring.json` compared against each tier's `minScore`. Includes preview diff, custom toggles, backup, and one-click undo. Works on AMD, NVIDIA, Intel, and unknown GPUs. |
| **Gated AMD UMD profiles** | The classic Levels 1-6 `LodAdj` potato tweaks live on their own page and only run when an AMD `\UMD` slot exists. On other vendors the page stays visible but explains why it is unavailable and writes nothing. |
| **Safe by design** | Dry-run previews, registry snapshots before writing, a `Backups\` vault with restore, redacted exports, and explicit in-app warnings for medium-risk actions like HAGS. |
| **All-in-one console** | Diagnostics, 1-second live monitor, GPU diagnostics, cleaner and downloads organizer, DNS and network tools, health cards, guided DISM/SFC repair, privacy toggles, battery report, startup manager, activity log. |
| **Beginner friendly** | The Low-Spec Mode `[I]` guide includes a tier comparison matrix, ON/OFF per tier with why/pros/cons, an action reference table, and plain-language warnings. |

## Preview

Example Low-Spec Mode header on the author's machine (AMD Ryzen 5 5600G, 31.4 GB RAM, NVMe, integrated Radeon graphics):

```text
:: LOW-SPEC MODE ::  Windows-level tweaks for every GPU vendor
  CPU: AMD Ryzen 5 5600G with Radeon Graphics (6 cores)   RAM: 31.4 GB   Disk: NVMe
  GPU: AMD Radeon(TM) Graphics [AMD] [Integrated, 512 MB]   Auto-detect: Tier 4 - Full (65/100)
  Score 65/100: RAM +58, CPU +22, Disk +4, GPU +4 | Windows tweaks only, never LodAdj.
  Pick a tier or [A], press [I] for the beginner guide, [V] to preview first, [U] to undo. Last: none yet

  > [A] Auto-Apply Recommended (Tier 4 - Full)   Preview then apply the best-fit profile for this PC
    [1] Tier 1 - Aggressive                      Score 0-19: weakest PCs (low RAM, HDD, or old/weak CPU)
    [2] Tier 2 - Low                             Score 20-37: budget PC / laptop, modest RAM/CPU or iGPU
    [3] Tier 3 - Balanced                        Score 38-57: mid-range PC, decent CPU/RAM or entry/mid GPU
    [4] Tier 4 - Full                            Score 58-100: strong PC with big RAM, many cores or dedicated GPU
    [I] What is this? (Beginner Guide)           Tier table, ON/OFF per tier, why, pros & cons, action reference
    [C] Custom Toggles                           Pick which actions to turn ON or OFF
    [V] Preview Diff (Recommended Tier)          Current -> target values, read-only
    [U] Undo Last Apply                          Restore registry + power plan from latest backup
    [B] Back to GPU Tweaks                       Return to the GPU Tweaks menu
```

Example hardware report:

```text
:: RIGKIT v4.0.0 HARDWARE REPORT ::
CPU          : AMD Ryzen 5 5600G with Radeon Graphics [6 cores / 12 threads]
Primary GPU  : AMD Radeon(TM) Graphics [AMD, Integrated] | VRAM 512 MB | driver 31.0.21921.1000
Memory / OS  : 31.4 GB RAM | system disk NVMe | Windows build 26200 | Desktop
Profile mode : FULL

Adapters:
  - [OTHER  ] Virtual    Virtual Display Adapter | VRAM 0 MB | OK
  - [AMD    ] Integrated AMD Radeon(TM) Graphics | VRAM 512 MB | OK

Display class registry slots:
  Slot 0000 [AMD    ] AMD Radeon(TM) Graphics | UMD key: True <- primary <- UMD tuning slot
  Slot 0001 [OTHER  ] Virtual Display Adapter | UMD key: False
```

## Quick start

**Requirements:** Windows 10 or Windows 11 with the built-in Windows PowerShell 5.1. No installer, no dependencies, no vendor SDKs, no bundled binaries.

1. Download this repository (`Code` > `Download ZIP`) or clone it, then extract it anywhere you like.
2. Double-click **`Launch_RigKit.bat`**. It requests Administrator rights once (UAC), then opens the centered borderless menu in Windows Terminal when available.
3. Navigate with the arrow keys and `Enter`, or use the hotkey letters directly. Press `/` in any menu to filter items, `Esc` to go back, and `Q` or `Alt+F4` to close.

**Optional zero-UAC launch:** run `Install_AdminTask.bat` once. It registers the `RIGKIT_Elevated` scheduled task, so future launches from `Launch_RigKit.bat` open elevated with no UAC prompt. Re-run it if you move the folder.

**CLI mode** never elevates and never resizes the terminal:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect        # hardware report + capability map
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect -Json  # machine-readable JSON
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Health        # full health check
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -NetTest       # network PASS/FAIL card
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Export        # save redacted report to Logs\
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -History       # last 20 activity log lines
```

Flags can be combined. For example, `-Health -Export` saves the full report.

## Main menu

| Key | Menu | What is inside |
|---|---|---|
| `1` | **System & Diagnostics** | Live snapshot header, `[M]` 1s live monitor, `[I]` full system info, `[P]` top processes, `[U]` uptime and RAM, `[G]` GPU and driver diagnostics, `[R]` refresh, `[E]` export report |
| `2` | **GPU Tweaks & Low-Spec** | `[L]` Low-Spec Mode (all GPUs), `[A]` AMD UMD Profiles (AMD only), `[B]` back to hub |
| `3` | **Cleaner & Organizer** | Safe temp/D3D/shader/thumbnail cache clean, Recycle Bin, Windows Update cache, Downloads organizer |
| `4` | **Backup & Safety Vault** | Driver and registry sanity check, timestamped `.reg` backup, system restore point, view and restore backups, activity logs |
| `5` | **Network & Ping Center** | Ping tools, IP and adapter info, flush DNS/ARP, DNS switcher, port checks, Network Health Card, Wi-Fi quality, Cloudflare speed test, proxy check, deep snapshot, DNS benchmark, bounded port scanner, cheatsheet |
| `6` | **System Health & Tools** | Quick all-in-one health check, event errors, startup manager, service health, crash dumps, firewall/Secure Boot/TPM/Defender card, time sync, guided DISM -> SFC, disk health, privacy toggles, redacted export, More Tools `[9]` |
| `Q` / `0` | **Exit** | Close RIGKIT (`Alt+F4` works too) |

## Low-Spec Mode

Low-Spec Mode is the flagship feature of v4.0.0. It applies plain **Windows-level switches** (power plan, Game DVR, Game Mode, visuals, background apps, cache clean, optional HAGS) bundled into four tiers. It works on **any GPU vendor** and never touches AMD UMD keys, NVIDIA driver settings, or Intel driver settings.

### How the smart detection works

1. `Core/Detect.ps1` reads real hardware facts: RAM, CPU cores, system disk type, OS build, every display adapter, GPU class, and real VRAM. On hybrid laptops, the discrete GPU is selected as the **best GPU** for scoring even if the integrated GPU is driving the display.
2. `Modules/LowSpec/LowSpec.ps1` scores each category using the point bands in `Config/LowSpec/scoring.json`, sums them, and normalizes the total to **0-100**.
3. The tier with the highest `minScore` that the score reaches is recommended. Thresholds and action lists live in `Config/LowSpec/tier-*.json`, so tuning the system does not require code changes.
4. Nothing is applied until you preview and confirm. Before writing, RIGKIT saves a full undo snapshot to `Backups\LowSpec_<yyyyMMdd_HHmmss>.json`.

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
| 4 GB RAM, 2 cores, HDD, integrated GPU | -8 (clamped) | 0 | Tier 1 - Aggressive |
| 8 GB RAM, 4 cores, SSD, integrated GPU | 30 | 22 | Tier 2 - Low |
| 12 GB RAM, 6 cores, SSD, integrated GPU | 56 | 41 | Tier 3 - Balanced |
| 15.9 GB RAM, 6 cores, NVMe, RTX 3060 12 GB | 108 | 79 | Tier 4 - Full |
| 31.4 GB RAM, 6 cores, NVMe, integrated Radeon | 88 | 65 | Tier 4 - Full |

### Tiers and actions

`ON` = included, `ASK` = asks during apply with a warning (default No), `-` = not included.

| Tier | Score range | `minScore` | Power plan | Game DVR off | Game Mode on | HAGS | Visuals | Background apps | Cache clean |
|---|---|---:|---|---|---|---|---|---|---|
| **Tier 1 - Aggressive** | 0-19 | 0 | ON | ON | ON | ASK | ON | ON | ON |
| **Tier 2 - Low** | 20-37 | 20 | ON | ON | ON | - | ON | ON | ON |
| **Tier 3 - Balanced** | 38-57 | 38 | ON | ON | ON | - | ON | - | ON |
| **Tier 4 - Full** | 58-100 | 58 | - | ON | ON | - | - | - | ON |

| Action ID | What it changes | Risk | Reversible? |
|---|---|---|---|
| `power.high_performance` | Switches the active power plan to High Performance with `powercfg.exe`. More power draw and heat, especially on laptops. | Low | Yes, previous scheme GUID is restored by Undo |
| `gaming.gamedvr_off` | Disables Game DVR background recording (`GameDVR_Enabled`, `AppCaptureEnabled`, `HistoricalCaptureEnabled`). `Win+Alt+R` capture stops working. | Low | Yes |
| `gaming.gamemode_on` | Enables Windows Game Mode (`AllowAutoGameMode`, `AutoGameModeEnabled`). | Low | Yes |
| `gaming.hags_on` | Sets `HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\HwSchMode = 2`. Requires Windows 10 2004+ (build 19041+) and a reboot. Can cause stutter, crashes, or a black screen on old or unsupported drivers. | **Medium** | Yes, but a reboot is needed after restoring |
| `visuals.reduce` | Turns off transparency, window animations, and taskbar animations. The UI looks plainer. | Low | Yes |
| `background.apps_off` | Disables background execution for Store/UWP apps (`GlobalUserDisabled = 1`). Background apps stop notifying until opened. | Low | Yes |
| `storage.clean` | Deletes files inside User Temp, `D3DSCache`, and detected vendor shader caches (AMD DxCache/GLCache, NVIDIA DXCache/GLCache/NV_Cache, Intel ShaderCache). Only folders that exist are touched. | Low | **No**, deleted files cannot be restored; shader cache rebuilds on the next game launch |

### Warnings and safety rails

RIGKIT does not hide the sharp edges:

- **Preview warnings:** `[V]` Preview Diff and every apply preview print a `WARNINGS - READ BEFORE APPLYING` block that calls out overkill settings on strong PCs, laptop battery/heat impact, non-reversible cache cleaning, and the HAGS medium-risk notice.
- **HAGS double-check:** HAGS is never auto-applied. During apply it prints a dedicated warning, explains the reboot requirement and possible instability, and defaults to **No**.
- **Tier 1 confirmation:** choosing Tier 1 - Aggressive (or when it is auto-recommended) requires typing `AGGRESSIVE` before anything runs.
- **Undo snapshot:** every apply writes `Backups\LowSpec_<timestamp>.json` containing the previous power plan, registry values (including whether each value existed), and the action list. `[U] Undo Last Apply` restores registry values and the old power plan. Cache cleaning is the only action that cannot be undone.
- **Custom toggles:** `[C]` lets you mark individual actions ON or OFF, then previews and applies only your selection.
- **Read-only preview:** `[V]` shows current versus target values for every action without writing anything.

### Tune it without code

Every weight and threshold is data-driven. Edit `Config/LowSpec/scoring.json` to change point bands:

```json
{
  "categories": {
    "ram":    { "label": "RAM", "bands": [ { "max": 8, "points": 18 }, { "max": 24, "points": 48 } ] },
    "cores":  { "label": "CPU cores", "bands": [ { "max": 4, "points": 8 }, { "max": 8, "points": 30 } ] },
    "disk":   { "label": "System disk", "points": { "HDD": -12, "SSD": 0, "NVMe": 4, "Unknown": 0 } },
    "gpu":    {
      "label": "GPU",
      "integratedPoints": 4,
      "unknownPoints": 0,
      "discreteBands": [ { "maxVramMB": 4096, "points": 16 }, { "maxVramMB": 999999, "points": 34 } ]
    }
  }
}
```

Edit a tier file to move its threshold or change its actions:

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

`Get-RigKitHardware` in `Core/Detect.ps1` returns one object:

| Field | Meaning |
|---|---|
| `GpuVendor` | `AMD` / `NVIDIA` / `Intel` / `GENERIC` / `OTHER` / `UNKNOWN` |
| `GpuKind`, `GpuVramMB` | Primary GPU class (`Integrated` / `Discrete` / `Virtual` / `Generic` / `Unknown`) and real VRAM read from the driver registry `HardwareInformation.qwMemorySize` (fallback `MemorySize`, then WMI `AdapterRAM`), because the 32-bit WMI field wraps above 4 GB |
| `HasDiscreteGpu`, `BestGpuName`, `BestGpuKind`, `BestGpuVramMB` | Strongest adapter on the machine. Any discrete GPU beats an integrated GPU on hybrid laptops, and this is what Low-Spec scoring uses |
| `CpuCores`, `CpuThreads`, `RamGB`, `DiskType`, `IsLaptop`, `OsBuild` | Detected system facts used by Low-Spec Mode (`DiskType` is `NVMe` / `SSD` / `HDD` / `Unknown`) |
| `Adapters[]` | Every display adapter, including virtual ones, each with `Kind` and `VramMB`. Virtual adapters are listed but never treated as "the GPU" |
| `Slots[]` | Every display-class registry slot `0000..0015`, with its vendor and whether a `\UMD` key exists |
| `ActiveSlot` | Registry slot of the primary GPU (any vendor) |
| `UmdSlot` | AMD slot that actually carries `\UMD`, the only thing AMD tuning profiles write to |
| `CacheTargets[]` | Shader-cache folders for the vendors present on this PC |
| `Capabilities` | `cpu.info`, `ram.info`, `gpu.enumerate`, `display.registry.slots`, `display.registry.backup`, `gpu.cache.clean`, `gpu.tuning.umd`, `gpu.tuning.nvidia`, `gpu.tuning.intel`, `lowspec.mode` |

**GPU classification uses vendor naming schemes, not a model whitelist:**

- **NVIDIA:** GeForce / Quadro / TITAN / RTX / GTX / Tesla are classified as Discrete.
- **AMD:** RX, Pro, FirePro, VII, R9, and HD 5000-series or newer are Discrete. Radeon Graphics, Vega, R5 Graphics, 610M-890M, 8060S, and HD 2000-4000 series are Integrated.
- **Intel:** Arc A-series, Arc B-series, Arc Pro, DG1, and DG2 are Discrete. Graphics, HD, UHD, and Iris are Integrated.
- **Other:** virtual display drivers are Virtual, Microsoft Basic adapters are Generic, and anything unrecognized is Unknown.

No module matches vendor strings on its own anymore. Adding deeper NVIDIA or Intel tuning later means adding a branch in `Detect.ps1` plus a provider function; the menus stay the same.

## Support matrix

| Feature | AMD | NVIDIA | Intel | Generic / unknown |
|---|---|---|---|---|
| System and diagnostics, health, network, cleaner, vault, privacy, repair | yes | yes | yes | yes |
| GPU and driver diagnostics (read-only, all adapters + slots) | yes | yes | yes | yes |
| Shader cache discovery and cleaning | DxCache / GLCache | DXCache / GLCache / NV_Cache* | ShaderCache* | D3DSCache only |
| Display registry slot backup (`.reg`) | yes | yes | yes | if a slot exists |
| Low-Spec Mode (Windows-level tiers, preview diff, undo) | **yes** | **yes** | **yes** | **yes** |
| AMD UMD profiles (Levels 1-6, `LodAdj` / `TFQ` / `ForceSimpleShader`) | **yes** | not yet (`gpu.tuning.nvidia = false`) | not yet (`gpu.tuning.intel = false`) | n/a |

\* NVIDIA and Intel cache paths are detected and only offered when the folder exists on the machine. Tuning on NVIDIA/Intel is deliberately gated: the page stays visible, every action answers with an explanation (`Get-TuningUnavailableMessage`), and nothing is written to the registry.

AMD UMD profile page keys: `[1]` Level 1 - Light Potato, `[H]` Level 1.5 - Hybrid Balance, `[2]` Level 2 - Soft Clay, `[3]` Level 3 - Medium Clay, `[4]` Level 4 - Heavy Clay, `[5]` Level 5 - Full Clay, `[6]` Level 6 - Max Potato, `[V]` View Live Registry Diff, `[R]` Reset to Stock Default, `[B]` Back to GPU Tweaks.

## CLI flags

| Flag | Description |
|---|---|
| `-Help` | Show command-line help and attribution |
| `-Detect` | Hardware detection report and capability map for any vendor |
| `-Json` | With `-Detect`: machine-readable JSON for GUIs or web front-ends |
| `-Health` | Full health check across modules |
| `-NetTest` | Network PASS/FAIL card |
| `-Export` | Save the redacted report to `Logs\` (combine with `-Health` or `-NetTest`) |
| `-History` | Last 20 activity log lines |

CLI flags never request elevation and never change the terminal size.

## Modules

| File | Purpose |
|---|---|
| `RigKit.ps1` | Bootstrap: params, theme, window sizing, arrow-key menus, CLI loop, AMD UMD pages, GPU Tweaks hub |
| `Core/Detect.ps1` | Vendor and GPU-kind detection, real VRAM, display registry slots, cache targets, capability map, `-Detect` report and JSON |
| `Core/Privacy.ps1` | `Protect-ToolkitReport` (masks MAC, IPv6, IPv4, user paths, computer name, username) and `Export-RedactedToolkitBundle` |
| `Modules/GpuDiag.ps1` | All adapters, all display slots with vendor tags, AMD UMD keys when present, shader cache sizes, `.reg` backup of the primary display slot |
| `Modules/LowSpec/LowSpec.ps1` + `Actions\*.ps1` | Low-Spec Mode engine: hardware score, tier eligibility, preview diff, warnings, backup-then-apply, undo restore, beginner guide |
| `Modules/NetworkHealth.ps1` | PASS/FAIL Network Health Card, Wi-Fi link quality, proxy check, Cloudflare download speed test |
| `Modules/RepairRunner.ps1` | Guided DISM -> SFC repair (dry-run default, `-Execute` guard), event error summary, startup and service health |
| `Modules/DiskAndSystem.ps1` | Disk health (85% warning), network deep snapshot, safe temp and shader cache cleanup |
| `Modules/SystemHealth.ps1` | Uptime and RAM, pending reboot, crash dumps, firewall/Secure Boot/TPM/Defender, W32Time, quick health check, restore point helper |
| `Modules/PrivacyToggles.ps1` | Opt-in privacy toggles with automatic `.reg` backup and undo |
| `Modules/ExtraTools.ps1` | DNS benchmark, bounded port scanner, battery report, Windows Update status, startup manager, restore point list, activity log export, finish sound |
| `Config/RigKit.config.json` | Default targets, event window, speed test size, redaction settings, saved theme, finish sound |
| `Config/LowSpec/scoring.json` | Point bands for RAM, CPU cores, disk type, and GPU class/VRAM |
| `Config/LowSpec/tier-*.json` | Tier `minScore`, label, summary, and action list for each of the four tiers |

## Project structure

```text
RIGKIT/
|-- Launch_RigKit.bat          one-click launcher (self-elevates, optional zero-UAC task)
|-- Install_AdminTask.bat      registers the RIGKIT_Elevated scheduled task
|-- RigKit.ps1                 main script: theme, window, menus, CLI
|-- Core/
|   |-- Detect.ps1             hardware detection + capability map (the only hardware-aware file)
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
|   `-- banner.svg             README banner
|-- Backups/                   git-ignored undo snapshots, backups, restore copies
|-- Logs/                      git-ignored activity log and exported reports
|-- CHANGELOG.md
|-- LICENSE
`-- README.md
```

## Safety and privacy

- All destructive actions are dry-run by default or require typing `YES`; Tier 1 - Aggressive requires typing `AGGRESSIVE`.
- Registry changes are snapshotted before writing. Low-Spec Mode writes `Backups\LowSpec_<timestamp>.json`; privacy toggles and display backups write `.reg` or JSON files to `Backups\`.
- `Logs/` and `Backups/` are git-ignored and never committed.
- No telemetry and no cloud uploads. Network tools only contact the hosts you run them against; `-Export` reports are redacted locally (MAC, IPv4/IPv6, username, computer name, user paths).
- Low-Spec Mode never writes GPU driver registry keys. Brand names (AMD, NVIDIA, Intel) are used only to describe hardware compatibility. No vendor SDKs, DLLs, or binaries are bundled.
- Temp and shader cache cleanup is the only Low-Spec action that is not reversible; the preview shows folder sizes before anything is deleted.

## FAQ

**Does RIGKIT need Administrator rights?**
The menu mode self-elevates because registry backups, restore points, power plan changes, HAGS (`HKLM`), and repair tools need it. CLI info flags such as `-Help`, `-Detect`, `-Detect -Json`, `-Health`, `-NetTest`, and `-History` do not elevate.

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

## Contributing

Issues and pull requests are welcome. To ask for support for new hardware or a new GPU naming pattern, include the output of:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
```

It lists adapters, GPU kinds, VRAM, display registry slots, detected shader caches, and capability flags. Remove anything you consider private before posting, or run `-Health -Export` for a redacted report.

When changing code, keep Windows PowerShell 5.1 compatibility (no PS7-only syntax) and keep Low-Spec changes config-driven where possible. Parse check every `.ps1` and `.json` file before opening a PR.

## Credits

Created and maintained by **Master J.**

Pattern sources and inspiration (MIT-licensed projects):

- ChrisTitusTech/winutil: preset mindset, repair ordering (DISM before SFC)
- Raphire/Win11Debloat: opt-in toggles with apply/undo discipline
- 0x0bug/windows-diagnostics-toolkit: read-only diagnostics, privacy redaction, module evidence cards
- johninfra/windows-it-diagnostic-toolkit: PASS/FAIL connectivity checks
- muratpalak/Windows-IT-Support-Toolkit: threshold warnings, report viewing

## License

MIT License. See [LICENSE](LICENSE) for the full text.

Copyright (c) 2026 Master J.
