# Contributing to RIGKIT

Thanks for wanting to make RIGKIT better. Bug reports, hardware reports, naming patterns, docs fixes, and focused pull requests are all welcome.

## Ground rules

- Keep **Windows PowerShell 5.1** compatibility. No PS7-only syntax such as ternary operators, null-coalescing, `ForEach-Object -Parallel`, or `??`.
- Keep RIGKIT **vendor-neutral**. Low-Spec Mode must work on AMD, NVIDIA, Intel, and unknown GPUs.
- Keep **AMD UMD tuning** on its own gated page. It only writes when an AMD `\UMD` slot exists.
- Keep Low-Spec scoring and tiers **config-driven** through `Config/LowSpec/scoring.json` and `Config/LowSpec/tier-*.json` where possible.
- Keep the safety rails: preview before apply, HAGS warning with default No, Tier 1 `AGGRESSIVE` confirmation, undo snapshot before writing, and the non-reversible cache-clean warning.
- Do not add installers, bundled binaries, vendor SDKs, telemetry, or cloud uploads.
- Keep the attribution "Created by Master J." in the CLI help and README.

## Before opening a pull request

1. Parse check every PowerShell and JSON file with Windows PowerShell 5.1:

   ```powershell
   Get-ChildItem -Recurse -Include *.ps1 | ForEach-Object {
       $errors = $null
       [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$errors)
       if ($errors.Count) { "$($_.FullName): $($errors.Count) parse error(s)" }
   }
   Get-ChildItem -Recurse -Include *.json | ForEach-Object {
       try { Get-Content $_.FullName -Raw | ConvertFrom-Json | Out-Null }
       catch { "$($_.FullName): $($_.Exception.Message)" }
   }
   ```

2. Run the read-only CLI checks:

   ```powershell
   powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Help
   powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
   powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect -Json
   ```

3. Test Low-Spec apply, HAGS prompts, and undo in a **disposable VM or mock vault**, not on your daily driver. Pull requests that change registry writes need a short note on how they were tested.
4. Never commit `Logs/`, `Backups/`, `.reg` exports, or personal hardware reports.
5. If you refresh README screenshots, capture the real UI, remove personal paths and usernames, and avoid mock data that does not match what RIGKIT prints.

## Reporting hardware or GPU classification issues

Run:

```powershell
powershell -ExecutionPolicy Bypass -File RigKit.ps1 -Detect
```

Open an issue with that output plus your Windows version and PowerShell version. Remove anything you consider private first, or use `-Export` for a redacted report. If a GPU is classified as the wrong kind, include the exact adapter name so the naming pattern in `Core/Detect.ps1` can be updated.

## Pull request checklist

- [ ] PowerShell 5.1 parse check passes for every `.ps1` file.
- [ ] Every `.json` file parses with `ConvertFrom-Json`.
- [ ] Low-Spec behavior stays vendor-neutral and preview-first.
- [ ] AMD UMD writes stay gated to AMD `\UMD` slots.
- [ ] Warnings and confirmation prompts are still present and accurate.
- [ ] README or config docs are updated when flags, tiers, or scoring change.
- [ ] No logs, backups, secrets, or personal data are included.

By contributing, you agree that your changes are licensed under the MIT License in [LICENSE](LICENSE).
