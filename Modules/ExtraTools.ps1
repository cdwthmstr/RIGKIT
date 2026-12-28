# Modules/ExtraTools.ps1 - DNS benchmark, bounded port scanner, battery report,
# Windows Update status, basic startup manager, restore point list, log export, finish sound.

function Get-DnsBenchmarkSummary {
    param([string]$Domain = 'google.com', [int]$Rounds = 2)
    $servers = @(
        @{ Name = 'Cloudflare'; Ip = '1.1.1.1' },
        @{ Name = 'Google';     Ip = '8.8.8.8' },
        @{ Name = 'Quad9';      Ip = '9.9.9.9' },
        @{ Name = 'OpenDNS';    Ip = '208.67.222.222' },
        @{ Name = 'AdGuard';    Ip = '94.140.14.14' }
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(":: DNS BENCHMARK ($Domain, $Rounds quer$(if ($Rounds -eq 1) { 'y' } else { 'ies' }) per server) ::")
    $bestName = $null
    $bestMs = [double]::MaxValue
    foreach ($s in $servers) {
        $times = @()
        $failed = $false
        for ($i = 0; $i -lt $Rounds; $i++) {
            try {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $null = Resolve-DnsName -Name $Domain -Type A -Server $s.Ip -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop
                $sw.Stop()
                $times += $sw.Elapsed.TotalMilliseconds
            } catch {
                $failed = $true
                break
            }
        }
        if ($failed -or $times.Count -eq 0) {
            $lines.Add(("[FAIL] {0,-11} ({1,-15}) : no reply / failed" -f $s.Name, $s.Ip))
            continue
        }
        $avg = [int][math]::Round((($times | Measure-Object -Average).Average), 0)
        $tag = if ($avg -le 50) { '[PASS]' } elseif ($avg -le 150) { '[WARN]' } else { '[FAIL]' }
        $lines.Add(("{0} {1,-11} ({2,-15}) : {3,4} ms avg" -f $tag, $s.Name, $s.Ip, $avg))
        if ($avg -lt $bestMs) { $bestMs = $avg; $bestName = $s.Name }
    }
    $lines.Add('---')
    if ($bestName) {
        $lines.Add("[INFO] Fastest DNS here: $bestName ($bestMs ms). Change it in Network menu -> DNS Switcher.")
    } else {
        $lines.Add('[WARN] No DNS server replied. Check your internet connection.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-DnsBenchmarkSummary {
    $r = Get-DnsBenchmarkSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    Write-Log "Ran DNS benchmark"
    return $r
}

function Invoke-PortScanSummary {
    param(
        [string]$Target = 'localhost',
        [int[]]$Ports = @(21,22,23,25,53,80,110,135,139,143,443,445,1433,3000,3306,3389,5173,5432,5900,6379,8000,8080,8443,27017),
        [int]$TimeoutMs = 500
    )
    $list = @($Ports | Select-Object -First 30)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(":: BOUNDED PORT SCAN ($Target, $($list.Count) common ports, $TimeoutMs ms each) ::")
    $open = New-Object System.Collections.Generic.List[int]
    foreach ($p in $list) {
        if (Test-TcpPortOpen -ComputerName $Target -Port $p -TimeoutMs $TimeoutMs) {
            $open.Add($p)
            $lines.Add(("[OPEN]   Port $p"))
        }
    }
    $lines.Add('---')
    if ($open.Count -gt 0) {
        $lines.Add("[INFO] Open ports: " + ($open -join ', '))
    } else {
        $lines.Add('[INFO] No open ports found in the common list.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-PortScanner {
    Write-Host ""
    Write-Host ":: BOUNDED PORT SCANNER ::" -ForegroundColor Cyan
    Write-Host "  Scans common ports only (max 24 ports, 0.5 sec each)." -ForegroundColor DarkGray
    $target = (Read-Host "  Host or IP (default: localhost)").Trim()
    if ($target -eq '') { $target = 'localhost' }
    Write-Host "  Scanning $target ... please wait." -ForegroundColor Yellow
    $r = Invoke-PortScanSummary -Target $target
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    Write-Log "Ran bounded port scan on $target"
    return $r
}

function Get-BatteryReportSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: BATTERY REPORT ::')
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $bat) {
        $lines.Add('[INFO] No battery detected (desktop PC or UPS only).')
        return ($lines -join [Environment]::NewLine)
    }
    $statusMap = @{
        1 = 'Discharging'; 2 = 'On AC power'; 3 = 'Fully charged'; 4 = 'Low'; 5 = 'Critical'
        6 = 'Charging'; 7 = 'Charging + High'; 8 = 'Charging + Low'; 9 = 'Charging + Critical'
        10 = 'Undefined'; 11 = 'Partially charged'
    }
    $st = if ($statusMap.ContainsKey([int]$bat.BatteryStatus)) { $statusMap[[int]$bat.BatteryStatus] } else { "Code $($bat.BatteryStatus)" }
    $pct = if ($null -ne $bat.EstimatedChargeRemaining) { "$($bat.EstimatedChargeRemaining)%" } else { 'n/a' }
    $tag = if ($pct -match '^(\d+)%' -and [int]$Matches[1] -lt 20 -and $st -eq 'Discharging') { '[WARN]' } else { '[INFO]' }
    $lines.Add("$tag Charge      : $pct")
    $lines.Add("[INFO] Status      : $st")
    $lines.Add("[INFO] Battery     : $($bat.Name)")
    if ($bat.EstimatedRunTime -and [int]$bat.EstimatedRunTime -lt 71582788) {
        $mins = [int]$bat.EstimatedRunTime
        $lines.Add(("[INFO] Est. runtime: {0}h {1}m" -f [int]($mins / 60), ($mins % 60)))
    }
    $logsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'Logs'
    if (-not (Test-Path -LiteralPath $logsDir)) { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null }
    $out = Join-Path $logsDir ("BatteryReport-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".html")
    $pcfg = Get-Command powercfg.exe -ErrorAction SilentlyContinue
    if ($pcfg) {
        & powercfg.exe /batteryreport /output $out 2>$null | Out-Null
        if (Test-Path -LiteralPath $out) {
            $lines.Add("[OK] Full HTML battery report saved: $out")
        } else {
            $lines.Add('[WARN] powercfg could not create the HTML report. Summary shown above only.')
        }
    } else {
        $lines.Add('[WARN] powercfg.exe not found. Summary shown above only.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-BatteryReport {
    $r = Get-BatteryReportSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    Write-Log "Viewed battery report"
    return $r
}

function Get-WindowsUpdateSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: WINDOWS UPDATE STATUS ::')
    foreach ($name in @('wuauserv', 'UsoSvc')) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($svc) {
            $tag = if ($svc.Status -eq 'Running') { '[PASS]' } else { '[WARN]' }
            $lines.Add("$tag Service $name : $($svc.Status) (StartType: $($svc.StartType))")
        } else {
            $lines.Add("[INFO] Service $name : not found")
        }
    }
    try {
        $hf = Get-HotFix -ErrorAction Stop | Sort-Object InstalledOn -Descending | Select-Object -First 5
        if ($hf) {
            $lines.Add('--- LAST 5 INSTALLED UPDATES ---')
            foreach ($u in $hf) {
                $when = if ($u.InstalledOn) { $u.InstalledOn.ToString('yyyy-MM-dd') } else { 'date unknown' }
                $lines.Add(("      {0,-12} {1,-32} {2}" -f $u.HotFixID, $u.Description, $when))
            }
        } else {
            $lines.Add('[INFO] No hotfix history found.')
        }
    } catch {
        $lines.Add('[WARN] Could not read hotfix history.')
    }
    $cbs = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    $wu  = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    if ($cbs -or $wu) {
        $lines.Add('[WARN] Reboot needed: a Windows Update is waiting for a restart.')
    } else {
        $lines.Add('[PASS] No Windows Update reboot pending.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-WindowsUpdateSummary {
    $r = Get-WindowsUpdateSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    Write-Log "Viewed Windows Update status"
    return $r
}

function Get-StartupEntries {
    $entries = @()
    $runKeys = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';      Native = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';      Label = 'HKCU Run';      Writable = $true },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce';  Native = 'HKCU\Software\Microsoft\Windows\CurrentVersion\RunOnce';  Label = 'HKCU RunOnce';  Writable = $true },
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run';      Native = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Run';      Label = 'HKLM Run';      Writable = $false },
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce';  Native = 'HKLM\Software\Microsoft\Windows\CurrentVersion\RunOnce';  Label = 'HKLM RunOnce';  Writable = $false }
    )
    foreach ($rk in $runKeys) {
        if (-not (Test-Path -LiteralPath $rk.Path)) { continue }
        $props = Get-ItemProperty -LiteralPath $rk.Path -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
            $entries += [pscustomobject]@{
                Label = $rk.Label; Name = $p.Name; Command = [string]$p.Value
                Writable = $rk.Writable; Native = $rk.Native
            }
        }
    }
    foreach ($folder in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)) {
            $entries += [pscustomobject]@{
                Label = 'Startup Folder'; Name = $f.Name; Command = $f.FullName
                Writable = $false; Native = $null
            }
        }
    }
    return $entries
}

