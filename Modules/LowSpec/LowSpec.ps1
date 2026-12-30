# Modules/LowSpec/LowSpec.ps1 - vendor-neutral Low-Spec Mode engine
#
# Reads tier presets from Config\LowSpec\tier-*.json, matches the current PC
# (RAM, CPU cores, disk type, Windows build, GPU vendor) against each tier and
# action condition, previews the plan, snapshots previous values into
# Backups\LowSpec_<timestamp>.json and applies reversible Windows-level tweaks.
# Nothing here writes to AMD / NVIDIA / Intel GPU driver keys.

$script:LowSpecRoot      = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:LowSpecConfigDir = Join-Path $script:LowSpecRoot 'Config\LowSpec'

# ------------------------------------------------------------------------------
# CATALOG + TIER LOADING
# ------------------------------------------------------------------------------
function Get-LowSpecActionCatalog {
    $order = @('power.high_performance','power.ultimate_performance','gaming.gamedvr_off','gaming.gamemode_on','gaming.hags_on','gaming.fso_off','visuals.reduce','background.apps_off','storage.clean')
    $builtins = @(
        @{ Id = 'power.high_performance'; Module = 'Power'; Label = 'High Performance power plan'; Effect = 'Less stutter, steadier clocks (uses more power)'; Risk = 'low'; Kind = 'power'; PowerProfile = 'high' }
        @{ Id = 'power.ultimate_performance'; Module = 'Power'; Label = 'Ultimate Performance power plan'; Effect = 'Maximum performance; hidden Windows plan is created/enabled (uses more power)'; Risk = 'low'; Kind = 'power'; PowerProfile = 'ultimate' }
        @{ Id = 'storage.clean'; Module = 'Storage'; Label = 'Temp + shader cache clean'; Effect = 'Frees disk space; shader cache rebuilds on next launch'; Risk = 'low'; Kind = 'clean'; Reversible = $false }
    )
    $candidates = New-Object System.Collections.Generic.List[object]
    foreach ($fn in @('Get-LowSpecGamingActions','Get-LowSpecVisualsActions','Get-LowSpecBackgroundActions')) {
        if (Get-Command $fn -ErrorAction SilentlyContinue) {
            foreach ($a in @(& $fn)) { $candidates.Add($a) }
        }
    }
    foreach ($b in $builtins) { $candidates.Add($b) }

    $map = [ordered]@{}
    foreach ($id in $order) {
        foreach ($c in $candidates) {
            if ($c.Id -eq $id) { $map[$id] = $c; break }
        }
    }
    return $map
}

function Get-LowSpecTiers {
    $tiers = @()
    $dir = $script:LowSpecConfigDir
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter 'tier-*.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $t = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
            if ($t -and $t.id) { $tiers += $t }
        } catch {
            if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "LowSpec: failed to parse $($f.Name): $($_.Exception.Message)" }
        }
    }
    return @($tiers | Sort-Object { [int]$_.order })
}

# ------------------------------------------------------------------------------
# HARDWARE MATCHING + SMART SCORING
# ------------------------------------------------------------------------------
# The smart score is data-driven: point bands live in Config\LowSpec\scoring.json
# and each tier declares its minScore in Config\LowSpec\tier-*.json. Hardware
# values always come from Core\Detect.ps1 (nothing about a specific PC is
# hardcoded here). The score is normalized to 0-100.

function Get-LowSpecProp {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name) -and $null -ne $Object[$Name]) { return $Object[$Name] }
        return $Default
    }
    $p = $Object.PSObject.Properties[$Name]
    if ($p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

function Format-LowSpecSignedPoint {
    param([int]$Points)
    if ($Points -ge 0) { return "+$Points" }
    return "$Points"
}

function Get-LowSpecScoringConfig {
    $path = Join-Path $script:LowSpecConfigDir 'scoring.json'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        return (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json)
    } catch {
        if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "LowSpec: failed to parse scoring.json: $($_.Exception.Message)" }
        return $null
    }
}

function Get-LowSpecBandPoints {
    param($Bands, [double]$Value, [string]$LimitName = 'max')
    $list = @($Bands)
    if ($list.Count -eq 0) { return 0 }
    foreach ($b in $list) {
        $lim = Get-LowSpecProp -Object $b -Name $LimitName -Default $null
        if ($null -ne $lim -and $Value -le [double]$lim) {
            return [int](Get-LowSpecProp -Object $b -Name 'points' -Default 0)
        }
    }
    return [int](Get-LowSpecProp -Object $list[$list.Count - 1] -Name 'points' -Default 0)
}

function Get-LowSpecBandMax {
    param($Bands)
    $max = 0
    foreach ($b in @($Bands)) {
        $p = [int](Get-LowSpecProp -Object $b -Name 'points' -Default 0)
        if ($p -gt $max) { $max = $p }
    }
    return $max
}

function Get-LowSpecMapPoints {
    param($MapObject, [string]$Key)
    if (-not $MapObject) { return 0 }
    if ([string]::IsNullOrWhiteSpace($Key)) { $Key = 'Unknown' }
    foreach ($p in $MapObject.PSObject.Properties) {
        if ($p.Name -ieq $Key) { return [int]$p.Value }
    }
    foreach ($p in $MapObject.PSObject.Properties) {
        if ($p.Name -ieq 'Unknown') { return [int]$p.Value }
    }
    return 0
}

