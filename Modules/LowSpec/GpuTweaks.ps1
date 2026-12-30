# Modules/LowSpec/GpuTweaks.ps1 - config-driven GPU / Performance Tweaks
#
# Reads Config\LowSpec\gpu-tweaks.json, filters entries by detected GPU vendor
# and the current Low-Spec tier, and turns them into LowSpec engine actions.
# Applying reuses the same snapshot / apply / undo path as Low-Spec Mode.
# Nothing here writes AMD UMD, NVIDIA driver, or Intel driver registry keys.

if (-not $script:GpuTweaksRoot) {
    $script:GpuTweaksRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$script:GpuTweaksConfigPath = Join-Path $script:GpuTweaksRoot 'Config\LowSpec\gpu-tweaks.json'

function ConvertTo-GpuTweakRegKind {
    param([string]$Type)
    $t = ([string]$Type).Trim().ToUpperInvariant()
    switch ($t) {
        'DWORD'        { return 'DWord' }
        'REG_DWORD'    { return 'DWord' }
        'QWORD'        { return 'QWord' }
        'REG_QWORD'    { return 'QWord' }
        'EXPANDSTRING' { return 'ExpandString' }
        'REG_EXPAND_SZ'{ return 'ExpandString' }
        'MULTISTRING'  { return 'MultiString' }
        'REG_MULTI_SZ' { return 'MultiString' }
        'BINARY'       { return 'Binary' }
        'REG_BINARY'   { return 'Binary' }
        'STRING'       { return 'String' }
        'REG_SZ'       { return 'String' }
        default        { return 'String' }
    }
}

function Get-GpuTweaksConfig {
    $path = $script:GpuTweaksConfigPath
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    try {
        $raw = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    } catch {
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "GpuTweaks: failed to parse gpu-tweaks.json: $($_.Exception.Message)" }
        return @()
    }
    if ($null -eq $raw) { return @() }
    $list = @()
    if ($raw -is [System.Array]) {
        $list = @($raw)
    } else {
        $prop = $raw.PSObject.Properties['tweaks']
        if ($prop -and $null -ne $prop.Value) { $list = @($prop.Value) }
        else {
            $alt = $raw.PSObject.Properties['entries']
            if ($alt -and $null -ne $alt.Value) { $list = @($alt.Value) }
        }
    }
    return @($list | Where-Object { $_ -and $_.id })
}

function Get-GpuTweakDetectedVendors {
    param($Hw = $script:RigKitHw)
    $vendors = New-Object System.Collections.Generic.List[string]
    if (-not $Hw) { return @() }
    $add = {
        param($v)
        $s = [string]$v
        if ([string]::IsNullOrWhiteSpace($s)) { return }
        if ($s -in @('UNKNOWN', 'GENERIC', 'OTHER')) { return }
        foreach ($existing in $vendors) { if ($existing -ieq $s) { return } }
        $vendors.Add($s)
    }
    & $add $Hw.GpuVendor
    foreach ($a in @($Hw.Adapters)) { & $add $a.Vendor }
    foreach ($s in @($Hw.Slots)) { & $add $s.Vendor }
    return @($vendors.ToArray())
}

function Test-GpuTweakVendorMatch {
    param($Entry, [string[]]$DetectedVendors = @())
    if (-not $Entry) { return $false }
    $allowed = @()
    if ($Entry.vendor -is [System.Array]) { $allowed = @($Entry.vendor) }
    elseif ($null -ne $Entry.vendor) { $allowed = @([string]$Entry.vendor) }
    if ($allowed.Count -eq 0) { return $true }
    foreach ($v in $allowed) {
        $s = ([string]$v).Trim()
        if (-not $s -or $s -ieq 'All' -or $s -ieq 'Any' -or $s -eq '*') { return $true }
        foreach ($d in @($DetectedVendors)) {
            if ([string]$d -ieq $s) { return $true }
        }
    }
    return $false
}

function Test-GpuTweakTierMatch {
    param($Entry, $Tier)
    if (-not $Entry) { return $false }
    $min = 1
    if ($null -ne $Entry.tierMin) {
        try { $min = [int]$Entry.tierMin } catch { $min = 1 }
    }
    if ($min -le 1) { return $true }
    if (-not $Tier) { return $false }
    $order = 0
    try { $order = [int]$Tier.order } catch { $order = 0 }
    return ($order -ge $min)
}

