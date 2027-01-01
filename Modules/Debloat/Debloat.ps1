# Modules/Debloat/Debloat.ps1 - native Debloat & Apps module
#
# Native RIGKIT Appx allowlist remover. Not a remote script wrapper.
# Config: Config\Debloat\debloat.json (exact allowlist, profiles, protected
# patterns). Safe is the default profile. Every flow is preview-first and
# requires the user to type REMOVE. The engine refuses to run without -Approved.
# Results are written to Logs\debloat.log and a manifest in Backups\Debloat_<timestamp>.json.

if (-not $script:DebloatRoot) {
    $script:DebloatRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}

function Get-DebloatConfigPath {
    return (Join-Path $script:DebloatRoot 'Config\Debloat\debloat.json')
}

function Get-DebloatLogPath {
    return (Join-Path $script:DebloatRoot 'Logs\debloat.log')
}

function Get-DebloatBackupDir {
    return (Join-Path $script:DebloatRoot 'Backups')
}

function Get-DebloatConfig {
    $path = Get-DebloatConfigPath
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Debloat config not found: $path"
    }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Could not parse debloat config: $($_.Exception.Message)"
    }
    if (-not $raw) { throw 'Debloat config is empty.' }

    if (-not $raw.profiles) { throw 'Debloat config has no profiles.' }
    $profiles = New-Object System.Collections.Generic.List[object]
    $profileIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @($raw.profiles)) {
        if (-not $p -or -not $p.id) { throw 'A debloat profile is missing its id.' }
        $profId = ([string]$p.id).Trim()
        if (-not $profileIds.Add($profId)) { throw "Duplicate debloat profile id '$profId'." }
        $plabel = if ($p.PSObject.Properties['label'] -and $p.label) { [string]$p.label } else { $profId }
        $pdesc = if ($p.PSObject.Properties['description'] -and $p.description) { [string]$p.description } else { '' }
        $profiles.Add([pscustomobject]@{ Id = $profId; Label = $plabel; Description = $pdesc })
    }
    if ($profiles.Count -eq 0) { throw 'Debloat config has no usable profiles.' }

    $defaultProfile = [string]$profiles[0].Id
    if ($raw.PSObject.Properties['defaultProfile'] -and $raw.defaultProfile) {
        $wanted = [string]$raw.defaultProfile
        $match = @($profiles | Where-Object { $_.Id -ieq $wanted })
        if ($match.Count -eq 0) { throw "defaultProfile '$wanted' is not defined in profiles." }
        $defaultProfile = [string]$match[0].Id
    }

    $removeProvDefault = $true
    if ($raw.PSObject.Properties['removeProvisionedByDefault'] -and $null -ne $raw.removeProvisionedByDefault) {
        $removeProvDefault = [bool]$raw.removeProvisionedByDefault
    }

    $patterns = New-Object System.Collections.Generic.List[string]
    if ($raw.PSObject.Properties['protectedPatterns']) {
        foreach ($pat in @($raw.protectedPatterns)) {
            $s = ([string]$pat).Trim()
            if ($s) { $patterns.Add($s) }
        }
    }
    if ($patterns.Count -eq 0) { throw 'Debloat config has no protectedPatterns.' }

    if (-not $raw.PSObject.Properties['allowlist'] -or -not $raw.allowlist) {
        throw 'Debloat config has no allowlist.'
    }
    $entries = New-Object System.Collections.Generic.List[object]
    $seenIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($a in @($raw.allowlist)) {
        if (-not $a -or -not $a.id) { throw 'An allowlist entry is missing its id.' }
        $id = ([string]$a.id).Trim()
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{1,199}$') {
            throw "Invalid allowlist package id '$id'."
        }
        if (-not $seenIds.Add($id)) { throw "Duplicate allowlist package id '$id'." }

        $entryProfiles = New-Object System.Collections.Generic.List[string]
        if ($a.PSObject.Properties['profiles']) {
            foreach ($pr in @($a.profiles)) {
                $want = ([string]$pr).Trim()
                if (-not $want) { continue }
                $pm = @($profiles | Where-Object { $_.Id -ieq $want })
                if ($pm.Count -eq 0) { throw "Allowlist entry '$id' references unknown profile '$want'." }
                if (-not ($entryProfiles -contains [string]$pm[0].Id)) { $entryProfiles.Add([string]$pm[0].Id) }
            }
        }
        if ($entryProfiles.Count -eq 0) { throw "Allowlist entry '$id' has no valid profiles." }

        $rmProv = $removeProvDefault
        if ($a.PSObject.Properties['removeProvisioned'] -and $null -ne $a.removeProvisioned) {
            $rmProv = [bool]$a.removeProvisioned
        }
        $label = if ($a.PSObject.Properties['label'] -and $a.label) { [string]$a.label } else { $id }
        $desc = if ($a.PSObject.Properties['description'] -and $a.description) { [string]$a.description } else { '' }
        $cat = if ($a.PSObject.Properties['category'] -and $a.category) { [string]$a.category } else { 'Other' }
        $entries.Add([pscustomobject]@{
            Id = $id; Label = $label; Description = $desc; Category = $cat
            Profiles = @($entryProfiles.ToArray()); RemoveProvisioned = $rmProv
        })
    }
    if ($entries.Count -eq 0) { throw 'Debloat allowlist is empty.' }

    return [pscustomobject]@{
        Version = $(if ($raw.PSObject.Properties['version']) { $raw.version } else { 1 })
        Description = $(if ($raw.PSObject.Properties['description']) { [string]$raw.description } else { '' })
        DefaultProfile = $defaultProfile
        Profiles = @($profiles.ToArray())
        ProtectedPatterns = @($patterns.ToArray())
        Allowlist = @($entries.ToArray())
        ConfigPath = $path
    }
}