function Get-LowSpecHardwareScore {
    param($Hw = $script:RigKitHw)
    $res = @{
        Available = $false
        Score = 0
        Raw = 0
        MaxRaw = 0
        Breakdown = @()
        Reasons = @()
        RamPoints = 0
        CoresPoints = 0
        DiskPoints = 0
        GpuPoints = 0
        GpuKind = 'Unknown'
        VramMB = 0
        GpuName = ''
    }
    if (-not $Hw) { return $res }
    $cfg = Get-LowSpecScoringConfig
    if (-not $cfg) { return $res }
    $cats = Get-LowSpecProp -Object $cfg -Name 'categories' -Default $null
    if (-not $cats) { return $res }

    $ramCfg  = Get-LowSpecProp -Object $cats -Name 'ram' -Default $null
    $coreCfg = Get-LowSpecProp -Object $cats -Name 'cores' -Default $null
    $diskCfg = Get-LowSpecProp -Object $cats -Name 'disk' -Default $null
    $gpuCfg  = Get-LowSpecProp -Object $cats -Name 'gpu' -Default $null

    # RAM
    $ramPoints = 0
    $ramDetail = 'unknown'
    if ($ramCfg) {
        $ramVal = [double](Get-LowSpecProp -Object $Hw -Name 'RamGB' -Default 0)
        if ($ramVal -gt 0) {
            $ramPoints = Get-LowSpecBandPoints -Bands (Get-LowSpecProp -Object $ramCfg -Name 'bands') -Value $ramVal
            $ramDetail = "$ramVal GB"
        }
    }

    # CPU cores
    $corePoints = 0
    $coreDetail = 'unknown'
    if ($coreCfg) {
        $coresVal = [double](Get-LowSpecProp -Object $Hw -Name 'CpuCores' -Default 0)
        if ($coresVal -gt 0) {
            $corePoints = Get-LowSpecBandPoints -Bands (Get-LowSpecProp -Object $coreCfg -Name 'bands') -Value $coresVal
            $coreDetail = "$([int]$coresVal) cores"
        }
    }

    # System disk
    $diskDetail = [string](Get-LowSpecProp -Object $Hw -Name 'DiskType' -Default 'Unknown')
    if ([string]::IsNullOrWhiteSpace($diskDetail)) { $diskDetail = 'Unknown' }
    $diskPoints = 0
    if ($diskCfg) {
        $diskPoints = Get-LowSpecMapPoints -MapObject (Get-LowSpecProp -Object $diskCfg -Name 'points') -Key $diskDetail
    }

    # GPU: prefer the strongest adapter (discrete beats integrated on hybrids).
    $gpuKind = [string](Get-LowSpecProp -Object $Hw -Name 'BestGpuKind' -Default (Get-LowSpecProp -Object $Hw -Name 'GpuKind' -Default 'Unknown'))
    if ([string]::IsNullOrWhiteSpace($gpuKind)) { $gpuKind = 'Unknown' }
    $vram = [int](Get-LowSpecProp -Object $Hw -Name 'BestGpuVramMB' -Default (Get-LowSpecProp -Object $Hw -Name 'GpuVramMB' -Default 0))
    $gpuName = [string](Get-LowSpecProp -Object $Hw -Name 'BestGpuName' -Default (Get-LowSpecProp -Object $Hw -Name 'GpuName' -Default 'Unknown GPU'))
    $gpuPoints = 0
    if ($gpuCfg) {
        if ($gpuKind -eq 'Discrete') {
            $gpuPoints = Get-LowSpecBandPoints -Bands (Get-LowSpecProp -Object $gpuCfg -Name 'discreteBands') -Value ([double]$vram) -LimitName 'maxVramMB'
        } elseif ($gpuKind -eq 'Integrated') {
            $gpuPoints = [int](Get-LowSpecProp -Object $gpuCfg -Name 'integratedPoints' -Default 0)
        } else {
            $gpuPoints = [int](Get-LowSpecProp -Object $gpuCfg -Name 'unknownPoints' -Default 0)
        }
    }
    $gpuDetail = "$gpuName [$gpuKind"
    if ($vram -gt 0) { $gpuDetail += ", $vram MB" }
    $gpuDetail += ']'

    # Maximum possible raw points (used to normalize to 0-100).
    $maxRaw = 0
    if ($ramCfg)  { $maxRaw += Get-LowSpecBandMax -Bands (Get-LowSpecProp -Object $ramCfg -Name 'bands') }
    if ($coreCfg) { $maxRaw += Get-LowSpecBandMax -Bands (Get-LowSpecProp -Object $coreCfg -Name 'bands') }
    if ($diskCfg) {
        $diskMax = 0
        $dp = Get-LowSpecProp -Object $diskCfg -Name 'points' -Default $null
        if ($dp) {
            foreach ($p in $dp.PSObject.Properties) {
                $v = [int]$p.Value
                if ($v -gt $diskMax) { $diskMax = $v }
            }
        }
        $maxRaw += $diskMax
    }
    if ($gpuCfg) {
        $gpuMax = Get-LowSpecBandMax -Bands (Get-LowSpecProp -Object $gpuCfg -Name 'discreteBands')
        $gi = [int](Get-LowSpecProp -Object $gpuCfg -Name 'integratedPoints' -Default 0)
        $gu = [int](Get-LowSpecProp -Object $gpuCfg -Name 'unknownPoints' -Default 0)
        if ($gi -gt $gpuMax) { $gpuMax = $gi }
        if ($gu -gt $gpuMax) { $gpuMax = $gu }
        $maxRaw += $gpuMax
    }

    $raw = $ramPoints + $corePoints + $diskPoints + $gpuPoints
    $pct = 0
    if ($maxRaw -gt 0) { $pct = [int][math]::Round(($raw / $maxRaw) * 100) }
    if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }

    $res.Available = ($maxRaw -gt 0)
    $res.Raw = $raw
    $res.MaxRaw = $maxRaw
    $res.Score = $pct
    $res.RamPoints = $ramPoints
    $res.CoresPoints = $corePoints
    $res.DiskPoints = $diskPoints
    $res.GpuPoints = $gpuPoints
    $res.GpuKind = $gpuKind
    $res.VramMB = $vram
    $res.GpuName = $gpuName
    $res.Breakdown = @(
        @{ Category = 'ram';   Label = 'RAM';  Detail = $ramDetail;  Points = $ramPoints },
        @{ Category = 'cores'; Label = 'CPU';  Detail = $coreDetail; Points = $corePoints },
        @{ Category = 'disk';  Label = 'Disk'; Detail = $diskDetail; Points = $diskPoints },
        @{ Category = 'gpu';   Label = 'GPU';  Detail = $gpuDetail;  Points = $gpuPoints }
    )
    $res.Reasons = @(
        "RAM $ramDetail ($(Format-LowSpecSignedPoint $ramPoints))",
        "CPU $coreDetail ($(Format-LowSpecSignedPoint $corePoints))",
        "Disk $diskDetail ($(Format-LowSpecSignedPoint $diskPoints))",
        "GPU $gpuDetail ($(Format-LowSpecSignedPoint $gpuPoints))"
    )
    return $res
}

function Get-LowSpecScoreBreakdownShort {
    param($Hw = $script:RigKitHw)
    $hs = Get-LowSpecHardwareScore -Hw $Hw
    return "RAM $(Format-LowSpecSignedPoint $hs.RamPoints), CPU $(Format-LowSpecSignedPoint $hs.CoresPoints), Disk $(Format-LowSpecSignedPoint $hs.DiskPoints), GPU $(Format-LowSpecSignedPoint $hs.GpuPoints)"
}

function Get-LowSpecTierMinScore {
    param($Tier)
    $v = Get-LowSpecProp -Object $Tier -Name 'minScore' -Default $null
    if ($null -eq $v) { return $null }
    return [int]$v
}

function Test-LowSpecTierMatch {
    # Legacy any-match rules (kept as fallback when scoring.json is missing or
    # tiers do not declare minScore yet).
    param($Tier, $Hw)
    $w = $Tier.when
    if (-not $w) { return $true }
    $keys = @($w.PSObject.Properties | ForEach-Object { $_.Name })
    if ($keys.Count -eq 0) { return $true }
    # ANY matching condition selects this tier. Tiers are checked lowest -> highest.
    if ($keys -contains 'maxRamGB') {
        if ($Hw.RamGB -gt 0 -and [double]$Hw.RamGB -le [double]$w.maxRamGB) { return $true }
    }
    if ($keys -contains 'maxCores') {
        if ($Hw.CpuCores -gt 0 -and [int]$Hw.CpuCores -le [int]$w.maxCores) { return $true }
    }
    if ($keys -contains 'disk') {
        foreach ($d in @($w.disk)) { if ([string]$Hw.DiskType -ieq [string]$d) { return $true } }
    }
    return $false
}

function Get-LowSpecRecommendedTier {
    param($Hw = $script:RigKitHw)
    $tiers = @(Get-LowSpecTiers)
    if ($tiers.Count -eq 0) { return $null }
    if (-not $Hw) { return $tiers[$tiers.Count - 1] }

    $useScore = $false
    foreach ($t in $tiers) { if ($null -ne (Get-LowSpecTierMinScore -Tier $t)) { $useScore = $true; break } }
    if ($useScore) {
        $hs = Get-LowSpecHardwareScore -Hw $Hw
        if ($hs.Available) {
            $chosen = $tiers[0]
            foreach ($t in $tiers) {
                $min = Get-LowSpecTierMinScore -Tier $t
                if ($null -eq $min) { $min = 0 }
                if ($hs.Score -ge [int]$min) { $chosen = $t }
            }
            return $chosen
        }
    }
    foreach ($t in $tiers) {
        if (Test-LowSpecTierMatch -Tier $t -Hw $Hw) { return $t }
    }
    return $tiers[$tiers.Count - 1]
}

