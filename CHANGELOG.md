# Changelog

All notable changes to RIGKIT are documented here. The format follows Keep a Changelog and versions use semantic versioning.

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
