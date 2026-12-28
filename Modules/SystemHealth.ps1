# Modules/SystemHealth.ps1 - Uptime/RAM, Pending Reboot, Crash Dumps, Security Posture & Time Sync
# Inspired by read-only diagnostics patterns (0x0bug/windows-diagnostics-toolkit)

function Get-SystemUptimeSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: SYSTEM UPTIME & MEMORY ::')
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $boot = $os.LastBootUpTime
        $uptime = (Get-Date) - $boot
        $days = [math]::Floor($uptime.TotalDays)
        $hours = $uptime.Hours
        $mins = $uptime.Minutes
        $lines.Add("[PASS] Last Boot      : $($boot.ToString('yyyy-MM-dd HH:mm'))  (uptime ${days}d ${hours}h ${mins}m)")

        $totalMB = [math]::Round($os.TotalVisibleMemorySize / 1KB, 0)
        $freeMB  = [math]::Round($os.FreePhysicalMemory / 1KB, 0)
        $usedPct = [math]::Round((($totalMB - $freeMB) / $totalMB) * 100, 1)
        $tag = if ($usedPct -ge 90) { '[WARN]' } elseif ($usedPct -ge 75) { '[INFO]' } else { '[PASS]' }
        $lines.Add("$tag RAM             : ${usedPct}% used (${freeMB} MB free / ${totalMB} MB total)")

        $top = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 5
        $lines.Add('--- TOP 5 MEMORY PROCESSES ---')
        foreach ($p in $top) {
            $mb = [math]::Round($p.WorkingSet64 / 1MB, 0)
            $lines.Add(("      {0,-28} {1,8} MB" -f $p.ProcessName, $mb))
        }
    } catch {
        $lines.Add("[FAIL] Could not read OS info: $($_.Exception.Message)")
    }
    return ($lines -join [Environment]::NewLine)
}

function Get-PendingRebootSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: PENDING REBOOT / UPDATE CHECK ::')
    $pending = $false

    $cbs = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    $lines.Add("$(if ($cbs) {'[WARN]'} else {'[PASS]'}) CBS Servicing    : $(if ($cbs) {'Reboot pending (component servicing)'} else {'No pending servicing reboot'})")
    if ($cbs) { $pending = $true }

    $wu = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    $lines.Add("$(if ($wu) {'[WARN]'} else {'[PASS]'}) Windows Update   : $(if ($wu) {'Reboot required by Windows Update'} else {'No update reboot pending'})")
    if ($wu) { $pending = $true }

    $rename = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
    $lines.Add("$(if ($rename) {'[WARN]'} else {'[PASS]'}) Pending Renames  : $(if ($rename) {"$($rename.Count) file operation(s) queued"} else {'None'})")
    if ($rename) { $pending = $true }

    $pendXml = Test-Path "$env:SystemRoot\WinSxS\pending.xml"
    $lines.Add("$(if ($pendXml) {'[WARN]'} else {'[PASS]'}) WinSxS Pending   : $(if ($pendXml) {'Component cleanup/transaction pending'} else {'None'})")
    if ($pendXml) { $pending = $true }

    $lines.Add('---')
    $lines.Add($(if ($pending) {'[WARN] Recommendation: save work and restart Windows to finish pending operations.'} else {'[PASS] No pending reboot indicators found.'}))
    return ($lines -join [Environment]::NewLine)
}