function Get-LowSpecActionEligibility {
    param($Action, $Hw = $script:RigKitHw)
    $needs = $Action.Needs
    $reason = ''
    $skip = $false
    if ($needs -and $Hw) {
        if ($null -ne $needs.MinRamGB -and $Hw.RamGB -gt 0 -and [double]$Hw.RamGB -lt [double]$needs.MinRamGB) {
            $skip = $true; $reason = "needs $($needs.MinRamGB)+ GB RAM"
        }
        if (-not $skip -and $null -ne $needs.MinCores -and $Hw.CpuCores -gt 0 -and [int]$Hw.CpuCores -lt [int]$needs.MinCores) {
            $skip = $true; $reason = "needs $($needs.MinCores)+ CPU cores"
        }
        if (-not $skip -and $null -ne $needs.MinBuild -and $Hw.OsBuild -gt 0 -and [int]$Hw.OsBuild -lt [int]$needs.MinBuild) {
            $skip = $true; $reason = "needs Windows build $($needs.MinBuild)+ (this PC: $($Hw.OsBuild))"
        }
        if (-not $skip -and $needs.GpuVendors) {
            $allowed = @($needs.GpuVendors)
            if ($allowed.Count -gt 0 -and ($allowed -notcontains [string]$Hw.GpuVendor)) {
                $skip = $true; $reason = "GPU vendor $($Hw.GpuVendor) not supported by this action"
            }
        }
    }
    if ($skip) { return @{ State = 'SKIP'; Reason = $reason } }
    if ($Action.Mode -eq 'ask') { return @{ State = 'ASK'; Reason = 'asks before apply' } }
    return @{ State = 'ON'; Reason = '' }
}

function Get-LowSpecPlan {
    param($Tier, $Hw = $script:RigKitHw, [hashtable]$CustomStates = $null)
    $catalog = Get-LowSpecActionCatalog
    $plan = @()
    if (-not $Tier) { return @() }
    foreach ($id in @($Tier.actions)) {
        if (-not $catalog.Contains($id)) { continue }
        $action = $catalog[$id]
        $elig = Get-LowSpecActionEligibility -Action $action -Hw $Hw
        $state = $elig.State
        $reason = $elig.Reason
        if ($CustomStates -and $CustomStates.ContainsKey($id) -and $state -ne 'SKIP') {
            if ($CustomStates[$id] -eq 'off') { $state = 'OFF'; $reason = 'turned off in custom' }
        }
        $plan += @{ Action = $action; State = $state; Reason = $reason }
    }
    return @($plan)
}

function Get-LowSpecPlanCounts {
    param([array]$Plan)
    $on   = @($Plan | Where-Object { $_.State -eq 'ON' }).Count
    $ask  = @($Plan | Where-Object { $_.State -eq 'ASK' }).Count
    $skip = @($Plan | Where-Object { $_.State -eq 'SKIP' }).Count
    $off  = @($Plan | Where-Object { $_.State -eq 'OFF' }).Count
    return @{ On = $on; Ask = $ask; Skip = $skip; Off = $off; Total = $Plan.Count; WillRun = ($on + $ask) }
}

