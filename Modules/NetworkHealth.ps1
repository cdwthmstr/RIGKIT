# Modules/NetworkHealth.ps1 - PASS/FAIL Network Health Card & Adapter Link Check

function Test-TcpPortOpen {
    param(
        [string]$ComputerName,
        [int]$Port,
        [int]$TimeoutMs = 3000
    )
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($ComputerName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }
        $client.EndConnect($iar)
        return $true
    } catch {
        return $false
    } finally {
        try { $client.Close() } catch {}
    }
}

function Invoke-NetworkHealthCard {
    param(
        [string]$DnsTarget = '1.1.1.1',
        [string]$DomainTarget = 'google.com',
        [int]$TcpPort = 443
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: NETWORK HEALTH CARD (PASS / FAIL) ::')

    # 1. Active Adapter & Link Speed
    $adapter = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
    if ($adapter) {
        $lines.Add("[PASS] Active Adapter : $($adapter.Name) ($($adapter.InterfaceDescription)) - Link: $($adapter.LinkSpeed)")
    } else {
        $lines.Add('[FAIL] Active Adapter : No UP network adapter detected')
    }

    # 2. Default Gateway
    $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
    if ($gw -and $gw.NextHop) {
        $gwPing = Test-Connection -ComputerName $gw.NextHop -Count 2 -Quiet -ErrorAction SilentlyContinue
        if ($gwPing) {
            $lines.Add("[PASS] Gateway Reach  : $($gw.NextHop) reachable")
        } else {
            $lines.Add("[FAIL] Gateway Reach  : $($gw.NextHop) timed out")
        }
    } else {
        $lines.Add('[FAIL] Gateway Reach  : No default IPv4 gateway found')
    }

    # 3. IP / DNS Ping
    $ipOk = Test-Connection -ComputerName $DnsTarget -Count 2 -Quiet -ErrorAction SilentlyContinue
    if ($ipOk) {
        $lines.Add("[PASS] IP Ping        : $DnsTarget reachable")
    } else {
        $lines.Add("[FAIL] IP Ping        : $DnsTarget unreachable")
    }

    # 4. DNS Resolution
    try {
        $resolved = Resolve-DnsName -Name $DomainTarget -Type A -ErrorAction Stop | Select-Object -First 1
        $lines.Add("[PASS] DNS Resolve    : $DomainTarget -> $($resolved.IPAddress)")
    } catch {
        $lines.Add("[FAIL] DNS Resolve    : Failed to resolve $DomainTarget")
    }

    # 5. TCP Port Check (bounded 3s timeout so it never hangs forever)
    $tcpOk = Test-TcpPortOpen -ComputerName $DomainTarget -Port $TcpPort -TimeoutMs 3000
    if ($tcpOk) {
        $lines.Add("[PASS] TCP Port       : $DomainTarget`:$TcpPort OPEN")
    } else {
        $lines.Add("[FAIL] TCP Port       : $DomainTarget`:$TcpPort CLOSED/BLOCKED/TIMEOUT")
    }

    return ($lines -join [Environment]::NewLine)
}


function Show-NetworkHealthCard {
    $cfgPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Config\RigKit.config.json'
    $dnsTarget = '1.1.1.1'
    $domainTarget = 'google.com'
    $tcpPort = 443
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($cfg.defaults.dnsTarget) { $dnsTarget = $cfg.defaults.dnsTarget }
            if ($cfg.defaults.domainTarget) { $domainTarget = $cfg.defaults.domainTarget }
            if ($cfg.defaults.tcpPort) { $tcpPort = [int]$cfg.defaults.tcpPort }
        } catch {}
    }
    $report = Invoke-NetworkHealthCard -DnsTarget $dnsTarget -DomainTarget $domainTarget -TcpPort $tcpPort
    Write-Host ""
    Write-Host $report -ForegroundColor Cyan
    return $report
}

# --- rc4 additions: Wi-Fi link quality, proxy check, speed test ---