function Test-DebloatProtectedName {
    param(
        [string]$Name,
        [string[]]$Patterns = $null
    )
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($null -eq $Patterns) {
        $Patterns = @((Get-DebloatConfig).ProtectedPatterns)
    }
    foreach ($pat in @($Patterns)) {
        $p = ([string]$pat).Trim()
        if (-not $p) { continue }
        if ($Name -like $p) { return $true }
    }
    return $false
}

function Test-DebloatIsAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-DebloatPackageIndex {
    $index = @{}
    $packages = @(Get-AppxPackage -ErrorAction Stop)
    foreach ($pkg in $packages) {
        if (-not $pkg) { continue }
        $id = [string]$pkg.Name
        if (-not $id) { continue }
        $key = $id.ToLowerInvariant()
        if (-not $index.ContainsKey($key)) {
            $index[$key] = New-Object System.Collections.Generic.List[object]
        }
        $fullName = ''
        if ($pkg.PSObject.Properties['PackageFullName']) { $fullName = [string]$pkg.PackageFullName }
        $family = ''
        if ($pkg.PSObject.Properties['PackageFamilyName']) { $family = [string]$pkg.PackageFamilyName }
        $ver = ''
        if ($pkg.PSObject.Properties['Version']) { $ver = [string]$pkg.Version }
        $index[$key].Add([pscustomobject]@{
            Id = $id
            PackageFullName = $fullName
            PackageFamilyName = $family
            Version = $ver
        })
    }
    return $index
}

function Get-DebloatProvisionedIndex {
    param([bool]$IsAdmin = $true)
    $index = @{}
    if (-not $IsAdmin) {
        return [pscustomobject]@{
            Available = $false
            Index = $index
            Error = 'Not running elevated; provisioned package scan skipped.'
        }
    }
    try {
        $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
        foreach ($pkg in $prov) {
            if (-not $pkg) { continue }
            $fullName = [string]$pkg.PackageName
            if (-not $fullName) { continue }
            $identity = ($fullName -split '_')[0]
            if (-not $identity) { continue }
            $key = $identity.ToLowerInvariant()
            if (-not $index.ContainsKey($key)) {
                $display = ''
                if ($pkg.PSObject.Properties['DisplayName']) { $display = [string]$pkg.DisplayName }
                $index[$key] = [pscustomobject]@{ Id = $identity; PackageName = $fullName; DisplayName = $display }
            }
        }
        return [pscustomobject]@{ Available = $true; Index = $index; Error = '' }
    } catch {
        return [pscustomobject]@{
            Available = $false
            Index = $index
            Error = $_.Exception.Message
        }
    }
}

function Write-DebloatLog {
    param([string]$Message)
    $clean = ([string]$Message -replace '[\r\n]+', ' ').Trim()
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = "[$ts] $clean"
    try {
        $logPath = Get-DebloatLogPath
        $dir = Split-Path -Parent $logPath
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
    } catch {}
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        try { Write-Log "Debloat: $clean" } catch {}
    }
}

