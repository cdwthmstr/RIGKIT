# Modules/RepairRunner.ps1 - Guided DISM -> SFC, Event Summary & Startup/Service Check

function Get-EventErrorSummary {
    param([int]$Hours = 24, [int]$MaxEvents = 15)
    $startTime = (Get-Date).AddHours(-$Hours)
    try {
        $events = Get-WinEvent -FilterHashtable @{
            LogName   = 'System'
            Level     = 1,2 # Critical, Error
            StartTime = $startTime
        } -MaxEvents $MaxEvents -ErrorAction Stop
        if (-not $events) {
            return "No Critical/Error System events in the last $Hours hours."
        }
        return ($events | Format-Table TimeCreated, Id, ProviderName, Message -AutoSize -Wrap | Out-String)
    } catch {
        return "Could not query System Event Log: $($_.Exception.Message)"
    }
}

function Get-StartupServiceHealth {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: STARTUP ITEMS & AUTO SERVICES ::')

    $startup = Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | Select-Object Name, Command, Location
    if ($startup) {
        $lines.Add('--- STARTUP ITEMS ---')
        foreach ($s in $startup) {
            $lines.Add(("  {0,-28} {1}" -f $s.Name, $s.Location))
        }
    } else {
        $lines.Add('  [INFO] No startup items found.')
    }

    $stoppedAuto = Get-Service | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' } |
        Select-Object Name, DisplayName, Status, StartType
    if ($stoppedAuto) {
        $lines.Add('')
        $lines.Add('--- AUTO SERVICES NOT RUNNING ---')
        foreach ($svc in $stoppedAuto) {
            $lines.Add(("  {0,-28} {1,-15} {2}" -f $svc.Name, $svc.Status, $svc.DisplayName))
        }
    } else {
        $lines.Add('')
        $lines.Add('[PASS] All Automatic services are running.')
    }

    return ($lines -join [Environment]::NewLine)
}

function Invoke-GuidedRepair {
    param([switch]$Execute)
    if (-not $Execute) {
        return "[DRY-RUN] Recommended order: 1) DISM /Online /Cleanup-Image /RestoreHealth  2) sfc /scannow. Pass -Execute to run."
    }
    Write-Host '[1/2] Running DISM RestoreHealth...' -ForegroundColor Yellow
    DISM.exe /Online /Cleanup-Image /RestoreHealth
    Write-Host '[2/2] Running SFC /scannow...' -ForegroundColor Yellow
    sfc.exe /scannow
    return 'Guided DISM -> SFC repair sequence completed.'
}


function Show-EventErrorSummary {
    $hours = 24
    $cfgPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Config\RigKit.config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($cfg.defaults.eventHours) { $hours = [int]$cfg.defaults.eventHours }
        } catch {}
    }
    $report = Get-EventErrorSummary -Hours $hours -MaxEvents 15
    Write-Host ""
    Write-Host $report -ForegroundColor Yellow
    return $report
}

function Show-StartupServiceHealth {
    $report = Get-StartupServiceHealth
    Write-Host ""
    Write-Host $report -ForegroundColor Yellow
    return $report
}

function Get-AutoServiceHealth {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: AUTOMATIC SERVICES NOT RUNNING ::')
    $stoppedAuto = Get-Service | Where-Object { $_.StartType -eq 'Automatic' -and $_.Status -ne 'Running' } |
        Select-Object Name, DisplayName, Status, StartType
    if ($stoppedAuto) {
        foreach ($svc in $stoppedAuto) {
            $lines.Add(("  {0,-28} {1,-15} {2}" -f $svc.Name, $svc.Status, $svc.DisplayName))
        }
    } else {
        $lines.Add('[PASS] All Automatic services are running.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-AutoServiceHealth {
    $report = Get-AutoServiceHealth
    Write-Host ""
    Write-Host $report -ForegroundColor Yellow
    return $report
}

function Invoke-GuidedRepairMenu {
    Write-Host ""
    Write-Host "[SAFE] Dry-Run Preview:" -ForegroundColor Cyan
    Write-Host (Invoke-GuidedRepair)
    $confirm = Read-Host "Run ACTUAL DISM -> SFC repair now? Type YES to execute (anything else cancels)"
    if ($confirm -eq 'YES') {
        return (Invoke-GuidedRepair -Execute)
    }
    Write-Host "Cancelled. No repair commands executed." -ForegroundColor DarkGray
    return "Guided repair cancelled by user."
}