function Get-WifiLinkSummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: WI-FI LINK QUALITY ::')
    $raw = (netsh wlan show interfaces 2>$null | Out-String)
    if ([string]::IsNullOrWhiteSpace($raw) -or $raw -notmatch 'State\s*:|SSID\s*:') {
        $reason = ($raw -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
        $lines.Add("[INFO] No wireless interface active$(if ($reason) {" ($($reason.Trim()))"} else {''})")
        return ($lines -join [Environment]::NewLine)
    }
    $map = @{
        'Name' = 'SSID'; 'State' = 'State'; 'SSID' = 'SSID'; 'BSSID' = 'BSSID';
        'Network type' = 'Type'; 'Radio type' = 'Radio'; 'Authentication' = 'Auth';
        'Cipher' = 'Cipher'; 'Channel' = 'Channel'; 'Receive rate (Mbps)' = 'RxMbps';
        'Transmit rate (Mbps)' = 'TxMbps'; 'Signal' = 'Signal'; 'Profile' = 'Profile'
    }
    foreach ($line in ($raw -split "`r?`n")) {
        if ($line -match '^\s{4}([^:]+):\s*(.+?)\s*$') {
            $key = $Matches[1].Trim(); $val = $Matches[2].Trim()
            if ($map.ContainsKey($key)) {
                $label = $map[$key]
                if ($key -eq 'Signal' -and $val -match '(\d+)%') {
                    $pct = [int]$Matches[1]
                    $tag = if ($pct -ge 80) { '[PASS]' } elseif ($pct -ge 50) { '[WARN]' } else { '[FAIL]' }
                    $lines.Add("$tag Signal         : $pct%")
                } else {
                    $lines.Add(("    {0,-14}: {1}" -f $label, $val))
                }
            }
        }
    }
    if ($lines.Count -le 1) { $lines.Add('[INFO] Connected, but could not parse interface details.') }
    return ($lines -join [Environment]::NewLine)
}

function Get-ProxySummary {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: PROXY CONFIGURATION ::')
    try {
        $winhttp = (netsh winhttp show proxy 2>$null | Out-String).Trim()
        $lines.Add("--- WinHTTP (system/services) ---")
        $lines.Add($winhttp)
    } catch { $lines.Add('[INFO] WinHTTP proxy query failed') }
    try {
        $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        $auto = $ie.AutoConfigURL
        $proxyEn = $ie.ProxyEnable
        $server = $ie.ProxyServer
        $lines.Add("--- User proxy (IE/WinINet) ---")
        $lines.Add("    ProxyEnable : $proxyEn")
        if ($proxyEn -eq 1 -and $server) { $lines.Add("    ProxyServer : $server") }
        if ($auto) { $lines.Add("    PAC script   : $auto") }
        if (-not $proxyEn -and -not $auto) { $lines.Add('    [PASS] No user proxy configured') }
    } catch { $lines.Add('[INFO] User proxy query failed') }
    return ($lines -join [Environment]::NewLine)
}

function Invoke-DownloadSpeedTest {
    param([int]$Megabytes = 10)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(':: INTERNET SPEED TEST (DOWNLOAD) ::')
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if (-not $curl) {
        $lines.Add('[FAIL] curl.exe not found (needs Windows 10 1803+).')
        return ($lines -join [Environment]::NewLine)
    }
    $bytes = $Megabytes * 1MB
    $url = "https://speed.cloudflare.com/__down?bytes=$bytes"
    $lines.Add("[INFO] Downloading ~$Megabytes MB from Cloudflare speed endpoint...")
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $raw = & curl.exe -s -o NUL -w '%{speed_download}' --max-time 45 $url 2>$null
    $sw.Stop()
    if ($raw -match '^\d+$' -and [double]$raw -gt 0) {
        $bytesPerSec = [double]$raw
        $mbps = [math]::Round(($bytesPerSec * 8) / 1MB, 1)
        $elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        $tag = if ($mbps -ge 100) { '[PASS]' } elseif ($mbps -ge 25) { '[WARN]' } else { '[FAIL]' }
        $lines.Add("$tag Download Speed: $mbps Mbps ($([math]::Round($bytesPerSec/1MB,1)) MB/s in ${elapsed}s)")
    } else {
        $lines.Add('[FAIL] Speed test failed or timed out.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Show-WifiLinkSummary {
    $r = Get-WifiLinkSummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}
function Show-ProxySummary {
    $r = Get-ProxySummary
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}
function Show-DownloadSpeedTest {
    $mb = 10
    $cfgPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Config\RigKit.config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($cfg.defaults.speedTestMB) { $mb = [int]$cfg.defaults.speedTestMB }
        } catch {}
    }
    $r = Invoke-DownloadSpeedTest -Megabytes $mb
    Write-Host ""
    Write-Host $r -ForegroundColor Cyan
    return $r
}