# ------------------------------------------------------------------------------
# REGISTRY HELPERS (snapshot / apply / restore)
# ------------------------------------------------------------------------------
function Get-LowSpecRegSnapshot {
    param([hashtable]$Op)
    $snap = @{ Path = $Op.Path; Name = $Op.Name; Existed = $false; Kind = ''; Value = $null }
    try {
        if (Test-Path -LiteralPath $Op.Path) {
            $key = Get-Item -LiteralPath $Op.Path -ErrorAction Stop
            if (@($key.GetValueNames()) -contains $Op.Name) {
                $snap.Existed = $true
                $snap.Kind = $key.GetValueKind($Op.Name).ToString()
                $snap.Value = $key.GetValue($Op.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            }
        }
    } catch {}
    return $snap
}

function Get-LowSpecRegValueText {
    param([hashtable]$Op)
    $s = Get-LowSpecRegSnapshot -Op $Op
    if (-not $s.Existed) { return '(not set)' }
    return [string]$s.Value
}

function Set-LowSpecRegValue {
    param([string]$Path, [string]$Name, [string]$Kind, $Value)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    switch ($Kind) {
        'DWord'        { New-ItemProperty -LiteralPath $Path -Name $Name -Value ([int]$Value) -PropertyType DWord -Force | Out-Null }
        'QWord'        { New-ItemProperty -LiteralPath $Path -Name $Name -Value ([int64]$Value) -PropertyType QWord -Force | Out-Null }
        'ExpandString' { New-ItemProperty -LiteralPath $Path -Name $Name -Value ([string]$Value) -PropertyType ExpandString -Force | Out-Null }
        'MultiString'  {
            $items = @()
            if ($Value -is [System.Array]) { $items = @($Value | ForEach-Object { [string]$_ }) }
            elseif ($null -ne $Value) { $items = @([string]$Value) }
            New-ItemProperty -LiteralPath $Path -Name $Name -Value ([string[]]$items) -PropertyType MultiString -Force | Out-Null
        }
        'Binary'       {
            $bytes = @()
            if ($Value -is [byte[]]) { $bytes = $Value }
            elseif ($Value -is [System.Array]) { $bytes = [byte[]]$Value }
            elseif ($null -ne $Value) {
                $hex = @(([string]$Value) -split '\s*,\s*' | ForEach-Object { [Convert]::ToByte($_, 16) })
                $bytes = [byte[]]$hex
            }
            New-ItemProperty -LiteralPath $Path -Name $Name -Value ([byte[]]$bytes) -PropertyType Binary -Force | Out-Null
        }
        default        { New-ItemProperty -LiteralPath $Path -Name $Name -Value ([string]$Value) -PropertyType String -Force | Out-Null }
    }
}

# ------------------------------------------------------------------------------
# SAFETY WARNINGS
# ------------------------------------------------------------------------------
function Get-LowSpecPlanWarnings {
    param($Tier, [array]$Plan, $Hw = $script:RigKitHw)
    $warn = @()
    if (-not $Plan) { return @() }
    $active = @($Plan | Where-Object { $_.State -eq 'ON' -or $_.State -eq 'ASK' })
    $ids = @($active | ForEach-Object { $_.Action.Id })
    $isAggressive = ($Tier -and (([string]$Tier.id -eq 'aggressive') -or ([int]$Tier.order -eq 1)))

    if ($isAggressive) {
        $warn += "Tier 1 - Aggressive is meant for weak PCs. On a strong PC it is overkill: UI looks plainer, background apps stop notifying, and High Performance uses more power and heat."
    } else {
        if ($ids -contains 'power.high_performance') {
            if ($Hw -and $Hw.IsLaptop) { $warn += "High Performance power plan drains laptop battery faster and makes the laptop warmer." }
            else { $warn += "High Performance power plan uses more power and produces more heat." }
        }
        if ($ids -contains 'visuals.reduce') {
            $warn += "Visuals off removes transparency and animations. The UI looks plainer; reversible from the backup."
        }
        if ($ids -contains 'background.apps_off') {
            $warn += "Background apps off stops Store/UWP apps from running and notifying while in the background. Reversible from the backup."
        }
    }
    if ($ids -contains 'power.ultimate_performance') {
        $warn += "Ultimate Performance is a high-power plan: it can increase heat and drain laptop battery faster. RIGKIT creates the hidden Windows plan only when you apply."
    }
    if ($ids -contains 'gaming.hags_on') {
        $warn += "HAGS is MEDIUM risk: it writes HKLM GraphicsDrivers\HwSchMode and needs a reboot. On old or unsupported drivers it can cause stutter, crashes or a black screen. You will be asked again during apply; default is No."
    }
    if ($ids -contains 'storage.clean') {
        $warn += "Temp + shader cache clean is NOT reversible. Deleted temp/cache files are gone for good; shader cache rebuilds on the next game launch."
    }
    return @($warn)
}

function Show-LowSpecWarnings {
    param($Tier, [array]$Plan, $Hw = $script:RigKitHw)
    $warnings = @(Get-LowSpecPlanWarnings -Tier $Tier -Plan $Plan -Hw $Hw)
    if ($warnings.Count -eq 0) { return }
    Write-Host ''
    Write-Host "  ${yel}:: WARNINGS - READ BEFORE APPLYING ::$rst"
    foreach ($w in $warnings) {
        $words = @($w -split '\s+')
        $first = $true
        $line = ''
        foreach ($word in $words) {
            $candidate = if ($line) { "$line $word" } else { $word }
            if ($candidate.Length -gt 98 -and $line) {
                if ($first) { Write-Host "  ${yel}[WARN]$rst ${wht}$line$rst"; $first = $false }
                else { Write-Host "         ${wht}$line$rst" }
                $line = $word
            } else {
                $line = $candidate
            }
        }
        if ($line) {
            if ($first) { Write-Host "  ${yel}[WARN]$rst ${wht}$line$rst" }
            else { Write-Host "         ${wht}$line$rst" }
        }
    }
    Write-Host "  ${gry}[U] Undo restores registry + power plan. Deleted temp/cache files cannot be restored.$rst"
}

# ------------------------------------------------------------------------------
# PREVIEW / DIFF RENDERING
# ------------------------------------------------------------------------------
function Write-LowSpecPlanLine {
    param($Entry)
    $a = $Entry.Action
    $tag = switch ($Entry.State) {
        'ON'    { "${grn}[ON]  $rst" }
        'ASK'   { "${yel}[ASK] $rst" }
        'OFF'   { "${gry}[OFF] $rst" }
        default { "${gry}[SKIP]$rst" }
    }
    Write-Host ("  $tag  {0,-10} {1,-30} {2}" -f $a.Module, $a.Label, "${gry}$($a.Effect)$rst")
    if ($Entry.State -eq 'SKIP' -and $Entry.Reason) { Write-Host "          ${gry}-> skipped: $($Entry.Reason)$rst" }
    if ($Entry.State -eq 'ASK'  -and $Entry.Reason) { Write-Host "          ${gry}-> $($Entry.Reason)$rst" }
}

function Show-LowSpecPreview {
    param($Tier, [array]$Plan)
    $c = Get-LowSpecPlanCounts -Plan $Plan
    Write-Host ''
    Write-Host "  ${cyn}:: PREVIEW: $($Tier.label.ToUpper()) - $($c.WillRun) of $($c.Total) actions will run, $($c.Skip) skipped, $($c.Off) off ::$rst"
    Write-Host "  ${gry}Windows-level tweaks only. No AMD LodAdj or UMD registry keys here.$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    foreach ($e in $Plan) { Write-LowSpecPlanLine -Entry $e }
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Show-LowSpecWarnings -Tier $Tier -Plan $Plan
    if (Get-Command Show-LowSpecGpuTweakSuggestions -ErrorAction SilentlyContinue) {
        if ([string]$Tier.id -ne 'gpu-tweaks') {
            Show-LowSpecGpuTweakSuggestions -Tier $Tier -Hw $script:RigKitHw
        }
    }
}

function Show-LowSpecDiff {
    param($Tier, [array]$Plan)
    Write-Host ''
    Write-Host "  ${cyn}:: REGISTRY DIFF PREVIEW ($($Tier.label)) ::$rst"
    Write-Host "  ${gry}Current value -> target value (read-only, nothing is written here)$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    foreach ($e in $Plan) {
        $a = $e.Action
        $tag = switch ($e.State) {
            'ON'    { "${grn}[ON]  $rst" }
            'ASK'   { "${yel}[ASK] $rst" }
            'OFF'   { "${gry}[OFF] $rst" }
            default { "${gry}[SKIP]$rst" }
        }
        Write-Host "  $tag $($a.Label)"
        if ($e.State -eq 'SKIP') { Write-Host "        ${gry}skipped: $($e.Reason)$rst"; continue }
        if ($e.State -eq 'OFF') { continue }
        if ($a.Kind -eq 'power') {
            $cur = Get-LowSpecPowerSchemeName -Guid (Get-LowSpecActivePowerSchemeGuid)
            if ([string]$a.PowerProfile -eq 'ultimate') {
                $tgt = Get-LowSpecUltimatePerformanceGuid
                $tgtName = if ($tgt) { Get-LowSpecPowerSchemeName -Guid $tgt } else { 'Ultimate Performance (hidden; created on apply)' }
            } else {
                $tgt = Get-LowSpecHighPerformanceGuid
                $tgtName = if ($tgt) { Get-LowSpecPowerSchemeName -Guid $tgt } else { '(not available)' }
            }
            Write-Host "        ${slv}Active plan${rst} : ${wht}$cur$rst ${gry}->${rst} ${yel}$tgtName$rst"
        } elseif ($a.Kind -eq 'clean') {
            Write-Host "        ${slv}Would clean${rst} : ${wht}$(Get-LowSpecCleanPreview)$rst"
        } elseif ($a.Ops) {
            foreach ($op in @($a.Ops)) {
                $cur = Get-LowSpecRegValueText -Op $op
                $short = ($op.Path -replace '^HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\', 'HKCU:\...\')
                Write-Host ("        ${slv}{0}\{1}${rst} : ${wht}{2}${rst} ${gry}->${rst} ${yel}{3}${rst}" -f $short, $op.Name, $cur, $op.Value)
            }
        }
    }
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
}

# ------------------------------------------------------------------------------
# APPLY + UNDO
# ------------------------------------------------------------------------------
function Get-LowSpecVaultDir {
    if ($VaultDir) { return $VaultDir }
    return (Join-Path $script:LowSpecRoot 'Backups')
}

function Invoke-LowSpecApply {
    param($Tier, [array]$Plan)
    if (-not $Plan -or $Plan.Count -eq 0) { Write-Host "  ${yel}Nothing to apply.$rst"; return $null }

    $selected = @()
    foreach ($e in $Plan) {
        if ($e.State -eq 'ON') { $selected += $e }
        elseif ($e.State -eq 'ASK') {
            if ($e.Action.Id -eq 'gaming.hags_on' -or $e.Action.ActionRef -eq 'gaming.hags_on') {
                Write-Host ''
                Write-Host "  ${yel}!! HAGS WARNING - MEDIUM RISK !!$rst"
                Write-Host "  ${wht}$($e.Action.Label)$rst"
                Write-Host "  ${gry}Changes HKLM GraphicsDrivers\HwSchMode. A reboot is required to take effect.$rst"
                Write-Host "  ${gry}On old / unsupported GPU drivers it can cause stutter, crashes or a black screen.$rst"
                Write-Host "  ${gry}Default answer is No. Only type Y if you accept the risk and can reboot.$rst"
                $ans = (Read-Host "  Enable HAGS? [y/N]").Trim().ToUpper()
                if ($ans -eq 'Y' -or $ans -eq 'YES') { $e.State = 'ON'; $selected += $e }
                else { Write-Host "  ${gry}HAGS skipped (default No).$rst" }
            } else {
                $ans = (Read-Host "  Include '$($e.Action.Label)'? [Y/N]").Trim().ToUpper()
                if ($ans -eq 'Y' -or $ans -eq 'YES') { $e.State = 'ON'; $selected += $e }
            }
        }
    }
    if ($selected.Count -eq 0) {
        Write-Host ''
        Write-Host "  ${yel}[CANCELLED]$rst No action selected. Nothing was changed."
        return $null
    }

    $vault = Get-LowSpecVaultDir
    if (-not (Test-Path -LiteralPath $vault)) { New-Item -ItemType Directory -Path $vault -Force | Out-Null }

    # 1) Snapshot every value we are about to touch BEFORE changing anything.
    $backup = [ordered]@{
        kind           = 'LowSpecBackup'
        version        = 1
        timestamp      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        tierId         = $Tier.id
        tierLabel      = $Tier.label
        power          = $null
        registry       = @()
        actionsApplied = @()
    }
    $regSnaps = @()
    foreach ($e in $selected) {
        $a = $e.Action
        if ($a.Kind -eq 'power') {
            $guid = Get-LowSpecActivePowerSchemeGuid
            if ($guid) { $backup.power = @{ PreviousGuid = $guid; PreviousName = (Get-LowSpecPowerSchemeName -Guid $guid) } }
        }
        if ($a.Ops) {
            foreach ($op in @($a.Ops)) { $regSnaps += (Get-LowSpecRegSnapshot -Op $op) }
        }
    }
    $backup.registry = @($regSnaps)

    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backupPath = Join-Path $vault "LowSpec_$stamp.json"
    try {
        $backup | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $backupPath -Encoding UTF8
    } catch {
        Write-Host "  ${red}[ABORTED]$rst Could not write backup file: $($_.Exception.Message)"
        return $null
    }

    # 2) Apply each selected action.
    Write-Host ''
    Write-Host "  ${cyn}:: APPLYING $($Tier.label.ToUpper()) ::$rst"
    $applied = @()
    foreach ($e in $selected) {
        $a = $e.Action
        $ok = $true
        if ($a.Kind -eq 'power') {
            $powerProfile = if ($a.PowerProfile) { [string]$a.PowerProfile } else { 'high' }
            $r = Invoke-LowSpecPowerApply -Profile $powerProfile
            $ok = [bool]$r.Ok
            if (-not $ok) { Write-Host "  ${red}[FAIL]$rst $($a.Label): $($r.Message)" }
        } elseif ($a.Kind -eq 'clean') {
            $freed = Invoke-LowSpecStorageApply
            Write-Host "  ${grn}[OK]  $rst $($a.Label) (${freed} MB freed)"
            $applied += $a.Id
            continue
        } elseif ($a.Ops) {
            foreach ($op in @($a.Ops)) {
                try { Set-LowSpecRegValue -Path $op.Path -Name $op.Name -Kind $op.Kind -Value $op.Value }
                catch { $ok = $false; Write-Host "  ${red}[FAIL]$rst $($a.Label): $($_.Exception.Message)" }
            }
        }
        if ($ok) {
            Write-Host "  ${grn}[OK]  $rst $($a.Label) ${gry}-> $($a.Effect)$rst"
            $applied += $a.Id
        }
    }

    $backup.actionsApplied = @($applied)
    try { $backup | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $backupPath -Encoding UTF8 } catch {}

    Write-Host ''
    Write-Host "  ${grn}[DONE]$rst $($applied.Count) action(s) applied."
    Write-Host "  ${gry}Undo point saved: $backupPath$rst"
    Write-Host "  ${gry}Some settings need a restart / sign-out to fully take effect.$rst"
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "LowSpec applied tier $($Tier.id): $($applied -join ', ') | backup $(Split-Path -Leaf $backupPath)" }
    return $backupPath
}