function ConvertTo-GpuTweakAction {
    param($Entry)
    if (-not $Entry -or -not $Entry.id) { return $null }

    $actionRef = [string]$Entry.actionRef
    $action = @{}
    if ($actionRef) {
        $catalog = Get-LowSpecActionCatalog
        if ($catalog.Contains($actionRef)) {
            $resolved = $catalog[$actionRef]
            foreach ($k in $resolved.Keys) { $action[$k] = $resolved[$k] }
        } elseif (Get-Command Write-Log -ErrorAction SilentlyContinue) {
            Write-Log "GpuTweaks: unknown actionRef '$actionRef' for '$($Entry.id)'"
        }
    }

    $action.Id = [string]$Entry.id
    $action.ActionRef = $actionRef
    $action.GpuTweak = $true
    if ($Entry.category) { $action.Module = [string]$Entry.category }
    elseif (-not $action.Module) { $action.Module = 'GPU' }
    if ($Entry.label) { $action.Label = [string]$Entry.label }
    elseif (-not $action.Label) { $action.Label = [string]$Entry.id }
    if ($Entry.description) { $action.Effect = [string]$Entry.description }
    elseif (-not $action.Effect) { $action.Effect = '' }
    if ($Entry.risk) { $action.Risk = [string]$Entry.risk }
    elseif (-not $action.Risk) { $action.Risk = 'low' }
    $action.RequiresAdmin = [bool]$Entry.requiresAdmin
    if ($null -ne $Entry.reversible) { $action.Reversible = [bool]$Entry.reversible }
    elseif ($null -eq $action.Reversible) { $action.Reversible = $true }
    try { $action.TierMin = if ($null -ne $Entry.tierMin) { [int]$Entry.tierMin } else { 1 } } catch { $action.TierMin = 1 }
    $action.Vendor = [string]$Entry.vendor
    $action.Category = [string]$Entry.category
    $action.ConfigId = [string]$Entry.id
    if ($Entry.warning) { $action.Warning = [string]$Entry.warning }
    if ($Entry.defaultNo -eq $true) { $action.Mode = 'ask' }
    if ($Entry.confirm -and ([string]$Entry.confirm -ieq 'ask')) { $action.Mode = 'ask' }

    if (-not $action.Kind) {
        if ([string]$Entry.actionType -ieq 'powerplan') {
            $action.Kind = 'power'
            if (-not $action.PowerProfile) {
                $action.PowerProfile = if ($Entry.valueData) { [string]$Entry.valueData } else { 'ultimate' }
            }
        } else {
            $action.Kind = 'registry'
        }
    }

    if (-not $action.Ops -and $action.Kind -notin @('power', 'clean')) {
        $ops = @()
        if ($Entry.ops -and @($Entry.ops).Count -gt 0) {
            foreach ($o in @($Entry.ops)) {
                if (-not $o.registryPath -or -not $o.valueName) { continue }
                $ops += @{
                    Path  = [string]$o.registryPath
                    Name  = [string]$o.valueName
                    Kind  = ConvertTo-GpuTweakRegKind -Type ([string]$o.valueType)
                    Value = $o.valueData
                }
            }
        } elseif ($Entry.registryPath -and $Entry.valueName) {
            $ops += @{
                Path  = [string]$Entry.registryPath
                Name  = [string]$Entry.valueName
                Kind  = ConvertTo-GpuTweakRegKind -Type ([string]$Entry.valueType)
                Value = $Entry.valueData
            }
        }
        $action.Ops = @($ops)
    }
    return $action
}

function Get-GpuPerfTweaks {
    param($Hw = $script:RigKitHw, $Tier = $null)
    if ($null -eq $Tier) { $Tier = Get-LowSpecRecommendedTier -Hw $Hw }
    $detected = @(Get-GpuTweakDetectedVendors -Hw $Hw)
    $result = @()
    foreach ($entry in @(Get-GpuTweaksConfig)) {
        if (-not (Test-GpuTweakVendorMatch -Entry $entry -DetectedVendors $detected)) { continue }
        if (-not (Test-GpuTweakTierMatch -Entry $entry -Tier $Tier)) { continue }
        $action = ConvertTo-GpuTweakAction -Entry $entry
        if ($action -and $action.Id) { $result += $action }
    }
    return @($result)
}