function Show-StartupManager {
    $entries = @(Get-StartupEntries)
    Write-Host ""
    Write-Host ":: STARTUP MANAGER (Basic, safe) ::" -ForegroundColor Cyan
    Write-Host "  Only HKCU Run / RunOnce entries can be disabled here." -ForegroundColor DarkGray
    Write-Host "  Other entries are shown read-only (use Task Manager)." -ForegroundColor DarkGray
    Write-Host "  ------------------------------------------------------------------------------------" -ForegroundColor DarkGray
    if ($entries.Count -eq 0) {
        Write-Host "  No startup entries found." -ForegroundColor DarkGray
        return 'No startup entries found.'
    }
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $en = $entries[$i]
        $cmd = $en.Command
        if ($cmd.Length -gt 58) { $cmd = $cmd.Substring(0, 55) + '...' }
        $tag = if ($en.Writable) { '[Editable]' } else { '[ReadOnly]' }
        Write-Host ("  [{0,2}] {1,-10} {2,-14} {3}  {4}" -f ($i + 1), $tag, $en.Label, $en.Name, $cmd)
    }
    Write-Host ''
    $in = (Read-Host '  Enter number to DISABLE an HKCU entry (blank to go back)').Trim()
    if ($in -notmatch '^\d+$') { return 'Startup manager closed. No changes.' }
    $idx = [int]$in - 1
    if ($idx -lt 0 -or $idx -ge $entries.Count) {
        Write-Host '  [INVALID] Number out of range.' -ForegroundColor Red
        return 'Startup manager: invalid choice.'
    }
    $sel = $entries[$idx]
    if (-not $sel.Writable) {
        Write-Host "  [BLOCKED] '$($sel.Name)' is read-only here (not HKCU Run/RunOnce)." -ForegroundColor Yellow
        Write-Host '  Disable it in Task Manager -> Startup apps.' -ForegroundColor DarkGray
        return "Startup item is read-only: $($sel.Name)"
    }
    Write-Host ''
    Write-Host "  About to DISABLE startup item: $($sel.Name)" -ForegroundColor Yellow
    Write-Host "  Command: $($sel.Command)" -ForegroundColor DarkGray
    $cf = (Read-Host '  Type YES to disable (a .reg backup is saved first)').Trim().ToUpper()
    if ($cf -ne 'YES') {
        Write-Host '  Cancelled. Nothing changed.' -ForegroundColor DarkGray
        return 'Startup disable cancelled.'
    }
    $backupDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'Backups'
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $safe = ($sel.Name -replace '[^a-zA-Z0-9_-]', '_')
    $bak = Join-Path $backupDir ("Startup_" + $safe + "-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".reg")
    & reg.exe export $sel.Native $bak /y 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $bak)) {
        Write-Host '  [FAIL] Backup failed. Nothing changed.' -ForegroundColor Red
        return 'Startup disable aborted: backup failed.'
    }
    try {
        $psPath = $sel.Native -replace '^HKCU\\', 'HKCU:\' -replace '^HKLM\\', 'HKLM:\'
        Remove-ItemProperty -LiteralPath $psPath -Name $sel.Name -ErrorAction Stop
        Write-Log "Disabled startup item: $($sel.Name) (backup=$bak)"
        Write-Host "  [OK] Disabled '$($sel.Name)'. Backup: $bak" -ForegroundColor Green
        return "[OK] Startup item disabled: $($sel.Name). Backup: $bak"
    } catch {
        Write-Host "  [FAIL] Could not disable item: $($_.Exception.Message)" -ForegroundColor Red
        return "[FAIL] Could not disable startup item: $($_.Exception.Message)"
    }
}

