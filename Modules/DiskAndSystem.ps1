# Modules/DiskAndSystem.ps1 - Disk health, threshold warnings, DNS/ARP/Route & Safe Cleanup

function Get-DiskHealthSummary {
    param([int]$WarnPercent = 85)
    $disks = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: DISK & STORAGE HEALTH ::')
    foreach ($d in $disks) {
        $total = [double]$d.Size
        $free = [double]$d.FreeSpace
        if ($total -gt 0) {
            $usedPct = [math]::Round((($total - $free) / $total) * 100, 1)
            $freeGB = [math]::Round($free / 1GB, 1)
            $totalGB = [math]::Round($total / 1GB, 1)
            $tag = if ($usedPct -ge $WarnPercent) { '[WARN]' } else { '[PASS]' }
            $lines.Add("$tag Drive $($d.DeviceID) ($($d.VolumeName)) - ${usedPct}% used (${freeGB} GB free / ${totalGB} GB)")
        }
    }
    return ($lines -join [Environment]::NewLine)
}

function Get-NetworkDeepSnapshot {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: NETWORK DEEP SNAPSHOT ::')
    $wlan = (netsh wlan show interfaces 2>$null | Out-String).Trim()
    if (-not [string]::IsNullOrWhiteSpace($wlan)) {
        $lines.Add("--- WLAN INTERFACE ---")
        $lines.Add($wlan)
    }
    $routes = (Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 15 DestinationPrefix,NextHop,InterfaceAlias,RouteMetric | Format-Table -AutoSize | Out-String).Trim()
    $lines.Add("--- IPv4 ROUTES (TOP 15) ---")
    $lines.Add($routes)
    $arp = (Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.State -in @('Reachable','Stale') } | Select-Object -First 15 IPAddress,LinkLayerAddress,State,InterfaceAlias | Format-Table -AutoSize | Out-String).Trim()
    $lines.Add("--- ARP / NEIGHBORS ---")
    $lines.Add($arp)
    if (Get-Command Get-ProxySummary -ErrorAction SilentlyContinue) {
        $lines.Add('--- PROXY ---')
        $lines.Add((Get-ProxySummary))
    }
    return ($lines -join [Environment]::NewLine)
}

function Invoke-SafeCacheCleanup {
    param([switch]$Execute)
    $targets = @(
        "$env:TEMP",
        "$env:SystemRoot\Temp",
        "$env:LOCALAPPDATA\D3DSCache"
    )
    # Vendor shader caches (AMD / NVIDIA / Intel) come from Core\Detect.ps1
    if ($script:RigKitHw -and $script:RigKitHw.CacheTargets) {
        foreach ($ct in @($script:RigKitHw.CacheTargets)) {
            if ((Test-Path -LiteralPath $ct.Path) -and ($targets -notcontains $ct.Path)) { $targets += $ct.Path }
        }
    }
    if (-not $Execute) {
        return "[DRY-RUN] Would inspect/clean temp & shader caches: " + ($targets -join ', ')
    }
    $cleaned = New-Object System.Collections.Generic.List[string]
    foreach ($t in $targets) {
        if (Test-Path -LiteralPath $t) {
            try {
                Get-ChildItem -LiteralPath $t -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                $cleaned.Add("[OK] Cleaned $t")
            } catch {
                $cleaned.Add("[WARN] Partial/Locked $t")
            }
        }
    }
    return ($cleaned -join [Environment]::NewLine)
}

function Show-DiskHealthSummary {
    $r = Get-DiskHealthSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}

function Show-NetworkDeepSnapshot {
    $r = Get-NetworkDeepSnapshot
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}

function Invoke-SafeCacheCleanupMenu {
    Write-Host ""
    Write-Host "[SAFE] Dry-Run Preview:" -ForegroundColor Cyan
    Write-Host (Invoke-SafeCacheCleanup)
    $c = Read-Host "Clean Temp & D3DSCache now? Type YES to execute"
    if ($c -eq 'YES') {
        $r = Invoke-SafeCacheCleanup -Execute
        Write-Host $r -ForegroundColor Green
        return $r
    }
    Write-Host "Cancelled." -ForegroundColor DarkGray
    return "Cache cleanup cancelled."
}