function Get-CrashDumpSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: CRASH DUMPS & BUGCHECK HISTORY (30d) ::')

    $miniDir = "$env:SystemRoot\Minidump"
    $dumps = @()
    if (Test-Path -LiteralPath $miniDir) {
        $dumps = Get-ChildItem -LiteralPath $miniDir -Filter *.dmp -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    }
    $memDump = Test-Path "$env:SystemRoot\MEMORY.DMP"
    $lines.Add("[INFO] Minidumps      : $($dumps.Count) file(s) in $miniDir")
    $lines.Add("[INFO] Full dump      : $(if ($memDump) {'MEMORY.DMP present (kernel crash captured)'} else {'None'})")

    if ($dumps.Count -gt 0) {
        $lines.Add('--- NEWEST 5 DUMPS ---')
        foreach ($d in ($dumps | Select-Object -First 5)) {
            $kb = [math]::Round($d.Length / 1KB, 0)
            $lines.Add("      $($d.Name)  ($kb KB, $($d.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))")
        }
    }

    try {
        $bugchecks = Get-WinEvent -FilterHashtable @{
            LogName   = 'System'
            ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'
            StartTime = (Get-Date).AddDays(-30)
        } -MaxEvents 10 -ErrorAction Stop
        $bcCount = ($bugchecks | Where-Object { $_.Message -match 'BugCheck|bugcheck' }).Count
        $lines.Add("[INFO] BugCheck events : $bcCount in last 30 days (WER SystemErrorReporting)")
    } catch {
        try {
            $kernPwr = Get-WinEvent -FilterHashtable @{
                LogName   = 'System'
                ProviderName = 'Microsoft-Windows-Kernel-Power'
                Id        = 41
                StartTime = (Get-Date).AddDays(-30)
            } -MaxEvents 10 -ErrorAction Stop
            $lines.Add("[WARN] Kernel-Power 41 : $($kernPwr.Count) unexpected shutdown(s) in last 30 days")
        } catch {
            $lines.Add('[INFO] BugCheck events : Event query unavailable')
        }
    }
    return ($lines -join [Environment]::NewLine)
}

function Get-SecurityPostureSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: SECURITY POSTURE CARD ::')

    # Firewall profiles
    try {
        $fw = Get-NetFirewallProfile -ErrorAction Stop
        foreach ($p in $fw) {
            $tag = if ($p.Enabled) { '[PASS]' } else { '[WARN]' }
            $lines.Add("$tag Firewall $($p.Name.PadRight(9)): Enabled=$($p.Enabled)  Inbound=$($p.DefaultInboundAction)")
        }
    } catch {
        $lines.Add('[FAIL] Firewall       : Could not query firewall profiles')
    }

    # Secure Boot
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $lines.Add("$(if ($sb) {'[PASS]'} else {'[WARN]'}) Secure Boot    : $(if ($sb) {'Enabled'} else {'Disabled'})")
    } catch {
        $lines.Add('[INFO] Secure Boot    : Not supported / legacy BIOS mode')
    }

    # TPM
    try {
        $tpm = Get-Tpm -ErrorAction Stop
        $present = [bool]$tpm.TpmPresent
        $ready = [bool]$tpm.TpmReady
        $tpmOk = ($present -and $ready)
        $lines.Add("$(if ($tpmOk) {'[PASS]'} else {'[WARN]'}) TPM 2.0         : Present=$present Ready=$ready")
    } catch {
        $lines.Add('[INFO] TPM             : Query unavailable')
    }

    # Defender
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $rt = if ($mp.RealTimeProtectionEnabled) { 'ON' } else { 'OFF' }
        $lines.Add("$(if ($mp.RealTimeProtectionEnabled) {'[PASS]'} else {'[WARN]'}) Defender RTP    : $rt  |  AV: $($mp.AntivirusEnabled)  |  SigAge: $($mp.AntivirusSignatureAge) day(s)")
    } catch {
        $lines.Add('[INFO] Defender        : Status unavailable (3rd-party AV?)')
    }
    return ($lines -join [Environment]::NewLine)
}

function Get-TimeSyncSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: WINDOWS TIME SYNC ::')
    $svc = Get-Service w32time -ErrorAction SilentlyContinue
    if ($svc) {
        $lines.Add("[INFO] W32Time service: $($svc.Status) (StartType: $($svc.StartType))")
    } else {
        $lines.Add('[WARN] W32Time service: Not found')
    }
    try {
        $src = (w32tm /query /source 2>$null | Out-String).Trim()
        $lines.Add("[INFO] Time source    : $src")
    } catch {
        $lines.Add('[INFO] Time source    : Query failed')
    }
    try {
        $st = (w32tm /query /status 2>$null | Out-String)
        if ($st -match 'Last Successful Sync Time:\s*(.+)') { $lines.Add("[INFO] Last sync       : $($Matches[1].Trim())") }
        if ($st -match 'Source:\s*(.+)')              { $lines.Add("[INFO] Source           : $($Matches[1].Trim())") }
    } catch {}
    return ($lines -join [Environment]::NewLine)
}