function New-DebloatPlan {
    param([string]$Profile = '')
    $cfg = Get-DebloatConfig
    $profileId = $Profile
    if (-not $profileId) { $profileId = [string]$cfg.DefaultProfile }
    $profileMatch = @($cfg.Profiles | Where-Object { $_.Id -ieq $profileId })
    if ($profileMatch.Count -eq 0) {
        $names = @($cfg.Profiles | ForEach-Object { $_.Id }) -join ', '
        throw "Unknown debloat profile '$profileId'. Available profiles: $names."
    }
    $prof = $profileMatch[0]
    $isAdmin = Test-DebloatIsAdmin
    try {
        $pkgIndex = Get-DebloatPackageIndex
    } catch {
        throw "Could not enumerate installed Appx packages: $($_.Exception.Message)"
    }
    $provInfo = Get-DebloatProvisionedIndex -IsAdmin $isAdmin

    $planned = New-Object System.Collections.Generic.List[object]
    $notInstalled = New-Object System.Collections.Generic.List[object]
    $skippedProtected = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]

    foreach ($entry in $cfg.Allowlist) {
        if (-not (@($entry.Profiles) -contains [string]$prof.Id)) { continue }
        if (Test-DebloatProtectedName -Name $entry.Id -Patterns $cfg.ProtectedPatterns) {
            $skippedProtected.Add([pscustomobject]@{
                Id = $entry.Id; Label = $entry.Label
                Reason = 'matches a protected system pattern'
            })
            continue
        }
        $key = $entry.Id.ToLowerInvariant()
        $installed = @()
        if ($pkgIndex.ContainsKey($key)) { $installed = $pkgIndex[$key] }
        $provPresent = $false
        $provPackageName = ''
        if ($provInfo.Index.ContainsKey($key)) {
            $provPresent = $true
            $provPackageName = [string]$provInfo.Index[$key].PackageName
        }
        if ($installed.Count -eq 0 -and -not $provPresent) {
            $notInstalled.Add([pscustomobject]@{ Id = $entry.Id; Label = $entry.Label })
            continue
        }
        $provSkipped = [bool]($entry.RemoveProvisioned -and $provPresent -and -not $isAdmin)
        $removeProv = [bool]($entry.RemoveProvisioned -and $provPresent -and $isAdmin)
        $fullNames = @($installed | Where-Object { $_.PackageFullName } | ForEach-Object { [string]$_.PackageFullName })
        $planned.Add([pscustomobject]@{
            Id = $entry.Id
            Label = $entry.Label
            Description = $entry.Description
            Category = $entry.Category
            PackageFullNames = @($fullNames)
            Provisioned = $provPresent
            ProvisionedPackageName = $provPackageName
            RemoveProvisioned = $removeProv
            ProvisionedSkippedNoAdmin = $provSkipped
        })
    }

    if ($planned.Count -gt 0 -and -not $isAdmin) {
        $warnings.Add('Not running elevated: only current-user Appx packages are removable; provisioned removal is skipped.')
    }
    if ($isAdmin -and -not $provInfo.Available) {
        $warnings.Add("Provisioned package scan unavailable: $($provInfo.Error)")
    }
    foreach ($sk in $skippedProtected) {
        $warnings.Add("Blocked protected package '$($sk.Id)' even though it is in the allowlist.")
    }

    return [pscustomobject]@{
        Kind = 'DebloatPlan'
        Version = 1
        Created = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Profile = [string]$prof.Id
        ProfileLabel = [string]$prof.Label
        ProfileDescription = [string]$prof.Description
        IsAdmin = [bool]$isAdmin
        ConfigPath = [string]$cfg.ConfigPath
        Planned = @($planned.ToArray())
        NotInstalled = @($notInstalled.ToArray())
        SkippedProtected = @($skippedProtected.ToArray())
        Warnings = @($warnings.ToArray())
        ProvisionedScanAvailable = [bool]$provInfo.Available
    }
}