function Get-GpuPerfTweakSuggestionLine {
    param($Tier = $null, $Hw = $script:RigKitHw)
    $list = @(Get-GpuPerfTweaks -Hw $Hw -Tier $Tier)
    if ($list.Count -eq 0) { return 'none for this tier' }
    $labels = @($list | ForEach-Object { [string]$_.Label })
    $text = $labels -join ', '
    if ($text.Length -gt 72) { $text = $text.Substring(0, 69) + '...' }
    return "$($list.Count) matching: $text"
}

function Show-LowSpecGpuTweakSuggestions {
    param($Tier = $null, $Hw = $script:RigKitHw)
    $list = @(Get-GpuPerfTweaks -Hw $Hw -Tier $Tier)
    if ($list.Count -eq 0) { return }
    Write-Host ''
    Write-Host "  ${pur}:: SUGGESTED GPU / PERFORMANCE TWEAKS (NOT AUTO-APPLIED) ::$rst"
    Write-Host "  ${gry}Matched to your GPU vendor + tier. Review and apply separately with [G] or GPU Tweaks -> [P].$rst"
    foreach ($t in $list) {
        $desc = [string]$t.Effect
        if ($desc.Length -gt 64) { $desc = $desc.Substring(0, 61) + '...' }
        $adminTag = if ($t.RequiresAdmin) { 'admin' } else { 'user' }
        Write-Host ("  ${cyn}[ ]$rst {0,-33} ${gry}[$adminTag] $desc$rst" -f ([string]$t.Label))
    }
    Write-Host "  ${gry}These are NOT part of the Low-Spec apply plan. Nothing above was changed.$rst"
}

function Get-GpuPerfTweakPlan {
    param([array]$Tweaks, $Hw = $script:RigKitHw)
    $plan = @()
    foreach ($t in @($Tweaks)) {
        if (-not $t) { continue }
        $elig = Get-LowSpecActionEligibility -Action $t -Hw $Hw
        $state = $elig.State
        $reason = $elig.Reason
        if ($state -ne 'SKIP' -and $t.Mode -eq 'ask') {
            $state = 'ASK'
            if (-not $reason) { $reason = 'asks before apply' }
        }
        $plan += @{ Action = $t; State = $state; Reason = $reason }
    }
    return @($plan)
}

function Format-GpuTweakShortText {
    param([string]$Text, [int]$MaxLength = 58)
    $s = ([string]$Text -replace '\s+', ' ').Trim()
    if ($s.Length -gt $MaxLength) { $s = $s.Substring(0, [Math]::Max(0, $MaxLength - 3)) + '...' }
    return $s
}