function Get-RestorePointSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: SYSTEM RESTORE POINTS ::')
    try {
        $rps = Get-ComputerRestorePoint -ErrorAction Stop
        $list = @($rps | Sort-Object SequenceNumber -Descending)
        if ($list.Count -eq 0) {
            $lines.Add('[INFO] No restore points found yet. Create one from Vault -> [P].')
        } else {
            foreach ($rp in ($list | Select-Object -First 10)) {
                $when = $rp.CreationTime
                try { $when = [Management.ManagementDateTimeConverter]::ToDateTime([string]$rp.CreationTime).ToString('yyyy-MM-dd HH:mm') } catch {}
                $lines.Add(("      #{0,-4} {1,-20} {2}" -f $rp.SequenceNumber, $when, $rp.Description))
            }
            $lines.Add("[INFO] Showing newest " + [Math]::Min(10, $list.Count) + " of $($list.Count) restore point(s).")
        }
    } catch {
        $lines.Add("[WARN] Could not read restore points: $($_.Exception.Message)")
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-RestorePoints {
    $r = Get-RestorePointSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}

function Export-ActivityLog {
    $root = Split-Path -Parent $PSScriptRoot
    $log = Join-Path (Join-Path $root 'Logs') 'rigkit_history.log'
    if (-not (Test-Path -LiteralPath $log)) { return '[INFO] No log entries yet.' }
    $logsDir = Join-Path $root 'Logs'
    $out = Join-Path $logsDir ("ActivityLog-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".txt")
    try {
        Get-Content -Path $log -Tail 500 | Set-Content -LiteralPath $out -Encoding UTF8
        return "[OK] Activity log exported to: $out"
    } catch {
        return "[FAIL] Could not export activity log: $($_.Exception.Message)"
    }
}

function Invoke-FinishSound {
    try {
        [Console]::Beep(880, 110)
        [Console]::Beep(1175, 150)
    } catch {}
}