function Get-DebloatPlanLines {
    param($Plan)
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Plan) {
        $lines.Add('[FAIL] No plan provided.')
        return @($lines.ToArray())
    }
    $lines.Add(":: DEBLOAT PREVIEW - $(([string]$Plan.ProfileLabel).ToUpperInvariant()) PROFILE ::")
    $lines.Add("  Created : $($Plan.Created)")
    $lines.Add("  Admin   : $(if ($Plan.IsAdmin) { 'yes (provisioned removal available)' } else { 'no (current-user removal only)' })")
    $lines.Add('  Rules   : exact allowlist + protected patterns from Config\Debloat\debloat.json')
    $lines.Add("--- Planned removals ($(@($Plan.Planned).Count) app(s)) ---")
    if (@($Plan.Planned).Count -eq 0) {
        $lines.Add('[INFO] No installed allowlisted apps matched this profile.')
    } else {
        foreach ($p in @($Plan.Planned)) {
            $pkgCount = @($p.PackageFullNames).Count
            $provText = if ($p.Provisioned) {
                if ($p.RemoveProvisioned) { 'provisioned: remove' }
                elseif ($p.ProvisionedSkippedNoAdmin) { 'provisioned: skip (needs admin)' }
                else { 'provisioned: keep' }
            } else { 'provisioned: none' }
            $lines.Add("[PLAN] $($p.Id) - $($p.Label)  [$($p.Category)]")
            $lines.Add("       $($p.Description) | user packages: $pkgCount | $provText")
            if ($pkgCount -gt 0) {
                $lines.Add("       package(s): " + (@($p.PackageFullNames) -join ', '))
            }
        }
    }
    if (@($Plan.SkippedProtected).Count -gt 0) {
        $lines.Add('--- Protected skips ---')
        foreach ($sk in @($Plan.SkippedProtected)) {
            $lines.Add("[SKIP] $($sk.Id) - $($sk.Reason)")
        }
    }
    if (@($Plan.NotInstalled).Count -gt 0) {
        $lines.Add("[INFO] Not installed in this profile: $(@($Plan.NotInstalled).Count) app(s).")
    }
    if (@($Plan.Warnings).Count -gt 0) {
        $lines.Add('--- Warnings ---')
        foreach ($w in @($Plan.Warnings)) { $lines.Add("[WARN] $w") }
    }
    $totalPkgs = 0
    foreach ($p in @($Plan.Planned)) { $totalPkgs += @($p.PackageFullNames).Count }
    $lines.Add('---')
    $lines.Add("[INFO] Plan summary: $(@($Plan.Planned).Count) app(s), $totalPkgs current-user package(s) selected. Nothing has been removed yet.")
    return @($lines.ToArray())
}

function Write-DebloatLine {
    param([string]$Line)
    $t = [string]$Line
    $col = $wht
    if ($t -match '^\[(OK|PASS|REMOVED)\]') { $col = $grn }
    elseif ($t -match '^\[(PLAN|WARN|SKIP)\]') { $col = $yel }
    elseif ($t -match '^\[PROTECT\]') { $col = $red }
    elseif ($t -match '^\[ALLOW\]') { $col = $cyn }
    elseif ($t -match '^\[FAIL|ERROR\]') { $col = $red }
    elseif ($t -match '^\[INFO\]') { $col = $cyn }
    elseif ($t -match '^::') { $col = $pur }
    elseif ($t -match '^---') { $col = $gry }
    Write-Host "  $col$t$rst"
}

function Write-DebloatReport {
    param($Report)
    if ($null -eq $Report) {
        Write-Host "  ${red}[FAIL]$rst No report returned."
        return
    }
    $lines = @()
    if ($Report.PSObject.Properties['Lines']) { $lines = @($Report.Lines) }
    if ($lines.Count -gt 0) {
        $script:LastToolkitOutput = ($lines -join [Environment]::NewLine)
        foreach ($line in $lines) { Write-DebloatLine -Line ([string]$line) }
    }
    if ($Report.PSObject.Properties['Ok'] -and -not $Report.Ok) {
        $err = if ($Report.PSObject.Properties['Error']) { [string]$Report.Error } else { '' }
        if ($err) {
            try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "Debloat: $err" } } catch {}
        }
    }
}

