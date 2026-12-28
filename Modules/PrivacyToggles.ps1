# Modules/PrivacyToggles.ps1 - Opt-in Privacy Quick Toggles with Backup & Undo
# Inspired by Raphire/Win11Debloat apply/undo discipline.
# Every change exports the registry key to Backups\ first; undo imports it back.

$script:PrivacyToggleDefs = @(
    @{
        Id = 1; Name = 'Advertising ID';
        Desc = 'Stops apps from reading your advertising identifier';
        RegPath = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo';
        NativeKey = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo';
        ValueName = 'Enabled'; Value = 0; Type = 'DWord'
    },
    @{
        Id = 2; Name = 'Tailored Experiences';
        Desc = 'Stops Windows from using your data for personalized ads/tips';
        RegPath = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy';
        NativeKey = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy';
        ValueName = 'TailoredExperiencesEnabled'; Value = 0; Type = 'DWord'
    },
    @{
        Id = 3; Name = 'Game DVR / Background Capture';
        Desc = 'Stops Game Bar recording gameplay in the background';
        RegPath = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR';
        NativeKey = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR';
        ValueName = 'AppCaptureEnabled'; Value = 0; Type = 'DWord'
    },
    @{
        Id = 4; Name = 'Activity Publishing (Timeline)';
        Desc = 'Stops Windows recording/publishing your activity history';
        RegPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';
        NativeKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System';
        ValueName = 'PublishUserActivities'; Value = 0; Type = 'DWord'
    },
    @{
        Id = 5; Name = 'Telemetry Level (Policy)';
        Desc = 'Sets diagnostic data to Security-only via policy';
        RegPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection';
        NativeKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection';
        ValueName = 'AllowTelemetry'; Value = 0; Type = 'DWord'
    }
)

function Backup-PrivacyRegKey {
    param([string]$NativeKey, [string]$Tag)
    $root = Split-Path -Parent $PSScriptRoot
    $backupDir = Join-Path $root 'Backups'
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $safeTag = ($Tag -replace '[^a-zA-Z0-9_-]', '_')
    $outFile = Join-Path $backupDir "PrivacyToggle_$safeTag-$stamp.reg"
    reg.exe export $NativeKey $outFile /y | Out-Null
    return $outFile
}

function Invoke-PrivacyToggleApply {
    param($Toggle)
    # 1) Safety backup first
    $bak = Backup-PrivacyRegKey -NativeKey $Toggle.NativeKey -Tag $Toggle.Name
    if (-not (Test-Path -LiteralPath $bak)) {
        return "[FAIL] Could not create backup for $($Toggle.Name). Aborted, nothing changed."
    }
    # 2) Ensure key exists, then set value
    if (-not (Test-Path -LiteralPath $Toggle.RegPath)) {
        New-Item -Path $Toggle.RegPath -Force | Out-Null
    }
    try {
        Set-ItemProperty -LiteralPath $Toggle.RegPath -Name $Toggle.ValueName -Value $Toggle.Value -Type $Toggle.Type -ErrorAction Stop
        Write-Log "Privacy toggle applied: $($Toggle.Name) ($($Toggle.ValueName)=0), backup=$bak"
        return "[OK] $($Toggle.Name) disabled. Backup: $bak"
    } catch {
        return "[FAIL] Registry write failed for $($Toggle.Name): $($_.Exception.Message)"
    }
}

function Show-PrivacyToggleMenu {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('')
    $lines.Add('== PRIVACY QUICK TOGGLES (Opt-In) ==')
    $lines.Add('   Every change auto-creates a .reg backup in Backups\ before applying.')
    $lines.Add('   Pick a number to toggle, R to restore a backup, Q to quit.')
    $lines.Add('')
    foreach ($t in $script:PrivacyToggleDefs) {
        $cur = (Get-ItemProperty -LiteralPath $t.RegPath -Name $t.ValueName -ErrorAction SilentlyContinue).($t.ValueName)
        $state = if ($null -eq $cur) { 'default' } elseif ([int]$cur -eq 0) { 'OFF' } else { 'ON' }
        $lines.Add(("  [{0}] {1,-30} [{2}] - {3}" -f $t.Id, $t.Name, $state, $t.Desc))
    }
    Write-Host ($lines -join [Environment]::NewLine) -ForegroundColor Cyan

    $choice = (Read-Host 'Select toggle number / R restore / Q quit').Trim().ToUpperInvariant()
    if ($choice -eq 'Q' -or $choice -eq '') { return 'Privacy menu closed.' }

    if ($choice -eq 'R') {
        $backups = Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'Backups') -Filter 'PrivacyToggle_*.reg' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending
        if (-not $backups) {
            Write-Host '  [INFO] No privacy backups found yet.' -ForegroundColor DarkGray
            return 'No privacy backups found.'
        }
        Write-Host ''
        for ($i = 0; $i -lt $backups.Count; $i++) {
            Write-Host ("  [{0}] {1}  ({2})" -f ($i + 1), $backups[$i].Name, $backups[$i].LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
        }
        $num = (Read-Host '  Enter backup number to restore (blank cancels)').Trim()
        if ($num -match '^\d+$' -and [int]$num -ge 1 -and [int]$num -le $backups.Count) {
            $target = $backups[[int]$num - 1]
            reg.exe import $target.FullName | Out-Null
            Write-Host "  [OK] Restored: $($target.Name)" -ForegroundColor Green
            Write-Log "Privacy backup restored: $($target.Name)"
            return "Restored privacy backup: $($target.Name)"
        }
        return 'Restore cancelled.'
    }

    $toggle = $script:PrivacyToggleDefs | Where-Object { $_.Id -eq [int]$choice } | Select-Object -First 1
    if (-not $toggle) { Write-Host '  [INVALID] Choice not recognized.' -ForegroundColor Red; return 'Invalid privacy toggle choice.' }

    Write-Host ''
    Write-Host "  About to DISABLE: $($toggle.Name)" -ForegroundColor Yellow
    Write-Host "  $($toggle.Desc)" -ForegroundColor DarkGray
    $cf = (Read-Host '  Type YES to apply (anything else cancels)').Trim()
    if ($cf -ne 'YES') { Write-Host '  Cancelled.' -ForegroundColor DarkGray; return 'Privacy toggle cancelled.' }

    $result = Invoke-PrivacyToggleApply -Toggle $toggle
    $color = if ($result -match '^\[OK\]') { 'Green' } else { 'Red' }
    Write-Host "  $result" -ForegroundColor $color
    return $result
}
