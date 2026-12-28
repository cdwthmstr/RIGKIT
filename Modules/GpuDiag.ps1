# Modules/GpuDiag.ps1 - vendor-neutral GPU / display-driver diagnostics + backup guard (READ-ONLY)
#
# Renamed from Modules/AmdGpuDiag.ps1 in v4.0.0. The screens now list every
# display adapter and every display-class registry slot on the machine, with
# the vendor derived from the driver description - not just AMD. Tuning keys
# (LodAdj / TFQ / EnableUlps) are only shown when an AMD UMD slot really
# exists; on a NVIDIA / Intel box those lines are simply not printed.

function Get-GpuDiagnostics {
    param($Hw)

    if (-not $Hw) { $Hw = $script:RigKitHw }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: GPU & DRIVER DIAGNOSTICS (READ-ONLY) ::')
    $lines.Add("Primary GPU : $($Hw.GpuName) [$($Hw.GpuVendor)] | Driver $($Hw.GpuDriver)")
    $lines.Add('')

    $lines.Add('Adapters (Win32_VideoController):')
    $gpus = @($Hw.Adapters)
    if ($gpus.Count -eq 0) { $lines.Add('  (no adapters reported)') }
    foreach ($g in $gpus) {
        $dd = if ($g.DriverDate) { $g.DriverDate } else { 'n/a' }
        $lines.Add(("  [{0,-7}] {1} | Driver: {2} ({3}) | VRAM: {4} MB | {5}" -f $g.Vendor, $g.Name, $g.Driver, $dd, $g.VramMB, $g.Status))
    }

    $lines.Add('')
    $lines.Add('Display class registry slots (all vendors):')
    $slots = @($Hw.Slots)
    if ($slots.Count -eq 0) { $lines.Add('  (none found)') }
    foreach ($s in $slots) {
        $tag = ''
        if ($Hw.ActiveSlot -eq $s.Slot) { $tag += ' <- primary GPU' }
        if ($Hw.UmdSlot -eq $s.Slot)    { $tag += ' <- UMD tuning slot' }
        $lines.Add(("  Slot {0} [{1,-7}] {2} | UMD key: {3}{4}" -f $s.Slot, $s.Vendor, $s.Desc, $s.HasUmd, $tag))
    }

    if ($Hw.HasUmd) {
        $lines.Add('')
        $lines.Add("AMD UMD tuning keys (Slot $($Hw.UmdSlot)):")
        $props = Get-ItemProperty -LiteralPath (Join-Path $script:RigKitDisplayRegBase "$($Hw.UmdSlot)\UMD") -ErrorAction SilentlyContinue
        if ($props) {
            foreach ($k in @('LodAdj','TextureLod','TextureOpt','TFQ','AnistropyOptimise','TrilinearOptimise','HighQualityAF','ForceSimpleShader')) {
                $v = $props.$k
                if ($null -ne $v -and "$v" -ne '') {
                    $lines.Add(("  {0,-22} = {1}" -f $k, $v))
                }
            }
        }
        $root = Get-ItemProperty -LiteralPath (Join-Path $script:RigKitDisplayRegBase "$($Hw.UmdSlot)") -ErrorAction SilentlyContinue
        $ulps = if ($root) { $root.EnableUlps } else { $null }
        if ($null -ne $ulps) { $lines.Add(("  {0,-22} = {1}" -f 'EnableUlps', $ulps)) }
    } else {
        $lines.Add('')
        $lines.Add('AMD UMD tuning keys : not present on this machine')
        $lines.Add("Tuning status       : $(Get-TuningUnavailableMessage -HwVendor $Hw.GpuVendor)")
    }

    $lines.Add('')
    $lines.Add('Shader caches for the vendors present:')
    $ct = @($Hw.CacheTargets)
    if ($ct.Count -eq 0) { $lines.Add('  (none)') }
    foreach ($c in $ct) {
        $mb = 0
        if (Test-Path -LiteralPath $c.Path) { $mb = Get-FolderSizeMB -Path $c.Path }
        $ex = if (Test-Path -LiteralPath $c.Path) { "$mb MB" } else { 'not present' }
        $lines.Add(("  {0,-22} {1}" -f $c.Label, $ex))
    }
    return ($lines -join [Environment]::NewLine)
}

function Backup-GpuDisplayRegistry {
    # Backs up the primary GPU's display-class slot (any vendor). Returns the
    # .reg path, or $null when this machine has no such slot.
    $hw = $script:RigKitHw
    if (-not $hw) { $hw = Get-RigKitHardware -VaultDir (Join-Path (Split-Path -Parent $PSScriptRoot) 'Backups') }

    $cmd = $null
    $prefix = 'GPU'
    if ($hw.UmdSlot) {
        $cmd = "$($hw.RegBaseCmd)\$($hw.UmdSlot)"
        $prefix = 'AMD_Display'
    } elseif ($hw.ActiveSlotCmd) {
        $cmd = $hw.ActiveSlotCmd
        $prefix = if ($hw.ActiveSlotVendor) { "$($hw.ActiveSlotVendor)_Display" } else { 'GPU_Display' }
    }
    if (-not $cmd) { return $null }

    $root = Split-Path -Parent $PSScriptRoot
    $backupDir = Join-Path $root 'Backups'
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $outReg = Join-Path $backupDir "${prefix}_Registry-$stamp.reg"
    reg.exe export $cmd $outReg /y | Out-Null
    return $outReg
}

function Show-GpuDiagnostics {
    $r = Get-GpuDiagnostics
    Write-Host ""
    Write-Host $r -ForegroundColor Magenta
    return $r
}

function Invoke-GpuBackupMenu {
    $path = Backup-GpuDisplayRegistry
    Write-Host ""
    if ($path) {
        Write-Host "[OK] Exported display registry backup to: $path" -ForegroundColor Green
        return "Backup saved: $path"
    }
    Write-Host "[SKIP] No display registry slot available to back up on this machine." -ForegroundColor Yellow
    return "No display registry slot found."
}

# --- v3 compatibility aliases (kept so old scripts/READMEs keep working) ---
function Get-AmdGpuDiagnostics      { param($Hw) Get-GpuDiagnostics -Hw $Hw }
function Backup-AmdDisplayRegistry  { Backup-GpuDisplayRegistry }
function Show-AmdGpuDiagnostics     { Show-GpuDiagnostics }
function Invoke-AmdBackupMenu       { Invoke-GpuBackupMenu }