function Get-LowSpecBackups {
    $vault = Get-LowSpecVaultDir
    if (-not (Test-Path -LiteralPath $vault)) { return @() }
    return @(Get-ChildItem -LiteralPath $vault -Filter 'LowSpec_*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
}

function Invoke-LowSpecUndoLastApply {
    $all = @(Get-LowSpecBackups)
    if ($all.Count -eq 0) {
        return @{ Ok = $false; None = $true; Message = 'No LowSpec backup found in Backups\ yet. Apply a tier or GPU tweak first.'; Restored = 0; Removed = 0; Errors = @(); PowerRestored = $null; FileName = '' }
    }
    $target = $all[0]
    $r = Restore-LowSpecBackup -Path $target.FullName
    $r.FileName = $target.Name
    return $r
}

function Restore-LowSpecBackup {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @{ Ok = $false; Message = 'Backup file not found.'; Restored = 0; Removed = 0; Errors = @(); PowerRestored = $null } }
    try {
        $b = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    } catch {
        return @{ Ok = $false; Message = "Invalid backup JSON: $($_.Exception.Message)"; Restored = 0; Removed = 0; Errors = @(); PowerRestored = $null }
    }
    if ($b.kind -ne 'LowSpecBackup') {
        return @{ Ok = $false; Message = 'Not a LowSpec backup file.'; Restored = 0; Removed = 0; Errors = @(); PowerRestored = $null }
    }
    $restored = 0; $removed = 0; $errors = @()
    foreach ($entry in @($b.registry)) {
        if (-not $entry -or -not $entry.Path -or -not $entry.Name) { continue }
        try {
            if ($entry.Existed) {
                $kind = if ($entry.Kind) { [string]$entry.Kind } else { 'String' }
                Set-LowSpecRegValue -Path ([string]$entry.Path) -Name ([string]$entry.Name) -Kind $kind -Value $entry.Value
                $restored++
            } else {
                if (Test-Path -LiteralPath ([string]$entry.Path)) { Remove-ItemProperty -LiteralPath ([string]$entry.Path) -Name ([string]$entry.Name) -ErrorAction SilentlyContinue }
                $removed++
            }
        } catch { $errors += "$($entry.Name): $($_.Exception.Message)" }
    }
    $powerOk = $null
    if ($b.power -and $b.power.PreviousGuid) { $powerOk = Restore-LowSpecPower -PreviousGuid ([string]$b.power.PreviousGuid) }
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "LowSpec undo from $(Split-Path -Leaf $Path): restored=$restored removed=$removed powerRestored=$powerOk" }
    return @{ Ok = ($errors.Count -eq 0); Restored = $restored; Removed = $removed; Errors = $errors; PowerRestored = $powerOk; Message = '' }
}

