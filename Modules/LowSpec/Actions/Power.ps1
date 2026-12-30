# Modules/LowSpec/Actions/Power.ps1 - vendor-neutral power plan action
# Uses powercfg.exe (works on every Windows PC). The engine snapshots the active
# scheme GUID before switching so [U] Undo can put the old plan back.

function Get-LowSpecActivePowerSchemeGuid {
    try {
        $out = (& powercfg.exe /getactivescheme 2>$null | Out-String)
        if ($out -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
            return $Matches[1].ToLower()
        }
    } catch {}
    return $null
}

function Get-LowSpecPowerSchemeName {
    param([string]$Guid)
    if (-not $Guid) { return 'Unknown' }
    try {
        $out = (& powercfg.exe /list 2>$null | Out-String)
        foreach ($line in ($out -split "`r?`n")) {
            if ($line -match [regex]::Escape($Guid)) {
                if ($line -match '\(([^()]+)\)\s*\*?\s*$') { return $Matches[1] }
            }
        }
    } catch {}
    return $Guid
}

function Get-LowSpecHighPerformanceGuid {
    $canonical = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    try {
        $list = (& powercfg.exe /list 2>$null | Out-String)
        if ($list -match [regex]::Escape($canonical)) { return $canonical }
        foreach ($line in ($list -split "`r?`n")) {
            if ($line -match '(?i)high performance') {
                if ($line -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
                    return $Matches[1].ToLower()
                }
            }
        }
        # High Performance plan is hidden on some modern standby / laptop builds:
        # duplicate the canonical template so we get a real plan GUID back.
        $dup = (& powercfg.exe -duplicatescheme $canonical 2>$null | Out-String)
        if ($dup -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
            return $Matches[1].ToLower()
        }
    } catch {}
    return $null
}

function Get-LowSpecUltimatePerformanceGuid {
    param([switch]$CreateIfMissing)
    $canonical = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    try {
        $list = (& powercfg.exe /list 2>$null | Out-String)
        if ($list -match [regex]::Escape($canonical)) { return $canonical }
        foreach ($line in ($list -split "`r?`n")) {
            if ($line -match '(?i)ultimate performance') {
                if ($line -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
                    return $Matches[1].ToLower()
                }
            }
        }
        if ($CreateIfMissing) {
            # Ultimate Performance is hidden by default. Duplicate Microsoft's
            # template only on apply, never during preview / dry-run.
            $dup = (& powercfg.exe -duplicatescheme $canonical 2>$null | Out-String)
            if ($dup -match '([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})') {
                return $Matches[1].ToLower()
            }
        }
    } catch {}
    return $null
}

function Invoke-LowSpecPowerApply {
    param([string]$Profile = 'high')
    if ($Profile -eq 'ultimate') {
        $target = Get-LowSpecUltimatePerformanceGuid -CreateIfMissing
        if (-not $target) {
            return @{ Ok = $false; Message = 'Could not find or create the Ultimate Performance power plan.' }
        }
    } else {
        $target = Get-LowSpecHighPerformanceGuid
        if (-not $target) {
            return @{ Ok = $false; Message = 'Could not find or create the High Performance power plan.' }
        }
    }
    $out = (& powercfg.exe /setactive $target 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
        return @{ Ok = $false; Message = "powercfg /setactive failed: $out" }
    }
    return @{ Ok = $true; TargetGuid = $target; TargetName = (Get-LowSpecPowerSchemeName -Guid $target) }
}

function Restore-LowSpecPower {
    param([string]$PreviousGuid)
    if (-not $PreviousGuid) { return $false }
    try {
        & powercfg.exe /setactive $PreviousGuid 2>&1 | Out-Null
        return ($LASTEXITCODE -eq 0)
    } catch { return $false }
}