function Show-GpuPerfTweaksMenu {
    param($Hw = $script:RigKitHw)
    $selected = @{}
    while ($true) {
        $tier = Get-LowSpecRecommendedTier -Hw $Hw
        $tweaks = @(Get-GpuPerfTweaks -Hw $Hw -Tier $tier)
        foreach ($t in $tweaks) {
            if (-not $selected.ContainsKey($t.Id)) { $selected[$t.Id] = $true }
        }
        $selCount = 0
        foreach ($t in $tweaks) { if ($selected[$t.Id]) { $selCount++ } }
        $gpuLabel = if ($Hw -and $Hw.GpuName) { [string]$Hw.GpuName } else { [string]$gpuName }
        $tierLabel = if ($tier) { [string]$tier.label } else { 'n/a' }

        $header = {
            Show-GpuTweaksBanner
            Write-Host "  ${slv}GPU:$rst ${wht}$gpuLabel$rst $vendorTag ${gry}[$slotLabel]$rst   ${slv}Low-Spec tier:$rst ${yel}$tierLabel$rst"
            Write-Host "  ${gry}Config: Config\LowSpec\gpu-tweaks.json | Windows-level only, never vendor driver keys | Selected: $selCount/$($tweaks.Count)$rst"
            Write-Host "  ${gry}Toggle a row with Enter. [P] preview is read-only. [A] always previews, asks YES, then snapshots to Backups\.$rst"
            Write-Host ''
        }

        $items = @()
        $i = 1
        foreach ($t in $tweaks) {
            $on = [bool]$selected[$t.Id]
            $tag = if ($on) { '[ON] ' } else { '[OFF]' }
            $col = if (-not $on) { $gry } elseif ([string]$t.Risk -eq 'medium') { $yel } else { $grn }
            $risk = if ($t.Risk) { "[$($t.Risk)] " } else { '' }
            $desc = Format-GpuTweakShortText -Text "$risk$($t.Effect)" -MaxLength 58
            $items += @{ Key = "$i"; Label = "$tag $($t.Label)"; Color = $col; Desc = $desc }
            $i++
        }
        if ($tweaks.Count -eq 0) {
            $items += @{ Key = '0'; Label = '(No matching tweaks for this GPU / tier)'; Color = $gry; Desc = 'Edit Config\LowSpec\gpu-tweaks.json or check Low-Spec tier' }
        }
        $items += @{ Key = 'P'; Label = 'Preview Selected (Dry Run)'; Color = $cyn; Desc = 'Show current -> target values, read-only' }
        $items += @{ Key = 'A'; Label = 'Apply Selected...'; Color = $grn; Desc = 'Preview, confirm YES, snapshot to Backups\ then apply' }
        $items += @{ Key = 'U'; Label = 'Undo Last Apply'; Color = $yel; Desc = 'Restore registry + power plan from latest LowSpec backup' }
        $items += @{ Key = 'B'; Label = 'Back to GPU Tweaks'; Color = $gry; Desc = 'Return without applying' }

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'gpuperf'
        if ($opt -eq 'BACK' -or $opt -eq 'B') { return }

        if ($opt -eq 'U') {
            $r = Invoke-LowSpecUndoLastApply
            Write-Host ''
            if ($r.None) {
                Write-Host "  ${yel}[NONE]$rst $($r.Message)"
            } else {
                Write-Host "  ${cyn}:: UNDO LAST APPLY ::$rst"
                Write-Host "  ${slv}Restoring:${rst} $($r.FileName)"
                if ($r.Ok) {
                    Write-Host "  ${grn}[RESTORED]$rst $($r.Restored) registry value(s) restored, $($r.Removed) added value(s) removed."
                    if ($null -ne $r.PowerRestored) {
                        Write-Host "  ${grn}[RESTORED]$rst Power plan: $(if ($r.PowerRestored) { 'back to previous plan' } else { 'could not restore previous plan' })"
                    }
                } else {
                    Write-Host "  ${yel}[PARTIAL]$rst $($r.Message) $($r.Errors -join '; ')"
                }
            }
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq 'P' -or $opt -eq 'A') {
            $chosen = @($tweaks | Where-Object { $selected[$_.Id] })
            if ($chosen.Count -eq 0) {
                Write-Host ''
                Write-Host "  ${yel}[NONE SELECTED]$rst Toggle at least one tweak row first."
                Read-Host "  Press Enter to continue"
                continue
            }
            $plan = Get-GpuPerfTweakPlan -Tweaks $chosen -Hw $Hw
            $synthTier = @{ id = 'gpu-tweaks'; order = 0; label = 'GPU / Performance Tweaks' }
            Clear-Host
            Show-GpuTweaksBanner
            Write-Host "  ${cyn}:: GPU / PERFORMANCE TWEAKS - $(if ($opt -eq 'P') { 'DRY RUN PREVIEW' } else { 'APPLY PREVIEW' }) ::$rst"
            Show-LowSpecPreview -Tier $synthTier -Plan $plan
            Show-LowSpecDiff -Tier $synthTier -Plan $plan
            if ($opt -eq 'P') {
                Write-Host "  ${gry}Dry run only. Nothing was written.$rst"
                Read-Host "  Press Enter to continue"
            } else {
                $ans = (Read-Host "  Type YES to apply selected tweaks, N to cancel").Trim().ToUpper()
                if ($ans -eq 'YES' -or $ans -eq 'Y') {
                    $null = Invoke-LowSpecApply -Tier $synthTier -Plan $plan
                    Read-Host "  Press Enter to continue"
                } else {
                    Write-Host "  ${gry}Cancelled. Nothing was changed.$rst"
                    Start-Sleep -Milliseconds 800
                }
            }
            continue
        }

        $idx = 0
        if ([int]::TryParse([string]$opt, [ref]$idx) -and $idx -ge 1 -and $idx -le $tweaks.Count) {
            $id = $tweaks[$idx - 1].Id
            $selected[$id] = -not [bool]$selected[$id]
        }
    }
}