# ------------------------------------------------------------------------------
# MENUS
# ------------------------------------------------------------------------------
function Show-LowSpecCustomMenu {
    param($Tier, $Hw = $script:RigKitHw)
    $catalog = Get-LowSpecActionCatalog
    $ids = @($Tier.actions | Where-Object { $catalog.Contains($_) })
    $states = @{}
    foreach ($e in (Get-LowSpecPlan -Tier $Tier -Hw $Hw)) {
        $states[$e.Action.Id] = if ($e.State -eq 'OFF' -or $e.State -eq 'SKIP') { 'off' } else { 'on' }
    }
    while ($true) {
        $planPreview = Get-LowSpecPlan -Tier $Tier -Hw $Hw -CustomStates $states
        $header = {
            Show-LowSpecBanner
            Write-Host "  ${cyn}:: CUSTOMIZE: $($Tier.label) ::$rst   ${gry}Pick a row to toggle ON/OFF, then [A] Apply$rst"
            Write-Host ''
        }
        $items = @()
        $i = 1
        foreach ($id in $ids) {
            $entry = $planPreview | Where-Object { $_.Action.Id -eq $id } | Select-Object -First 1
            if (-not $entry) { continue }
            $a = $entry.Action
            $stateTxt = switch ($entry.State) { 'SKIP' { '[N/A] ' } 'OFF' { '[OFF] ' } 'ASK' { '[ASK] ' } default { '[ON]  ' } }
            $col = switch ($entry.State) { 'SKIP' { $gry } 'OFF' { $gry } 'ASK' { $yel } default { $grn } }
            $desc = if ($entry.State -eq 'SKIP') { "Not eligible: $($entry.Reason)" } else { $a.Effect }
            $items += @{ Key = "$i"; Label = "$stateTxt$($a.Module) - $($a.Label)"; Color = $col; Desc = $desc }
            $i++
        }
        $items += @{ Key = 'A'; Label = 'Apply Custom Selection'; Color = $grn; Desc = 'Preview then apply actions marked ON/ASK' }
        $items += @{ Key = 'B'; Label = 'Back'; Color = $gry; Desc = 'Return to Low-Spec menu without applying' }

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'lowspec-custom'
        if ($opt -eq 'BACK' -or $opt -eq 'B') { return $null }
        if ($opt -eq 'A') { return @{ Tier = $Tier; Plan = $planPreview } }
        $idx = 0
        if ([int]::TryParse([string]$opt, [ref]$idx) -and $idx -ge 1 -and $idx -le $ids.Count) {
            $id = $ids[$idx - 1]
            $elig = Get-LowSpecActionEligibility -Action $catalog[$id] -Hw $Hw
            if ($elig.State -eq 'SKIP') { continue }
            $states[$id] = if ($states[$id] -eq 'on') { 'off' } else { 'on' }
        }
    }
}

function Write-LowSpecGuideRow {
    param([string[]]$Cells, [int[]]$Widths, [string[]]$CellColors = $null)
    $sb = '  '
    for ($i = 0; $i -lt $Cells.Count; $i++) {
        $t = [string]$Cells[$i]
        if ($t.Length -gt $Widths[$i]) { $t = $t.Substring(0, $Widths[$i]) }
        $t = $t.PadRight($Widths[$i])
        $col = ''
        if ($CellColors -and $i -lt $CellColors.Count -and $CellColors[$i]) { $col = [string]$CellColors[$i] }
        if ($col) { $sb += "${col}$t$rst" } else { $sb += $t }
        if ($i -lt $Cells.Count - 1) { $sb += ' | ' }
    }
    Write-Host $sb
}

function Write-LowSpecGuideRule {
    param([int[]]$Widths)
    $parts = @()
    foreach ($w in $Widths) { $parts += ('-' * $w) }
    Write-Host ("  ${gry}" + ($parts -join '-+-') + $rst)
}