function Invoke-DebloatApply {
    param(
        $Plan,
        [switch]$Approved
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false
        Error = ''
        Approved = [bool]$Approved
        Profile = ''
        Removed = 0
        Failed = 0
        Skipped = 0
        Results = @()
        ManifestPath = ''
        LogPath = ''
        Lines = @()
    }
    try {
        if (-not $Approved) {
            throw 'Apply refused: the explicit -Approved switch is required.'
        }
        if (-not $Plan -or -not $Plan.PSObject.Properties['Kind'] -or [string]$Plan.Kind -ne 'DebloatPlan') {
            throw 'Apply refused: a valid preview plan is required.'
        }
        $cfg = Get-DebloatConfig
        $profileId = [string]$Plan.Profile
        $profileMatch = @($cfg.Profiles | Where-Object { $_.Id -ieq $profileId })
        if ($profileMatch.Count -eq 0) {
            throw "Apply refused: unknown profile '$profileId'."
        }
        $prof = $profileMatch[0]
        $report.Profile = [string]$prof.Id

        $planned = @($Plan.Planned)
        if ($planned.Count -eq 0) {
            $report.Ok = $true
            $lines.Add(":: DEBLOAT APPLY - $(([string]$prof.Label).ToUpperInvariant()) ::")
            $lines.Add('[INFO] Nothing to remove in this plan. No manifest or log entry was created.')
            $report.Lines = @($lines.ToArray())
            return [pscustomobject]$report
        }

        $allowById = @{}
        foreach ($entry in $cfg.Allowlist) { $allowById[$entry.Id.ToLowerInvariant()] = $entry }
        $seenPlanIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($p in $planned) {
            if (-not $p -or -not $p.Id) { throw 'Apply refused: a planned entry has no id.' }
            $pkgId = [string]$p.Id
            $key = $pkgId.ToLowerInvariant()
            if (-not $seenPlanIds.Add($pkgId)) { throw "Apply refused: duplicate plan entry '$pkgId'." }
            if (-not $allowById.ContainsKey($key)) {
                throw "Apply refused: '$pkgId' is not in the debloat allowlist."
            }
            $entry = $allowById[$key]
            if (-not (@($entry.Profiles) -contains [string]$prof.Id)) {
                throw "Apply refused: '$pkgId' is not part of profile '$($prof.Id)'."
            }
            if (Test-DebloatProtectedName -Name $entry.Id -Patterns $cfg.ProtectedPatterns) {
                throw "Apply refused: '$($entry.Id)' matches a protected system pattern."
            }
        }

        $isAdmin = Test-DebloatIsAdmin
        $pkgIndex = Get-DebloatPackageIndex
        $provInfo = Get-DebloatProvisionedIndex -IsAdmin $isAdmin

        $targets = New-Object System.Collections.Generic.List[object]
        foreach ($p in $planned) {
            $entry = $allowById[([string]$p.Id).ToLowerInvariant()]
            $key = $entry.Id.ToLowerInvariant()
            $installed = @()
            if ($pkgIndex.ContainsKey($key)) { $installed = $pkgIndex[$key] }
            $fullNames = @($installed | Where-Object { $_.PackageFullName } | ForEach-Object { [string]$_.PackageFullName })
            $provPresent = $false
            $provPackageName = ''
            if ($provInfo.Index.ContainsKey($key)) {
                $provPresent = $true
                $provPackageName = [string]$provInfo.Index[$key].PackageName
            }
            $provSkipped = [bool]($entry.RemoveProvisioned -and $provPresent -and -not $isAdmin)
            $removeProv = [bool]($entry.RemoveProvisioned -and $provPresent -and $isAdmin)
            $targets.Add([pscustomobject]@{
                Id = $entry.Id
                Label = $entry.Label
                PackageFullNames = @($fullNames)
                Provisioned = $provPresent
                ProvisionedPackageName = $provPackageName
                RemoveProvisioned = $removeProv
                ProvisionedSkippedNoAdmin = $provSkipped
            })
        }

        $vault = Get-DebloatBackupDir
        if (-not (Test-Path -LiteralPath $vault)) { New-Item -ItemType Directory -Path $vault -Force | Out-Null }
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        $manifestPath = Join-Path $vault "Debloat_$stamp.json"
        $report.ManifestPath = $manifestPath
        $report.LogPath = Get-DebloatLogPath

        $manifestPlanned = @()
        foreach ($t in $targets) {
            $manifestPlanned += [ordered]@{
                id = $t.Id
                label = $t.Label
                packageFullNames = @($t.PackageFullNames)
                provisioned = [bool]$t.Provisioned
                provisionedPackageName = [string]$t.ProvisionedPackageName
                removeProvisioned = [bool]$t.RemoveProvisioned
                provisionedSkippedNoAdmin = [bool]$t.ProvisionedSkippedNoAdmin
            }
        }
        $manifest = [ordered]@{
            kind = 'DebloatManifest'
            version = 1
            timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            finished = ''
            computer = $env:COMPUTERNAME
            user = [Environment]::UserName
            profile = [string]$prof.Id
            isAdmin = [bool]$isAdmin
            engine = 'RIGKIT v4.1.0 Debloat'
            status = 'starting'
            removed = 0
            failed = 0
            skipped = 0
            planned = @($manifestPlanned)
            results = @()
        }
        try {
            $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8 -ErrorAction Stop
        } catch {
            throw "Could not write manifest file before removal: $($_.Exception.Message)"
        }
        Write-DebloatLog "event=start profile=$($prof.Id) plannedApps=$($targets.Count) manifest=$manifestPath"

        $results = New-Object System.Collections.Generic.List[object]
        $removed = 0
        $failed = 0
        $skipped = 0
        foreach ($t in $targets) {
            $fullNames = @($t.PackageFullNames)
            if ($fullNames.Count -eq 0 -and -not $t.RemoveProvisioned -and -not $t.ProvisionedSkippedNoAdmin) {
                $res = [pscustomobject]@{
                    Id = $t.Id; Action = 'None'; Target = ''; Result = 'SKIPPED'
                    Message = 'package not installed'; Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                }
                $results.Add($res); $skipped++
                Write-DebloatLog "profile=$($prof.Id) action=None id=$($t.Id) result=SKIPPED message=`"package not installed`""
                continue
            }
            foreach ($full in $fullNames) {
                $time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                $res = $null
                try {
                    Remove-AppxPackage -Package $full -ErrorAction Stop
                    $res = [pscustomobject]@{
                        Id = $t.Id; Action = 'Remove-AppxPackage'; Target = $full; Result = 'REMOVED'
                        Message = ''; Time = $time
                    }
                    $removed++
                } catch {
                    $errMsg = ([string]$_.Exception.Message -replace '[\r\n]+', ' ').Trim()
                    $res = [pscustomobject]@{
                        Id = $t.Id; Action = 'Remove-AppxPackage'; Target = $full; Result = 'FAILED'
                        Message = $errMsg; Time = $time
                    }
                    $failed++
                }
                $results.Add($res)
                Write-DebloatLog "profile=$($prof.Id) action=$($res.Action) id=$($t.Id) target=$full result=$($res.Result) message=`"$($res.Message)`""
            }
            $provTarget = if ($t.ProvisionedPackageName) { [string]$t.ProvisionedPackageName } else { [string]$t.Id }
            if ($t.ProvisionedSkippedNoAdmin) {
                $res = [pscustomobject]@{
                    Id = $t.Id; Action = 'Remove-AppxProvisionedPackage'; Target = $provTarget; Result = 'SKIPPED'
                    Message = 'not elevated'; Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                }
                $results.Add($res); $skipped++
                Write-DebloatLog "profile=$($prof.Id) action=$($res.Action) id=$($t.Id) target=$provTarget result=SKIPPED message=`"not elevated`""
            } elseif ($t.RemoveProvisioned) {
                $time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                $res = $null
                try {
                    Remove-AppxProvisionedPackage -Online -PackageName $provTarget -ErrorAction Stop
                    $res = [pscustomobject]@{
                        Id = $t.Id; Action = 'Remove-AppxProvisionedPackage'; Target = $provTarget; Result = 'REMOVED'
                        Message = ''; Time = $time
                    }
                    $removed++
                } catch {
                    $errMsg = ([string]$_.Exception.Message -replace '[\r\n]+', ' ').Trim()
                    $res = [pscustomobject]@{
                        Id = $t.Id; Action = 'Remove-AppxProvisionedPackage'; Target = $provTarget; Result = 'FAILED'
                        Message = $errMsg; Time = $time
                    }
                    $failed++
                }
                $results.Add($res)
                Write-DebloatLog "profile=$($prof.Id) action=$($res.Action) id=$($t.Id) target=$provTarget result=$($res.Result) message=`"$($res.Message)`""
            }
        }

        $report.Removed = $removed
        $report.Failed = $failed
        $report.Skipped = $skipped
        $report.Results = @($results.ToArray())
        $report.Ok = ($failed -eq 0)
        if (-not $report.Ok) {
            $report.Error = "$failed package operation(s) failed. See Logs\debloat.log and the manifest."
        }

        $lines.Add(":: DEBLOAT APPLY - $(([string]$prof.Label).ToUpperInvariant()) ::")
        foreach ($r in $results) {
            $tag = if ($r.Result -eq 'REMOVED') { '[OK]' } elseif ($r.Result -eq 'FAILED') { '[FAIL]' } else { '[WARN]' }
            $targetText = if ($r.Target -and $r.Target -ne $r.Id) { " -> $($r.Target)" } else { '' }
            $msgText = if ($r.Message) { " ($($r.Message))" } else { '' }
            $lines.Add("$tag $($r.Result) $($r.Id) [$($r.Action)]$targetText$msgText")
        }
        $lines.Add('---')
        $lines.Add("[INFO] Removed: $removed | Failed: $failed | Skipped: $skipped")
        $lines.Add("[INFO] Manifest: $manifestPath")
        $lines.Add("[INFO] Log: $($report.LogPath)")
        if ($report.Ok) {
            $lines.Add('[INFO] Completed. Removed Store apps can be reinstalled from Microsoft Store if needed.')
        } else {
            $lines.Add('[WARN] Some removals failed. Check the manifest and Logs\debloat.log.')
        }

        $manifest.status = if ($report.Ok) { 'completed' } else { 'completed-with-errors' }
        $manifest.finished = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        $manifest.removed = $removed
        $manifest.failed = $failed
        $manifest.skipped = $skipped
        $manifest.results = @($results.ToArray())
        try {
            $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8 -ErrorAction Stop
        } catch {
            $lines.Add("[WARN] Could not update manifest with results: $($_.Exception.Message)")
        }
        Write-DebloatLog "event=complete profile=$($prof.Id) removed=$removed failed=$failed skipped=$skipped manifest=$manifestPath"
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
        Write-DebloatLog "event=apply-refused-or-failed profile=$($report.Profile) error=`"$($_.Exception.Message)`""
    }
    return [pscustomobject]$report
}

function Show-DebloatAllowlist {
    Clear-Host
    Show-DebloatBanner
    try {
        $cfg = Get-DebloatConfig
    } catch {
        Write-Host "  ${red}[FAIL]$rst $($_.Exception.Message)"
        Read-Host "  Press Enter to return"
        return
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: DEBLOAT ALLOWLIST (EXACT APPX PACKAGE IDS) ::')
    $lines.Add('  Config         : Config\Debloat\debloat.json')
    $lines.Add("  Default profile: $($cfg.DefaultProfile)")
    $profileBits = @()
    foreach ($pr in $cfg.Profiles) {
        $cnt = @($cfg.Allowlist | Where-Object { @($_.Profiles) -contains [string]$pr.Id }).Count
        $profileBits += "$($pr.Id): $cnt app(s)"
    }
    $lines.Add('  Profiles       : ' + ($profileBits -join ' | '))
    $lines.Add("--- Allowlisted apps ($(@($cfg.Allowlist).Count)) ---")
    foreach ($e in $cfg.Allowlist) {
        $lines.Add(("[ALLOW] {0,-36} {1,-26} {2}  profiles={3}" -f $e.Id, $e.Label, $e.Category, (@($e.Profiles) -join ',')))
    }
    $lines.Add("--- Protected patterns ($(@($cfg.ProtectedPatterns).Count)) - always blocked ---")
    foreach ($pat in $cfg.ProtectedPatterns) { $lines.Add("[PROTECT] $pat") }
    $lines.Add('---')
    $lines.Add('[INFO] Only exact IDs in this allowlist can be removed. Protected patterns always win, even if the allowlist is edited.')
    $lines.Add('[INFO] Remove confirmation is always typed REMOVE after the preview. System apps are never touched.')
    Write-DebloatReport -Report ([pscustomobject]@{ Ok = $true; Lines = @($lines.ToArray()) })
    Read-Host "  Press Enter to return"
}

function Show-DebloatLogTail {
    Clear-Host
    Show-DebloatBanner
    $logPath = Get-DebloatLogPath
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: DEBLOAT REMOVAL LOG (LAST 30 LINES) ::')
    $lines.Add("  Path: $logPath")
    if (Test-Path -LiteralPath $logPath) {
        try {
            $tail = @(Get-Content -LiteralPath $logPath -Tail 30 -ErrorAction Stop)
            if ($tail.Count -eq 0) {
                $lines.Add('[INFO] Log file is empty.')
            } else {
                $lines.Add('---')
                foreach ($l in $tail) { $lines.Add("  $l") }
            }
        } catch {
            $lines.Add("[FAIL] Could not read debloat log: $($_.Exception.Message)")
        }
    } else {
        $lines.Add('[INFO] No debloat.log yet. It is created on the first removal.')
    }
    Write-DebloatReport -Report ([pscustomobject]@{ Ok = $true; Lines = @($lines.ToArray()) })
    Read-Host "  Press Enter to return"
}

function Show-DebloatLastManifest {
    Clear-Host
    Show-DebloatBanner
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: LAST DEBLOAT MANIFEST ::')
    $vault = Get-DebloatBackupDir
    $latest = $null
    if (Test-Path -LiteralPath $vault) {
        $latest = Get-ChildItem -LiteralPath $vault -Filter 'Debloat_*.json' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
    }
    if (-not $latest) {
        $lines.Add('[INFO] No Debloat manifest found in Backups\ yet.')
    } else {
        try {
            $m = Get-Content -LiteralPath $latest.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            $lines.Add("  File     : Backups\$($latest.Name)")
            $lines.Add("  Created  : $($m.timestamp)   Finished: $($m.finished)")
            $lines.Add("  Profile  : $($m.profile)   Status: $($m.status)")
            $lines.Add("  Machine  : $($m.computer) / $($m.user)   Admin: $($m.isAdmin)")
            $lines.Add("  Counts   : removed=$($m.removed) failed=$($m.failed) skipped=$($m.skipped)")
            $lines.Add("--- Planned apps ($(@($m.planned).Count)) ---")
            foreach ($p in @($m.planned)) {
                $lines.Add("[INFO] $($p.id) - $($p.label) | packages: $(@($p.packageFullNames).Count) | provisioned=$($p.provisioned)")
            }
            $lines.Add("--- Results ($(@($m.results).Count)) ---")
            foreach ($r in @($m.results)) {
                $tag = if ($r.Result -eq 'REMOVED') { '[OK]' } elseif ($r.Result -eq 'FAILED') { '[FAIL]' } else { '[WARN]' }
                $lines.Add("$tag $($r.Result) $($r.Id) [$($r.Action)] $(if ($r.Message) { "($($r.Message))" } else { '' })")
            }
        } catch {
            $lines.Add("[FAIL] Could not parse manifest: $($_.Exception.Message)")
        }
    }
    Write-DebloatReport -Report ([pscustomobject]@{ Ok = $true; Lines = @($lines.ToArray()) })
    Read-Host "  Press Enter to return"
}

function Invoke-DebloatProfilePreviewFlow {
    param([string]$Profile = '')
    Clear-Host
    Show-DebloatBanner
    try {
        $plan = New-DebloatPlan -Profile $Profile
    } catch {
        Write-Host "  ${red}[FAIL]$rst Debloat preview failed: $($_.Exception.Message)"
        try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "Debloat preview failed: $($_.Exception.Message)" } } catch {}
        Read-Host "  Press Enter to return"
        return
    }
    $planLines = @(Get-DebloatPlanLines -Plan $plan)
    Write-DebloatReport -Report ([pscustomobject]@{ Ok = $true; Lines = $planLines })
    try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "Debloat preview: profile=$($plan.Profile) planned=$(@($plan.Planned).Count)" } } catch {}
    Write-Host ''
    if (@($plan.Planned).Count -eq 0) {
        Write-Host "  ${grn}[INFO]$rst Nothing to remove for this profile. No confirmation needed."
        Read-Host "  Press Enter to return"
        return
    }
    Write-Host "  ${yel}Preview only. Nothing has been removed yet.$rst"
    $ans = (Read-Host "  Type REMOVE to remove $(@($plan.Planned).Count) app(s) listed above (anything else cancels)").Trim().ToUpperInvariant()
    if ($ans -ne 'REMOVE') {
        Write-Host "  ${gry}Cancelled. Nothing was changed.$rst"
        try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log "Debloat apply cancelled at confirmation (profile=$($plan.Profile))" } } catch {}
        Read-Host "  Press Enter to return"
        return
    }
    Clear-Host
    Show-DebloatBanner
    $applyReport = Invoke-DebloatApply -Plan $plan -Approved
    Write-DebloatReport -Report $applyReport
    Read-Host "  Press Enter to return"
}

function Show-DebloatMenu {
    while ($true) {
        $header = {
            Show-DebloatBanner
            Write-Host "  ${cyn}:: DEBLOAT & APPS ::$rst   ${gry}Native Appx allowlist remover | Safe default profile | Preview first$rst"
            Write-Host "  ${gry}Only exact IDs in Config\Debloat\debloat.json can be removed. Protected system patterns are always blocked.$rst"
            Write-Host ''
        }

        $items = @(
            @{ Key = '1'; Label = 'Safe Profile (Default) - Preview'; Color = $grn; Desc = 'Preview safe removals, then type REMOVE to confirm' },
            @{ Key = '2'; Label = 'Extended Profile - Preview Plan';   Color = $yel; Desc = 'Safe + optional Camera, Sticky Notes, Phone Link, Recorder' },
            @{ Key = '3'; Label = 'View Allowlist & Protected Apps';   Color = $cyn; Desc = 'Read-only: allowed Appx IDs and protected patterns' },
            @{ Key = '4'; Label = 'View Removal Log';                  Color = $cyn; Desc = 'Last 30 lines from Logs\debloat.log' },
            @{ Key = '5'; Label = 'View Last Manifest';                Color = $cyn; Desc = 'Latest Backups\Debloat_*.json summary' },
            @{ Key = 'B'; Label = 'Back to Hub';                       Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'debloat'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' { Invoke-DebloatProfilePreviewFlow }
            '2' { Invoke-DebloatProfilePreviewFlow -Profile 'Extended' }
            '3' { Show-DebloatAllowlist }
            '4' { Show-DebloatLogTail }
            '5' { Show-DebloatLastManifest }
        }
    }
}