# --- Show- wrappers (print + return for report export) ---
function Show-SystemUptimeSummary {
    $r = Get-SystemUptimeSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}
function Show-PendingRebootSummary {
    $r = Get-PendingRebootSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Yellow
    return $r
}
function Show-CrashDumpSummary {
    $r = Get-CrashDumpSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Yellow
    return $r
}
function Show-SecurityPostureSummary {
    $r = Get-SecurityPostureSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Magenta
    return $r
}
function Show-TimeSyncSummary {
    $r = Get-TimeSyncSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}

# --- shared modules: quick all-in-one health check + restore point ---

function Get-HealthOverviewSummary {
    param([switch]$Detailed)

    $sections = New-Object System.Collections.Generic.List[object]
    $details  = New-Object System.Collections.Generic.List[string]

    $net = Invoke-NetworkHealthCard
    $sec = Get-SecurityPostureSummary
    $reb = Get-PendingRebootSummary
    $tim = Get-TimeSyncSummary
    $dsk = Get-DiskHealthSummary
    $mem = Get-SystemUptimeSummary

    foreach ($pair in @(
        @{ Name = 'Network';   Text = $net },
        @{ Name = 'Security';  Text = $sec },
        @{ Name = 'Reboot';    Text = $reb },
        @{ Name = 'Time Sync'; Text = $tim },
        @{ Name = 'Disk';      Text = $dsk },
        @{ Name = 'Memory';    Text = $mem }
    )) {
        $lineSet = ($pair.Text -split '\r?\n')
        $pass = @($lineSet | Where-Object { $_ -match '^\[PASS\]' }).Count
        $warn = @($lineSet | Where-Object { $_ -match '^\[WARN\]' }).Count
        $fail = @($lineSet | Where-Object { $_ -match '^\[FAIL\]' }).Count
        $tag = if ($fail -gt 0) { '[FAIL]' } elseif ($warn -gt 0) { '[WARN]' } else { '[PASS]' }
        $sections.Add([pscustomobject]@{ Name = $pair.Name; Tag = $tag; Pass = $pass; Warn = $warn; Fail = $fail })
        if ($Detailed) {
            $details.Add('')
            $details.Add($pair.Text)
        }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: QUICK HEALTH CHECK (ALL SYSTEMS) ::')
    $totalPass = 0; $totalWarn = 0; $totalFail = 0
    foreach ($s in $sections) {
        $lines.Add(("{0} {1,-10}: {2} pass, {3} warn, {4} fail" -f $s.Tag, $s.Name, $s.Pass, $s.Warn, $s.Fail))
        $totalPass += $s.Pass; $totalWarn += $s.Warn; $totalFail += $s.Fail
    }
    $lines.Add('---')
    if ($totalFail -gt 0) {
        $lines.Add("[FAIL] Overall   : $totalFail failed check(s), $totalWarn warning(s), $totalPass passed")
    } elseif ($totalWarn -gt 0) {
        $lines.Add("[WARN] Overall   : $totalWarn warning(s), $totalPass passed")
    } else {
        $lines.Add("[PASS] Overall   : all $totalPass checks passed")
    }
    if ($Detailed -and $details.Count -gt 0) {
        $lines.Add('')
        $lines.Add('=== DETAILS ===')
        foreach ($d in $details) { $lines.Add($d) }
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-HealthOverviewSummary {
    $r = Get-HealthOverviewSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}

function New-ToolkitRestorePoint {
    param([string]$Description = 'RIGKIT manual restore point')
    try {
        $drive = "$env:SystemDrive\"
        try { Enable-ComputerRestore -Drive $drive -ErrorAction SilentlyContinue } catch {}
        $null = Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        return "[OK] System Restore Point created: $Description"
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match 'frequency|24 hour|once a day') {
            return "[WARN] Windows allows one restore point per 24 hours. A recent one already exists. ($msg)"
        }
        return "[FAIL] Could not create restore point: $msg"
    }
}