function Show-LowSpecGuide {
    Clear-Host
    Show-LowSpecBanner
    Write-Host "  ${cyn}:: LOW-SPEC MODE - BEGINNER GUIDE ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

    $hw = $script:RigKitHw
    $rec = Get-LowSpecRecommendedTier -Hw $hw
    $recLabel = if ($rec) { $rec.label } else { 'n/a' }
    $hs = Get-LowSpecHardwareScore -Hw $hw
    if ($hw) {
        $gpuKindTxt = if ($hs.GpuKind) { $hs.GpuKind } else { 'Unknown' }
        $gpuVramTxt = if ($hs.VramMB -gt 0) { ", $($hs.VramMB) MB" } else { '' }
        Write-Host "  ${slv}This PC:$rst ${wht}$($hw.CpuCores) cores$rst, ${wht}$($hw.RamGB) GB RAM$rst, ${wht}$($hw.DiskType)$rst, ${wht}$gpuKindTxt GPU$gpuVramTxt$rst"
        Write-Host "  ${slv}Score:$rst ${yel}$($hs.Score)/100$rst ${gry}($(Get-LowSpecScoreBreakdownShort -Hw $hw)) -> recommended:${rst} ${yel}$recLabel$rst"
        Write-Host ''
    }

    Write-Host "  ${wht}What is Low-Spec Mode?$rst"
    Write-Host "  ${gry}Simple Windows-level switches (power plan, Game DVR, animations, caches) bundled in$rst"
    Write-Host "  ${gry}one menu with a preview and one-click undo. It works on any GPU vendor.$rst"
    Write-Host "  ${gry}Nothing is hardcoded: RigKit detects RAM, CPU cores, disk type, GPU kind$rst"
    Write-Host "  ${gry}(Integrated / Discrete) and VRAM, scores them 0-100 using Config\LowSpec\scoring.json,$rst"
    Write-Host "  ${gry}then picks the best-fit tier. Each tier file holds its minScore and action list.$rst"
    Write-Host "  ${gry}A tier = a preset of actions. ON means included, off means left at Windows default.$rst"
    Write-Host "  ${gry}Every included action still checks your PC first, so some may show [SKIP].$rst"
    Write-Host ''
    Write-Host "  ${wht}What it does NOT do$rst"
    Write-Host "  ${gry}It never touches LodAdj, AMD UMD keys, or NVIDIA / Intel driver settings.$rst"
    Write-Host ''
    Write-Host "  ${wht}TIER COMPARISON TABLE$rst  ${gry}(ON = included, ASK = asks first, off = left at default)$rst"
    $mw = @(16, 3, 3, 3, 3, 48)
    Write-LowSpecGuideRule -Widths $mw
    Write-LowSpecGuideRow -Cells @('Action','T1','T2','T3','T4','Why / who benefits') -Widths $mw -CellColors @($cyn,$cyn,$cyn,$cyn,$cyn,$cyn)
    Write-LowSpecGuideRule -Widths $mw
    $rows = @(
        @('High Perf plan', 'ON', 'ON', 'ON', 'off', 'Less stutter; strong PCs do not need it'),
        @('Game DVR off',   'ON', 'ON', 'ON', 'ON',  'Stops background recording on every tier'),
        @('Game Mode on',   'ON', 'ON', 'ON', 'ON',  'Gives the running game priority on every tier'),
        @('HAGS',           'ASK','off','off','off', 'Lower latency; only weak PCs, needs reboot'),
        @('Visuals off',    'ON', 'ON', 'ON', 'off', 'Lighter UI on weak PCs; strong PCs keep fancy UI'),
        @('Background apps','ON', 'ON', 'off','off', 'Saves RAM on low-RAM PCs; keeps app alerts'),
        @('Cache clean',    'ON', 'ON', 'ON', 'ON',  'Frees disk space on every tier')
    )
    foreach ($r in $rows) {
        $cols = @($wht)
        for ($i = 1; $i -le 4; $i++) {
            $cols += $(if ($r[$i] -eq 'ON') { $grn } elseif ($r[$i] -eq 'ASK') { $yel } else { $gry })
        }
        $cols += $gry
        Write-LowSpecGuideRow -Cells $r -Widths $mw -CellColors $cols
    }
    Write-LowSpecGuideRule -Widths $mw
    Write-Host "  ${gry}A tier only decides WHICH actions are included. Eligibility still depends on your PC.$rst"
    Write-Host ''
    Read-Host "  Press Enter for the tier details (ON/OFF, why, pros and cons)"

    # --- Tier details, page 1 ---
    Clear-Host
    Show-LowSpecBanner
    Write-Host "  ${cyn}:: TIER DETAILS - WHAT IS ON / OFF AND WHY ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Host ''
    Write-Host "  ${cyn}TIER 1 - AGGRESSIVE$rst  ${gry}score 0-19: weakest PCs (low RAM, HDD, or old/weak CPU)$rst"
    Write-Host "  ${grn}ON $rst : High Perf plan, Game DVR off, Game Mode on, HAGS (asks first),"
    Write-Host "       Visuals off, Background apps off, Temp + shader cache clean"
    Write-Host "  ${gry}OFF$rst : none - every action is included for maximum savings"
    Write-Host "  ${gry}WHY$rst : Squeeze the most speed and free RAM/disk out of weak hardware."
    Write-Host "  ${grn}PRO$rst : Best chance to reduce lag and stutter; frees RAM and disk space."
    Write-Host "  ${yel}CON$rst : Plainer UI, Store apps stop running in background, HAGS needs"
    Write-Host "        a reboot and may misbehave on old drivers, cache clean rebuilds itself."
    Write-Host ''
    Write-Host "  ${cyn}TIER 2 - LOW$rst  ${gry}score 20-37: budget PC / laptop, modest RAM/CPU or iGPU$rst"
    Write-Host "  ${grn}ON $rst : High Perf plan, Game DVR off, Game Mode on, Visuals off,"
    Write-Host "       Background apps off, Temp + shader cache clean"
    Write-Host "  ${gry}OFF$rst : HAGS (left at Windows default to avoid reboot/driver risk)"
    Write-Host "  ${gry}WHY$rst : Save RAM and smooth out games and the UI on modest hardware."
    Write-Host "  ${grn}PRO$rst : Good RAM savings, lighter UI, safe for most laptops and iGPUs."
    Write-Host "  ${yel}CON$rst : Plainer UI, background apps stop notifying, power plan uses"
    Write-Host "        more battery on laptops."
    Write-Host ''
    Read-Host "  Press Enter for Tier 3 and Tier 4"

    # --- Tier details, page 2 ---
    Clear-Host
    Show-LowSpecBanner
    Write-Host "  ${cyn}:: TIER DETAILS - WHAT IS ON / OFF AND WHY ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Host ''
    Write-Host "  ${cyn}TIER 3 - BALANCED$rst  ${gry}score 38-57: mid-range PC, decent CPU/RAM or entry/mid GPU$rst"
    Write-Host "  ${grn}ON $rst : High Perf plan, Game DVR off, Game Mode on, Visuals off,"
    Write-Host "       Temp + shader cache clean"
    Write-Host "  ${gry}OFF$rst : HAGS (Windows default), Background apps (kept ON so apps and"
    Write-Host "       notifications still work normally)"
    Write-Host "  ${gry}WHY$rst : Balance performance and daily usability on average hardware."
    Write-Host "  ${grn}PRO$rst : Less stutter and UI lag without losing background apps/alerts."
    Write-Host "  ${yel}CON$rst : Less pretty UI, slightly more power use, background apps still"
    Write-Host "        use some RAM."
    Write-Host ''
    Write-Host "  ${cyn}TIER 4 - FULL$rst  ${gry}score 58-100: strong PC with big RAM, many cores or dedicated GPU$rst"
    Write-Host "  ${grn}ON $rst : Game DVR off, Game Mode on, Temp + shader cache clean"
    Write-Host "  ${gry}OFF$rst : Power plan (keep default/Balanced), HAGS (default), Visuals"
    Write-Host "       (keep transparency + animations), Background apps (keep running)"
    Write-Host "  ${gry}WHY$rst : 'Full' means a full-power PC, so only light gaming tweaks are needed."
    Write-Host "  ${grn}PRO$rst : Keeps nice visuals, battery-friendly power plan, all apps work."
    Write-Host "  ${yel}CON$rst : Smallest performance gain; background apps may still use some RAM."
    Write-Host ''
    Read-Host "  Press Enter for the action reference table"

    # --- Action reference table ---
    Clear-Host
    Show-LowSpecBanner
    Write-Host "  ${cyn}:: ACTION REFERENCE - PURPOSE, BENEFIT AND WATCH-OUT ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    $aw = @(15, 28, 28, 30)
    Write-LowSpecGuideRule -Widths $aw
    Write-LowSpecGuideRow -Cells @('Action','What it does','Benefit','Watch out') -Widths $aw -CellColors @($cyn,$cyn,$cyn,$cyn)
    Write-LowSpecGuideRule -Widths $aw
    $arows = @(
        @('Power plan',      'Sets High Performance plan', 'Less stutter, steady clocks', 'More power use / battery drain'),
        @('Game DVR off',    'Stops background recording', 'Frees CPU/GPU, no recording', 'No Win+Alt+R capture overlay'),
        @('Game Mode on',    'Prioritizes the active game', 'Fewer interruptions in-game', 'Effect is small in some games'),
        @('HAGS',            'GPU hardware scheduling',     'Lower latency on new GPUs',    'Needs Win10 2004+, reboot'),
        @('Visuals off',     'Transparency + anim off',     'Lighter, snappier UI',         'UI looks plainer, no fades'),
        @('Background apps', 'Stops UWP background apps',   'Saves RAM, fewer tasks',       "Store apps won't run/notify"),
        @('Cache clean',     'Deletes temp + shader cache', 'Frees disk space',             'Not reversible; rebuilds cache')
    )
    foreach ($r in $arows) {
        Write-LowSpecGuideRow -Cells $r -Widths $aw -CellColors @($wht, '', $grn, $yel)
    }
    Write-LowSpecGuideRule -Widths $aw
    Write-Host "  ${gry}HAGS = Hardware-Accelerated GPU Scheduling. MEDIUM RISK: needs reboot, may cause$rst"
    Write-Host "  ${gry}stutter/crash on old drivers, so it asks again during apply and defaults to No.$rst"
    Write-Host "  ${gry}How to use safely: pick a tier or [A] -> read the preview -> type YES. [V] previews first.$rst"
    Write-Host "  ${gry}Every apply saves Backups\LowSpec_<date>.json. Press [U] to restore. Only cache clean$rst"
    Write-Host "  ${gry}is not reversible (the cache simply rebuilds by itself when needed).$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Read-Host "  Press Enter to go back to the Low-Spec menu"
}

function Show-LowSpecMenu {
    while ($true) {
        $hw = $script:RigKitHw
        $tiers = @(Get-LowSpecTiers)
        $rec = Get-LowSpecRecommendedTier -Hw $hw
        $hs = Get-LowSpecHardwareScore -Hw $hw
        $diskTxt  = if ($hw -and $hw.DiskType) { $hw.DiskType } else { 'Unknown' }
        $ramTxt   = if ($hw -and $hw.RamGB) { "$($hw.RamGB) GB" } else { 'n/a' }
        $coresTxt = if ($hw -and $hw.CpuCores) { "$($hw.CpuCores) cores" } else { 'n/a' }
        $recLabel = if ($rec) { $rec.label } else { 'n/a' }
        $gpuKindTxt = if ($hs -and $hs.GpuKind) { $hs.GpuKind } else { 'Unknown' }
        if ($hs -and $hs.VramMB -gt 0) { $gpuKindTxt += ", $($hs.VramMB) MB" }
        $scoreLine = "Score $($hs.Score)/100: $(Get-LowSpecScoreBreakdownShort -Hw $hw)"
        $backups  = @(Get-LowSpecBackups)
        $lastApply = if ($backups.Count -gt 0) { $backups[0].Name } else { 'none yet' }
        $tweakLine = 'none for this tier'
        $tweakCount = 0
        if (Get-Command Get-GpuPerfTweakSuggestionLine -ErrorAction SilentlyContinue) {
            $matchedTweaks = @(Get-GpuPerfTweaks -Hw $hw -Tier $rec)
            $tweakCount = $matchedTweaks.Count
            $tweakLine = Get-GpuPerfTweakSuggestionLine -Tier $rec -Hw $hw
        }

        $header = {
            Show-LowSpecBanner
            Write-Host "  ${slv}CPU:$rst ${wht}$($hw.CpuName)$rst ${gry}($coresTxt)$rst   ${slv}RAM:$rst ${wht}$ramTxt$rst   ${slv}Disk:$rst ${wht}$diskTxt$rst"
            Write-Host "  ${slv}GPU:$rst ${wht}$gpuName$rst $vendorTag ${gry}[$gpuKindTxt]$rst   ${slv}Auto-detect:$rst ${yel}$recLabel$rst ${gry}($($hs.Score)/100)$rst"
            Write-Host "  ${gry}$scoreLine | Windows tweaks only, never LodAdj.$rst"
            Write-Host "  ${pur}Suggested GPU / Performance Tweaks:$rst ${gry}$tweakLine (never auto-applied)$rst"
            Write-Host "  ${gry}Pick a tier or [A], press [I] for the beginner guide, [V] to preview first, [U] to undo. Last: $lastApply$rst"
            Write-Host ''
        }

        $items = @()
        if ($rec) {
            $items += @{ Key = 'A'; Label = "Auto-Apply Recommended ($recLabel)"; Color = $grn; Desc = 'Preview then apply the best-fit profile for this PC' }
        }
        $n = 1
        foreach ($t in $tiers) {
            $isRec = ($rec -and $t.id -eq $rec.id)
            $desc = if ($isRec) { "$($t.summary)  <- recommended" } else { [string]$t.summary }
            $items += @{ Key = "$n"; Label = $t.label; Color = $(if ($isRec) { $grn } else { $cyn }); Desc = $desc }
            $n++
        }
        $items += @{ Key = 'G'; Label = 'GPU / Performance Tweaks (Config)'; Color = $pur; Desc = "Suggested matches: $tweakCount (never auto-applied; preview separately)" }
        $items += @{ Key = 'I'; Label = 'What is this? (Beginner Guide)'; Color = $cyn; Desc = 'Tier table, ON/OFF per tier, why, pros & cons, action reference' }
        $items += @{ Key = 'C'; Label = 'Custom Toggles'; Color = $pur; Desc = 'Pick which actions to turn ON or OFF' }
        $items += @{ Key = 'V'; Label = 'Preview Diff (Recommended Tier)'; Color = $cyn; Desc = 'Current -> target values, read-only' }
        $items += @{ Key = 'U'; Label = 'Undo Last Apply'; Color = $yel; Desc = "Restore registry + power plan from latest backup ($($backups.Count) saved)" }
        $items += @{ Key = 'B'; Label = 'Back to GPU Tweaks'; Color = $gry; Desc = 'Return to the GPU Tweaks menu' }

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'lowspec'
        if ($opt -eq 'BACK' -or $opt -eq 'B') { return }

        if ($opt -eq 'G') { Show-GpuPerfTweaksMenu -Hw $hw; continue }
        if ($opt -eq 'I') { Show-LowSpecGuide; continue }

        if ($opt -eq 'U') {
            $r = Invoke-LowSpecUndoLastApply
            Write-Host ''
            if ($r.None) {
                Write-Host "  ${yel}[NONE]$rst $($r.Message)"
                Read-Host "  Press Enter to continue"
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
                Read-Host "  Press Enter to continue"
            }
            continue
        }

        if ($opt -eq 'V') {
            $t = if ($rec) { $rec } elseif ($tiers.Count -gt 0) { $tiers[$tiers.Count - 1] } else { $null }
            if (-not $t) {
                Write-Host ''
                Write-Host "  ${red}No LowSpec tier configs found in Config\LowSpec.$rst"
                Read-Host "  Press Enter to continue"
                continue
            }
            $plan = Get-LowSpecPlan -Tier $t -Hw $hw
            Show-LowSpecDiff -Tier $t -Plan $plan
            Read-Host "  Press Enter to continue"
            continue
        }

        $chosenTier = $null
        $custom = $false
        if ($opt -eq 'A') { $chosenTier = $rec }
        elseif ($opt -eq 'C') { $chosenTier = $rec; $custom = $true }
        else {
            $idx = 0
            if ([int]::TryParse([string]$opt, [ref]$idx) -and $idx -ge 1 -and $idx -le $tiers.Count) { $chosenTier = $tiers[$idx - 1] }
        }
        if (-not $chosenTier) { continue }

        if ($custom) {
            $res = Show-LowSpecCustomMenu -Tier $chosenTier -Hw $hw
            if (-not $res) { continue }
            $chosenTier = $res.Tier; $plan = $res.Plan
        } else {
            $plan = Get-LowSpecPlan -Tier $chosenTier -Hw $hw
        }

        Show-LowSpecPreview -Tier $chosenTier -Plan $plan
        $ans = (Read-Host "  Type YES to apply, C to customize, N to cancel").Trim().ToUpper()
        if ($ans -eq 'C') {
            $res = Show-LowSpecCustomMenu -Tier $chosenTier -Hw $hw
            if (-not $res) { continue }
            $chosenTier = $res.Tier; $plan = $res.Plan
            Show-LowSpecPreview -Tier $chosenTier -Plan $plan
            $ans = (Read-Host "  Type YES to apply, N to cancel").Trim().ToUpper()
        }
        if ($ans -eq 'YES' -or $ans -eq 'Y') {
            $isAggressive = ($chosenTier -and (([string]$chosenTier.id -eq 'aggressive') -or ([int]$chosenTier.order -eq 1)))
            if ($isAggressive) {
                Write-Host ''
                Write-Host "  ${yel}!! EXTRA CONFIRMATION: TIER 1 - AGGRESSIVE !!$rst"
                Write-Host "  ${wht}This is the most aggressive profile and is designed for weak PCs.$rst"
                Write-Host "  ${gry}It includes HAGS (asks separately, medium risk), disables background apps,$rst"
                Write-Host "  ${gry}removes transparency/animations, and switches to High Performance power plan.$rst"
                $confirm = (Read-Host "  Type AGGRESSIVE to continue, or press Enter to cancel").Trim().ToUpper()
                if ($confirm -ne 'AGGRESSIVE') {
                    Write-Host "  ${gry}Cancelled. Nothing was changed.$rst"
                    continue
                }
            }
            $null = Invoke-LowSpecApply -Tier $chosenTier -Plan $plan
            Read-Host "  Press Enter to continue"
        }
    }
}
