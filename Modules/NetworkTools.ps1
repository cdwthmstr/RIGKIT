# Modules/NetworkTools.ps1 - expanded Network & Ping Center workbench
#
# Read-only diagnostics: batch TCP port probe, live TTL traceroute, CIDR/list
# batch ping, forward/reverse DNS with a custom server, DNS resolver/egress
# check, HTTP/HTTPS probe, MTU discovery, ARP/routing view, subnet calculator,
# offline MAC vendor lookup.
# Network-changing helpers (DHCP release/renew, gateway browser launch) keep a
# preview/dry-run path and require explicit confirmation in the menu.
# Windows PowerShell 5.1 only. No external modules, binaries, or telemetry.

if (-not (Get-Variable -Name NetToolsRoot -Scope Script -ErrorAction SilentlyContinue)) {
    $script:NetToolsRoot = Split-Path -Parent $PSScriptRoot
}

function Get-NetToolConfigPath {
    return (Join-Path $script:NetToolsRoot 'Config\RigKit.config.json')
}

function Get-NetToolConfigDefault {
    param([string]$Name, $Default = $null)
    $path = Get-NetToolConfigPath
    if (-not (Test-Path -LiteralPath $path)) { return $Default }
    try {
        $cfg = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        if ($cfg -and $cfg.defaults) {
            $p = $cfg.defaults.PSObject.Properties[$Name]
            if ($p -and $null -ne $p.Value -and [string]$p.Value -ne '') { return $p.Value }
        }
    } catch {}
    return $Default
}

function Write-NetToolLog {
    param([string]$Message)
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log $Message }
}

# ------------------------------------------------------------------------------
# VALIDATION + IPv4 MATH
# ------------------------------------------------------------------------------
function ConvertTo-NetCleanHost {
    param([string]$Value)
    $s = ([string]$Value).Trim()
    if (-not $s) { throw 'Target is empty.' }
    if ($s -match '^[A-Za-z][A-Za-z0-9+.-]*://') {
        try { $s = ([System.Uri]$s).Host } catch { throw "Invalid target '$Value'." }
    }
    if ($s -match '[\s/\\]') { throw "Invalid target '$Value'. Use a hostname or IP address only." }
    if ($s.StartsWith('-')) { throw "Invalid target '$Value'." }
    if ($s.Length -gt 253) { throw 'Target is too long.' }

    $ipObj = $null
    if ($s -match '^[0-9.]+$') {
        $null = ConvertTo-NetIPv4Number -Address $s
        return $s
    }
    if ($s.Contains(':')) {
        if ([System.Net.IPAddress]::TryParse($s, [ref]$ipObj) -and $ipObj.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
            return $s
        }
        throw "Invalid IPv6 address '$Value'."
    }
    if ($s -notmatch '^[A-Za-z0-9]([A-Za-z0-9\-\.]{0,251}[A-Za-z0-9])?$' -or $s.Contains('..')) {
        throw "Invalid hostname or IP address '$Value'."
    }
    return $s
}

function ConvertTo-NetIPv4Number {
    param([string]$Address)
    $m = [regex]::Match(([string]$Address).Trim(), '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
    if (-not $m.Success) { throw "Invalid IPv4 address '$Address'." }
    $nums = @([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value, [int]$m.Groups[4].Value)
    foreach ($n in $nums) {
        if ($n -lt 0 -or $n -gt 255) { throw "Invalid IPv4 address '$Address'." }
    }
    return ([uint64]$nums[0] * 16777216 + [uint64]$nums[1] * 65536 + [uint64]$nums[2] * 256 + [uint64]$nums[3])
}

function ConvertFrom-NetIPv4Number {
    param([uint64]$Number)
    if ($Number -gt [uint64]4294967295) { throw 'IPv4 number out of range.' }
    $a = [int](($Number -shr 24) -band 255)
    $b = [int](($Number -shr 16) -band 255)
    $c = [int](($Number -shr 8) -band 255)
    $d = [int]($Number -band 255)
    return "$a.$b.$c.$d"
}

function Test-NetMulticastIPv4 {
    param([string]$Address)
    try {
        $n = ConvertTo-NetIPv4Number -Address $Address
        $first = [int](($n -shr 24) -band 255)
        if ($first -ge 224 -and $first -le 239) { return $true }
        if ($Address -eq '255.255.255.255') { return $true }
    } catch {}
    return $false
}

function ConvertTo-NetPortList {
    param([string]$PortsText, [int]$MaxPorts = 64)
    $s = ([string]$PortsText).Trim()
    if (-not $s) { throw 'Port list is empty.' }
    if ($MaxPorts -lt 1) { $MaxPorts = 1 }
    if ($MaxPorts -gt 256) { $MaxPorts = 256 }
    $tokens = @([regex]::Split($s, '[\s,;]+') | Where-Object { $_ -ne '' })
    if ($tokens.Count -eq 0) { throw 'Port list is empty.' }
    $ports = New-Object System.Collections.Generic.List[int]
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($tok in $tokens) {
        $start = 0; $end = 0
        if ($tok -match '^(\d{1,5})\s*-\s*(\d{1,5})$') {
            $start = [int]$Matches[1]; $end = [int]$Matches[2]
        } elseif ($tok -match '^\d{1,5}$') {
            $start = [int]$tok; $end = $start
        } else {
            throw "Invalid port '$tok'. Use 80,443 or ranges like 8000-8010."
        }
        if ($start -lt 1 -or $start -gt 65535 -or $end -lt 1 -or $end -gt 65535) {
            throw "Port out of range in '$tok' (valid 1-65535)."
        }
        if ($end -lt $start) { throw "Invalid port range '$tok' (end is lower than start)." }
        for ($p = $start; $p -le $end; $p++) {
            if ($seen.Add($p)) {
                if ($ports.Count -ge $MaxPorts) { throw "Too many ports; maximum is $MaxPorts." }
                $ports.Add($p)
            }
        }
    }
    return @($ports.ToArray())
}

function ConvertTo-NetTargetList {
    param([string]$InputText, [int]$MaxTargets = 512)
    $s = ([string]$InputText).Trim()
    if (-not $s) { throw 'Target list is empty.' }
    if ($MaxTargets -lt 1) { $MaxTargets = 1 }
    if ($MaxTargets -gt 1024) { $MaxTargets = 1024 }
    $tokens = @([regex]::Split($s, '[\s,;]+') | Where-Object { $_ -ne '' })
    if ($tokens.Count -eq 0) { throw 'Target list is empty.' }
    $list = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($tok in $tokens) {
        if ($tok -match '^([^/]+)/(\d{1,2})$') {
            $ipText = $Matches[1].Trim(); $prefix = [int]$Matches[2]
            if ($prefix -lt 0 -or $prefix -gt 32) { throw "Invalid CIDR prefix in '$tok' (valid 0-32)." }
            $ipNum = ConvertTo-NetIPv4Number -Address $ipText
            $total = [uint64]1 -shl (32 - $prefix)
            if ($prefix -eq 0) { $mask = [uint64]0 } else { $mask = ([uint64]4294967295 -shl (32 - $prefix)) -band [uint64]4294967295 }
            $network = $ipNum -band $mask
            $count = if ($prefix -le 30) { $total - 2 } else { $total }
            if (([uint64]$list.Count + $count) -gt [uint64]$MaxTargets) {
                throw "CIDR '$tok' expands to $count host(s), which exceeds the $MaxTargets target limit."
            }
            if ($prefix -le 30) { $start = $network + 1; $end = $network + $total - 2 }
            else { $start = $network; $end = $network + $total - 1 }
            for ($n = $start; $n -le $end; $n++) {
                $ip = ConvertFrom-NetIPv4Number -Number $n
                if ($seen.Add($ip)) { $list.Add($ip) }
            }
            continue
        }

        if ($tok -match '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})-(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$') {
            $startNum = ConvertTo-NetIPv4Number -Address $Matches[1]
            $endNum = ConvertTo-NetIPv4Number -Address $Matches[2]
            if ($endNum -lt $startNum) { throw "Invalid range '$tok' (end is lower than start)." }
            $count = $endNum - $startNum + 1
            if (([uint64]$list.Count + $count) -gt [uint64]$MaxTargets) { throw "Range '$tok' exceeds the $MaxTargets target limit." }
            for ($n = $startNum; $n -le $endNum; $n++) {
                $ip = ConvertFrom-NetIPv4Number -Number $n
                if ($seen.Add($ip)) { $list.Add($ip) }
            }
            continue
        }

        if ($tok -match '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})-(\d{1,3})$') {
            $base = "$($Matches[1]).$($Matches[2]).$($Matches[3])"
            $startNum = ConvertTo-NetIPv4Number -Address "$base.$($Matches[4])"
            $endNum = ConvertTo-NetIPv4Number -Address "$base.$($Matches[5])"
            if ($endNum -lt $startNum) { throw "Invalid range '$tok' (end is lower than start)." }
            $count = $endNum - $startNum + 1
            if (([uint64]$list.Count + $count) -gt [uint64]$MaxTargets) { throw "Range '$tok' exceeds the $MaxTargets target limit." }
            for ($n = $startNum; $n -le $endNum; $n++) {
                $ip = ConvertFrom-NetIPv4Number -Number $n
                if ($seen.Add($ip)) { $list.Add($ip) }
            }
            continue
        }

        $hostName = ConvertTo-NetCleanHost -Value $tok
        if ($seen.Add($hostName)) {
            if ($list.Count -ge $MaxTargets) { throw "Too many targets; maximum is $MaxTargets." }
            $list.Add($hostName)
        }
    }
    if ($list.Count -eq 0) { throw 'No targets to probe.' }
    return @($list.ToArray())
}

# ------------------------------------------------------------------------------
# BATCH TCP PORT PROBE
# ------------------------------------------------------------------------------
function Invoke-NetBatchTcpProbe {
    param(
        [string]$Target,
        [string]$PortsText,
        [int]$TimeoutMs = 800,
        [int]$MaxPorts = 64
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $results = @()
    $report = [ordered]@{
        Ok = $false; Error = ''; Target = ''; Ports = @(); Results = @()
        Lines = @(); OpenCount = 0; Total = 0
    }
    try {
        $cleanTarget = ConvertTo-NetCleanHost -Value $Target
        $report.Target = $cleanTarget
        $timeout = [Math]::Max(100, [Math]::Min(10000, $TimeoutMs))
        $ports = @(ConvertTo-NetPortList -PortsText $PortsText -MaxPorts $MaxPorts)
        $report.Ports = @($ports)
        $report.Total = $ports.Count
        $lines.Add(":: BATCH TCP PORT PROBE ($cleanTarget, $($ports.Count) port(s), ${timeout} ms each) ::")
        $probeResults = @()
        foreach ($p in $ports) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $open = $false
            if (Get-Command Test-TcpPortOpen -ErrorAction SilentlyContinue) {
                $open = Test-TcpPortOpen -ComputerName $cleanTarget -Port $p -TimeoutMs $timeout
            } else {
                $client = New-Object System.Net.Sockets.TcpClient
                try {
                    $iar = $client.BeginConnect($cleanTarget, $p, $null, $null)
                    if ($iar.AsyncWaitHandle.WaitOne($timeout, $false)) { $client.EndConnect($iar); $open = $true }
                } catch {} finally { try { $client.Close() } catch {} }
            }
            $sw.Stop()
            $ms = [int][Math]::Round($sw.Elapsed.TotalMilliseconds)
            $probeResults += [pscustomobject]@{ Port = $p; Open = $open; Ms = $ms }
            if ($open) {
                $report.OpenCount++
                $lines.Add(("[OPEN]   {0,-5}  {1,5} ms" -f $p, $ms))
            } else {
                $lines.Add(("[CLOSED] {0,-5}  {1,5} ms" -f $p, $ms))
            }
        }
        $lines.Add('---')
        if ($report.OpenCount -gt 0) {
            $openPorts = @($probeResults | Where-Object { $_.Open } | ForEach-Object { $_.Port })
            $lines.Add("[INFO] Open ports: " + ($openPorts -join ', '))
        } else {
            $lines.Add('[INFO] No open ports found in the requested list.')
        }
        $lines.Add("[INFO] Closed means closed, filtered, or timed out within ${timeout} ms.")
        $report.Ok = $true
        $report.Results = @($probeResults)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# CIDR / LIST BATCH PING
# ------------------------------------------------------------------------------
function Get-NetBatchPingResults {
    param(
        [string[]]$Targets,
        [int]$TimeoutMs = 1000,
        [int]$BatchSize = 32,
        [int]$MaxTargets = 512
    )
    $list = @($Targets | Where-Object { $_ })
    if ($list.Count -eq 0) { throw 'No targets to ping.' }
    if ($list.Count -gt $MaxTargets) { throw "Too many targets; maximum is $MaxTargets." }
    $timeout = [Math]::Max(100, [Math]::Min(10000, $TimeoutMs))
    $batch = [Math]::Max(1, [Math]::Min(64, $BatchSize))
    $results = New-Object System.Collections.Generic.List[object]

    for ($offset = 0; $offset -lt $list.Count; $offset += $batch) {
        $last = [Math]::Min($offset + $batch - 1, $list.Count - 1)
        $chunk = @($list[$offset..$last])
        $entries = New-Object System.Collections.Generic.List[object]
        foreach ($target in $chunk) {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $entry = [pscustomobject]@{ Target = $target; Ping = $ping; Task = $null; Error = $null }
            try { $entry.Task = $ping.SendPingAsync($target, $timeout) }
            catch { $entry.Error = $_.Exception.Message }
            $entries.Add($entry)
        }
        $tasks = @($entries | Where-Object { $_.Task } | ForEach-Object { $_.Task })
        if ($tasks.Count -gt 0) {
            try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tasks, ($timeout + 1000)) } catch {}
        }
        foreach ($e in $entries) {
            $success = $false; $status = 'Error'; $addr = ''; $ms = $null
            if ($e.Error) {
                $status = 'Error'
            } elseif (-not $e.Task -or -not $e.Task.IsCompleted) {
                $status = 'TimedOut'
            } elseif ($e.Task.IsFaulted) {
                $status = 'Error'
            } else {
                try {
                    $reply = $e.Task.Result
                    $status = [string]$reply.Status
                    if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $success = $true
                        $addr = [string]$reply.Address
                        $ms = [int]$reply.RoundtripTime
                    }
                } catch { $status = 'Error' }
            }
            $results.Add([pscustomobject]@{
                Target = $e.Target; Success = $success; Status = $status
                Address = $addr; RoundtripMs = $ms; Error = $e.Error
            })
            try { $e.Ping.Dispose() } catch {}
        }
    }
    return @($results.ToArray())
}

function Invoke-NetBatchPing {
    param(
        [string]$InputText = '',
        [string[]]$Targets = $null,
        [int]$TimeoutMs = 1000,
        [int]$MaxTargets = 512
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Targets = @(); Results = @(); Lines = @()
        Total = 0; Reachable = 0; Unreachable = 0
    }
    try {
        if ($Targets -and @($Targets).Count -gt 0) {
            $list = @($Targets | Where-Object { $_ })
            if ($list.Count -gt $MaxTargets) { throw "Too many targets; maximum is $MaxTargets." }
        } else {
            $list = @(ConvertTo-NetTargetList -InputText $InputText -MaxTargets $MaxTargets)
        }
        if ($list.Count -eq 0) { throw 'No targets to ping.' }
        $timeout = [Math]::Max(100, [Math]::Min(10000, $TimeoutMs))
        $results = @(Get-NetBatchPingResults -Targets $list -TimeoutMs $timeout -MaxTargets $MaxTargets)
        $reachable = 0
        $lines.Add(":: BATCH PING ($($list.Count) target(s), ${timeout} ms timeout) ::")
        foreach ($r in $results) {
            if ($r.Success) {
                $reachable++
                $lines.Add(("[PASS] {0,-26} {1,-20} {2,4} ms" -f $r.Target, $r.Address, $r.RoundtripMs))
            } else {
                $lines.Add(("[FAIL] {0,-26} {1}" -f $r.Target, $r.Status))
            }
        }
        $report.Targets = @($list)
        $report.Results = @($results)
        $report.Total = $list.Count
        $report.Reachable = $reachable
        $report.Unreachable = $list.Count - $reachable
        $lines.Add('---')
        $lines.Add("[INFO] Reachable: $($report.Reachable) / $($report.Total) | No reply: $($report.Unreachable)")
        $lines.Add('[INFO] ICMP may be blocked by the host, VPN, or router firewall even when it is online.')
        $report.Ok = $true
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# LIVE TRACEROUTE (TTL PROBES, STREAMS EACH HOP)
# ------------------------------------------------------------------------------
function Invoke-NetLiveTraceroute {
    param(
        [string]$Target,
        [int]$MaxHops = 20,
        [int]$TimeoutMs = 1000,
        [scriptblock]$OnHop = $null,
        [switch]$ResolveNames
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Target = ''; Hops = 0; Reached = $false; Lines = @()
    }
    try {
        $cleanTarget = ConvertTo-NetCleanHost -Value $Target
        $report.Target = $cleanTarget
        $hopsLimit = [Math]::Max(1, [Math]::Min(30, $MaxHops))
        $timeout = [Math]::Max(200, [Math]::Min(5000, $TimeoutMs))
        $lines.Add(":: LIVE TRACEROUTE ($cleanTarget, max $hopsLimit hop(s), ${timeout} ms per probe) ::")
        if ($OnHop) { & $OnHop $lines[$lines.Count - 1] }
        for ($ttl = 1; $ttl -le $hopsLimit; $ttl++) {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $line = ''
            $reached = $false
            try {
                $options = New-Object System.Net.NetworkInformation.PingOptions($ttl, $false)
                $reply = $ping.Send($cleanTarget, $timeout, [byte[]](32), $options)
                $status = [string]$reply.Status
                if ($status -eq 'TtlExpired' -or $status -eq 'TimeToLiveExpired' -or $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $addr = [string]$reply.Address
                    $ms = [int]$reply.RoundtripTime
                    $name = ''
                    if ($ResolveNames -and $addr -and $addr -ne '0.0.0.0') {
                        try {
                            $ptr = Resolve-DnsName -Name $addr -Type PTR -QuickTimeout -ErrorAction Stop | Where-Object { $_.NameHost } | Select-Object -First 1
                            if ($ptr) { $name = " ($($ptr.NameHost))" }
                        } catch {}
                    }
                    if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $reached = $true
                        $line = ("{0,2}  {1,4} ms  {2}{3}  [destination]" -f $ttl, $ms, $addr, $name)
                    } else {
                        $line = ("{0,2}  {1,4} ms  {2}{3}" -f $ttl, $ms, $addr, $name)
                    }
                } else {
                    $line = ("{0,2}  *       {1}" -f $ttl, $status)
                }
            } catch {
                $line = ("{0,2}  *       probe error: {1}" -f $ttl, $_.Exception.Message)
            } finally {
                try { $ping.Dispose() } catch {}
            }
            $lines.Add($line)
            $report.Hops = $ttl
            if ($OnHop) { & $OnHop $line }
            if ($reached) { $report.Reached = $true; break }
        }
        $lines.Add('---')
        if ($report.Reached) { $lines.Add('[INFO] Destination reached in ' + $report.Hops + ' hop(s).') }
        else { $lines.Add("[INFO] Did not reach destination within $hopsLimit hop(s). Some routers drop TTL probes silently.") }
        $report.Ok = $true
        $report.Lines = @($lines.ToArray())
        if ($OnHop) { & $OnHop $lines[$lines.Count - 2]; & $OnHop $lines[$lines.Count - 1] }
    } catch {
        $report.Error = $_.Exception.Message
        $msg = "[FAIL] $($report.Error)"
        $lines.Add($msg)
        $report.Lines = @($lines.ToArray())
        if ($OnHop) { & $OnHop $msg }
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# DNS FORWARD / REVERSE + CUSTOM SERVER
# ------------------------------------------------------------------------------
function Resolve-NetDnsServerAddress {
    param([string]$Server)
    $s = ([string]$Server).Trim()
    if (-not $s) { return $null }
    $ipObj = $null
    if ([System.Net.IPAddress]::TryParse($s, [ref]$ipObj)) { return $ipObj.ToString() }
    try {
        $addrs = @([System.Net.Dns]::GetHostAddresses($s) | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork })
        if ($addrs.Count -gt 0) { return $addrs[0].IPAddressToString }
        $all = @([System.Net.Dns]::GetHostAddresses($s))
        if ($all.Count -gt 0) { return $all[0].IPAddressToString }
    } catch {}
    throw "Could not resolve DNS server '$Server' to an IP address."
}

function Format-NetDnsRecordLine {
    param($Record)
    if (-not $Record) { return $null }
    $type = [string]$Record.Type
    $name = [string]$Record.Name
    $ttl = if ($null -ne $Record.TTL) { [string]$Record.TTL } else { 'n/a' }
    switch ($type.ToUpperInvariant()) {
        'A'      { if ($Record.IPAddress) { return "[OK] $name  A  $($Record.IPAddress)  TTL $ttl" } }
        'AAAA'   { if ($Record.IPAddress) { return "[OK] $name  AAAA  $($Record.IPAddress)  TTL $ttl" } }
        'CNAME'  { if ($Record.NameHost) { return "[OK] $name  CNAME  $($Record.NameHost)  TTL $ttl" } }
        'PTR'    { if ($Record.NameHost) { return "[OK] $name  PTR  $($Record.NameHost)  TTL $ttl" } }
        'NS'     { if ($Record.NameHost) { return "[OK] $name  NS  $($Record.NameHost)  TTL $ttl" } }
        'MX'     { if ($Record.NameExchange) { return "[OK] $name  MX  preference $($Record.Preference)  $($Record.NameExchange)  TTL $ttl" } }
        'TXT'    { $txt = @($Record.Strings) -join ''; if ($txt) { return "[OK] $name  TXT  `"$txt`"  TTL $ttl" } }
        'SOA'    { if ($Record.PrimaryServer) { return "[OK] $name  SOA  primary $($Record.PrimaryServer)  TTL $ttl" } }
        default  {
            if ($Record.IPAddress) { return "[OK] $name  $type  $($Record.IPAddress)  TTL $ttl" }
            if ($Record.NameHost) { return "[OK] $name  $type  $($Record.NameHost)  TTL $ttl" }
            if ($Record.NameExchange) { return "[OK] $name  $type  $($Record.NameExchange)  TTL $ttl" }
        }
    }
    return $null
}

function Resolve-NetDnsQuery {
    param(
        [string]$Name,
        [string]$Type = 'Auto',
        [string]$Server = ''
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Name = ''; Type = ''; Server = ''; Records = @(); Lines = @()
    }
    try {
        $n = ([string]$Name).Trim()
        if (-not $n) { throw 'Domain or IP is empty.' }
        if ($n -match '^[A-Za-z][A-Za-z0-9+.-]*://') {
            try { $n = ([System.Uri]$n).Host } catch { throw "Invalid domain or IP '$Name'." }
        }
        $allowed = @('A','AAAA','CNAME','MX','NS','PTR','TXT','SOA')
        $qtype = ([string]$Type).Trim().ToUpperInvariant()
        if (-not $qtype -or $qtype -eq 'AUTO') {
            $isIp = $false
            $ipObj = $null
            if ([System.Net.IPAddress]::TryParse($n, [ref]$ipObj)) { $isIp = $true }
            if ($isIp) { $qtype = 'PTR' } else { $qtype = 'A' }
        }
        if ($allowed -notcontains $qtype) { throw "Unsupported query type '$Type'. Use Auto, A, AAAA, CNAME, MX, NS, PTR, TXT, or SOA." }
        if ($qtype -eq 'PTR') {
            $ipObj = $null
            if (-not [System.Net.IPAddress]::TryParse($n, [ref]$ipObj)) { throw "PTR lookup needs an IP address, got '$Name'." }
        } else {
            $n = ConvertTo-NetCleanHost -Value $n
        }
        $serverIp = Resolve-NetDnsServerAddress -Server $Server
        $serverLabel = if ($serverIp) { $serverIp } else { 'System resolver' }
        $report.Name = $n; $report.Type = $qtype; $report.Server = $serverLabel
        $lines.Add(":: DNS QUERY ($n, type $qtype, server $serverLabel) ::")
        $params = @{ Name = $n; Type = $qtype; ErrorAction = 'Stop' }
        if ($serverIp) { $params.Server = $serverIp }
        $records = @(Resolve-DnsName @params)
        $shown = New-Object System.Collections.Generic.List[string]
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($rec in $records) {
            if (-not $rec) { continue }
            $rt = [string]$rec.Type
            if (-not $rt) { continue }
            if ($rt -eq 'SOA' -and $qtype -ne 'SOA') { continue }
            $line = Format-NetDnsRecordLine -Record $rec
            if ($line -and $seen.Add($line)) {
                $shown.Add($line)
                $lines.Add($line)
            }
        }
        if ($shown.Count -eq 0) {
            $lines.Add("[INFO] Query succeeded, but no $qtype record matched the filter.")
        } else {
            $lines.Add("[INFO] $($shown.Count) record(s) returned by $serverLabel.")
        }
        $report.Ok = $true
        $report.Records = @($records)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        if ($report.Name -and $report.Type) {
            $lines.Add(":: DNS QUERY ($($report.Name), type $($report.Type), server $($report.Server)) ::")
        }
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# DNS LEAK / RESOLVER CHECK
# ------------------------------------------------------------------------------
function Get-NetDnsProviderName {
    param([string]$ServerAddress)
    $s = ([string]$ServerAddress).Trim()
    if (-not $s) { return 'Unknown' }
    $ipObj = $null
    $isIp = [System.Net.IPAddress]::TryParse($s, [ref]$ipObj)
    if ($s -eq '127.0.0.1' -or $s -eq '::1') { return 'Local resolver / proxy' }
    $known = @{
        '1.1.1.1' = 'Cloudflare'; '1.0.0.1' = 'Cloudflare'
        '8.8.8.8' = 'Google'; '8.8.4.4' = 'Google'
        '9.9.9.9' = 'Quad9'; '149.112.112.112' = 'Quad9'
        '208.67.222.222' = 'OpenDNS'; '208.67.220.220' = 'OpenDNS'
        '94.140.14.14' = 'AdGuard'; '94.140.15.15' = 'AdGuard'
        '94.140.16.16' = 'AdGuard'; '94.140.17.16' = 'AdGuard'
        '76.76.2.0' = 'Control D'; '76.76.10.0' = 'Control D'
    }
    if ($known.ContainsKey($s)) { return $known[$s] }
    if ($isIp -and $ipObj.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
        try {
            $n = ConvertTo-NetIPv4Number -Address $s
            $a = [int](($n -shr 24) -band 255); $b = [int](($n -shr 16) -band 255)
            if ($a -eq 10 -or ($a -eq 172 -and $b -ge 16 -and $b -le 31) -or ($a -eq 192 -and $b -eq 168) -or ($a -eq 169 -and $b -eq 254)) {
                return 'Router / LAN DNS'
            }
        } catch {}
        return 'Public / other DNS'
    }
    if ($isIp -and $ipObj.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
        $low = $s.ToLowerInvariant()
        if ($low.StartsWith('fe80:') -or $low.StartsWith('fc') -or $low.StartsWith('fd')) { return 'Router / LAN DNS' }
        return 'Public / other DNS'
    }
    return 'Unknown'
}

function Test-NetVpnLikeAdapter {
    param($Adapter)
    if (-not $Adapter) { return $false }
    $text = "$($Adapter.Name) $($Adapter.InterfaceDescription)"
    return ($text -match '(?i)(\bvpn\b|wireguard|wintun|tailscale|zerotier|openvpn|anyconnect|globalprotect|hamachi|radmin|tap-windows|tun\d|sangfor|softether)')
}

function Get-NetDnsServerInventory {
    $inventory = New-Object System.Collections.Generic.List[object]
    $allUp = @()
    try { $allUp = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' }) } catch { $allUp = @() }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ad in $allUp) {
        $isPhysical = $true
        try { if ($ad.PSObject.Properties['Virtual'] -and $ad.Virtual) { $isPhysical = $false } } catch {}
        $vpnLike = Test-NetVpnLikeAdapter -Adapter $ad
        if (-not $isPhysical -and -not $vpnLike) { continue }
        $servers = @()
        try {
            $servers = @(Get-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ServerAddresses)
        } catch { $servers = @() }
        $servers = @($servers | Where-Object { $_ } | Select-Object -Unique)
        foreach ($srv in $servers) {
            $key = "$($ad.ifIndex)|$srv"
            if (-not $seen.Add($key)) { continue }
            $inventory.Add([pscustomobject]@{
                InterfaceAlias = [string]$ad.Name
                InterfaceIndex = [int]$ad.ifIndex
                InterfaceDescription = [string]$ad.InterfaceDescription
                ServerAddress = [string]$srv
                Provider = (Get-NetDnsProviderName -ServerAddress ([string]$srv))
                IsVirtual = (-not $isPhysical)
                IsVpnLike = $vpnLike
            })
        }
    }
    return @($inventory.ToArray())
}

function Get-NetDnsEgressFromAnswer {
    param($Records)
    $ips = New-Object System.Collections.Generic.List[string]
    foreach ($rec in @($Records)) {
        if (-not $rec) { continue }
        if ($rec.IPAddress) {
            $ip = [string]$rec.IPAddress
            if ($ip -match '^\d{1,3}(\.\d{1,3}){3}$' -and $ips -notcontains $ip) { $ips.Add($ip) }
        }
        if ($rec.Strings) {
            $txt = (@($rec.Strings) -join ' ')
            foreach ($m in [regex]::Matches($txt, '\b\d{1,3}(?:\.\d{1,3}){3}\b')) {
                $ip = $m.Value
                if ($ips -notcontains $ip) { $ips.Add($ip) }
            }
        }
    }
    return @($ips.ToArray())
}

function Get-NetSystemResolverEgress {
    param([int]$QuickTimeoutMs = 3000)
    $result = [ordered]@{ Egress = @(); Source = ''; Error = '' }
    try {
        $r = @(Resolve-DnsName -Name 'whoami.akamai.net' -Type A -ErrorAction Stop)
        $ips = @(Get-NetDnsEgressFromAnswer -Records $r)
        if ($ips.Count -gt 0) {
            $result.Egress = @($ips); $result.Source = 'whoami.akamai.net'
            return [pscustomobject]$result
        }
    } catch {}
    try {
        $r = @(Resolve-DnsName -Name 'o-o.myaddr.l.google.com' -Type TXT -ErrorAction Stop)
        $ips = @(Get-NetDnsEgressFromAnswer -Records $r)
        if ($ips.Count -gt 0) {
            $result.Egress = @($ips); $result.Source = 'o-o.myaddr.l.google.com'
            return [pscustomobject]$result
        }
    } catch {}
    $result.Error = 'Could not read resolver egress IP (DNS probe blocked or offline).'
    return [pscustomobject]$result
}

function Get-NetDnsDirectEgress {
    param([string]$ServerAddress)
    $result = [ordered]@{ Server = $ServerAddress; Egress = @(); Error = ''; Ms = $null }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $r = @(Resolve-DnsName -Name 'whoami.akamai.net' -Type A -Server $ServerAddress -DnsOnly -QuickTimeout -ErrorAction Stop)
        $ips = @(Get-NetDnsEgressFromAnswer -Records $r)
        if ($ips.Count -eq 0) { throw 'No answer' }
        $result.Egress = @($ips)
    } catch {
        try {
            $r = @(Resolve-DnsName -Name 'o-o.myaddr.l.google.com' -Type TXT -Server $ServerAddress -DnsOnly -QuickTimeout -ErrorAction Stop)
            $ips = @(Get-NetDnsEgressFromAnswer -Records $r)
            if ($ips.Count -eq 0) { throw 'No answer' }
            $result.Egress = @($ips)
        } catch {
            $result.Error = $_.Exception.Message
        }
    }
    $sw.Stop()
    $result.Ms = [int][Math]::Round($sw.Elapsed.TotalMilliseconds)
    return [pscustomobject]$result
}

function Get-NetDnsLeakReport {
    param([string]$ProbeDomain = 'whoami.akamai.net')
    $lines = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Lines = @(); Warnings = @(); Match = $false
        SystemEgress = @(); Configured = @(); Direct = @(); Summary = ''
    }
    try {
        $inventory = @(Get-NetDnsServerInventory)
        $adapters = @()
        try { $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }) } catch {}
        $vpnAdapters = @($adapters | Where-Object { Test-NetVpnLikeAdapter -Adapter $_ })
        $physicalAdapters = @($adapters | Where-Object { -not ($_.PSObject.Properties['Virtual'] -and $_.Virtual) })

        $lines.Add(':: DNS LEAK / RESOLVER CHECK ::')
        $lines.Add("[INFO] Checking configured DNS servers and resolver egress with $ProbeDomain.")
        $lines.Add('--- Active DNS configuration (physical + VPN-like adapters) ---')
        if ($inventory.Count -eq 0) {
            $lines.Add('[INFO] No explicit DNS server addresses reported on active adapters (DHCP/auto or IPv6-only DNS).')
        } else {
            foreach ($grp in ($inventory | Group-Object InterfaceAlias)) {
                $parts = @($grp.Group | ForEach-Object { "$($_.ServerAddress) [$($_.Provider)]" })
                $lines.Add("  $($grp.Name) : " + ($parts -join ', '))
            }
        }

        $lines.Add('--- Resolver egress results ---')
        $system = Get-NetSystemResolverEgress
        $systemIps = @($system.Egress)
        $report.SystemEgress = @($systemIps)
        if ($systemIps.Count -gt 0) {
            $lines.Add("  System resolver -> $($systemIps -join ', ')  (source: $($system.Source))")
        } else {
            $lines.Add('[WARN] System resolver egress could not be measured.')
            $warnings.Add($system.Error)
        }

        $uniqueServers = @($inventory | Group-Object ServerAddress | ForEach-Object { $_.Name })
        $directResults = @()
        $directIps = New-Object System.Collections.Generic.List[string]
        foreach ($srv in $uniqueServers) {
            $d = Get-NetDnsDirectEgress -ServerAddress $srv
            $directResults += $d
            $provider = Get-NetDnsProviderName -ServerAddress $srv
            if ($d.Egress.Count -gt 0) {
                foreach ($ip in $d.Egress) { if (-not $directIps.Contains($ip)) { $directIps.Add($ip) } }
                $lines.Add("  Direct $srv [$provider] -> $($d.Egress -join ', ')  ($($d.Ms) ms)")
            } else {
                $lines.Add("[INFO] Direct $srv [$provider] -> no reply ($($d.Error))")
            }
        }
        $report.Configured = @($inventory)
        $report.Direct = @($directResults)

        $match = $false
        if ($systemIps.Count -gt 0 -and $directIps.Count -gt 0) {
            foreach ($ip in $systemIps) { if ($directIps.Contains($ip)) { $match = $true; break } }
        }
        $report.Match = $match

        $lines.Add('--- Checks ---')
        if ($match) {
            $lines.Add('[PASS] System resolver egress matches at least one configured DNS server.')
        } elseif ($systemIps.Count -eq 0 -or $directIps.Count -eq 0) {
            $lines.Add('[INFO] Could not compare system resolver with configured DNS servers.')
        } else {
            $lines.Add('[WARN] System resolver egress differs from every configured DNS server.')
            $warnings.Add('System resolver egress differs from configured DNS servers (possible VPN/proxy DNS, split tunnel, or leak).')
        }

        $uniqueConfigs = @($inventory | Group-Object { ($_.Group | ForEach-Object { $_.ServerAddress } | Sort-Object) -join ',' } | ForEach-Object { $_.Name })
        if ($uniqueConfigs.Count -gt 1) {
            $lines.Add('[WARN] Multiple active DNS configurations found across adapters; DNS may leave through a different adapter.')
            $warnings.Add('Multiple active DNS configurations across adapters; check VPN split tunnel or multi-homing.')
        }

        $vpnPhysicalDns = @($physicalAdapters | ForEach-Object {
            $idx = $_.ifIndex
            Get-DnsClientServerAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ServerAddresses
        } | Where-Object { $_ } | Select-Object -Unique)
        if ($vpnAdapters.Count -gt 0) {
            $vpnDns = @($inventory | Where-Object { $_.IsVpnLike } | ForEach-Object { $_.ServerAddress } | Select-Object -Unique)
            if ($vpnDns.Count -eq 0 -and $vpnPhysicalDns.Count -gt 0) {
                $lines.Add('[WARN] VPN-like adapter is up with no DNS server; physical adapter DNS is still active (possible DNS leak).')
                $warnings.Add('VPN-like adapter has no DNS server while physical DNS is active.')
            } elseif ($vpnDns.Count -gt 0 -and $vpnPhysicalDns.Count -gt 0) {
                $sameDns = (@($vpnDns | Sort-Object) -join ',') -eq (@($vpnPhysicalDns | Sort-Object) -join ',')
                if (-not $sameDns) {
                    $lines.Add('[INFO] VPN-like adapter is up with its own DNS set; verify your VPN client expects split DNS.')
                } else {
                    $lines.Add('[PASS] VPN-like adapter and physical adapter share the same DNS servers.')
                }
            }
        } else {
            $lines.Add('[INFO] No VPN-like adapter detected; system resolver is the normal path.')
        }

        if (@($inventory | Where-Object { $_.Provider -eq 'Local resolver / proxy' }).Count -gt 0) {
            $lines.Add('[INFO] Local resolver detected (127.0.0.1/::1); result depends on its upstream forwarding rules.')
        }
        if (@($inventory | Where-Object { $_.Provider -eq 'Router / LAN DNS' }).Count -gt 0) {
            $lines.Add('[INFO] Router / LAN DNS is in use; egress is normally your router or ISP resolver.')
        }
        try {
            $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
            if ($ie.ProxyEnable -eq 1 -and $ie.ProxyServer) {
                $lines.Add("[INFO] User HTTP proxy is enabled ($($ie.ProxyServer)); DNS still follows adapter settings unless the proxy tunnels DNS.")
            }
        } catch {}
        $lines.Add('---')
        $lines.Add('[INFO] Read-only check: compares resolver egress with configured DNS. It is not a browser WebRTC leak test.')
        $report.Warnings = @($warnings.ToArray())
        if ($warnings.Count -eq 0) { $report.Summary = 'No DNS mismatch indicators found.' }
        else { $report.Summary = "$($warnings.Count) indicator(s) need review." }
        $lines.Add("[INFO] Result: $($report.Summary)")
        $report.Ok = $true
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# HTTP / HTTPS PROBE
# ------------------------------------------------------------------------------
function ConvertTo-NetHttpProbeUrls {
    param([string]$Target)
    $t = ([string]$Target).Trim()
    if (-not $t) { throw 'URL or host is empty.' }
    if ($t -match '\s') { throw "Invalid target '$Target' (spaces are not allowed)." }
    $candidates = @()
    if ($t -match '^[A-Za-z][A-Za-z0-9+.-]*://') { $candidates = @($t) }
    else { $candidates = @("https://$t", "http://$t") }
    $urls = @()
    foreach ($c in $candidates) {
        $u = $null
        if (-not [System.Uri]::TryCreate($c, [System.UriKind]::Absolute, [ref]$u)) { throw "Invalid URL '$c'." }
        if ($u.Scheme -ne 'http' -and $u.Scheme -ne 'https') { throw "Only HTTP and HTTPS URLs are supported (got '$($u.Scheme)')." }
        if (-not $u.Host) { throw "URL '$c' has no host." }
        $urls += $u.AbsoluteUri
    }
    return @($urls)
}

function Invoke-NetHttpProbe {
    param([string]$Target, [int]$TimeoutMs = 8000)
    $lines = New-Object System.Collections.Generic.List[string]
    $results = @()
    $report = [ordered]@{
        Ok = $false; Error = ''; Target = ''; Urls = @(); Results = @()
        Lines = @(); Reachable = 0
    }
    try {
        $urls = @(ConvertTo-NetHttpProbeUrls -Target $Target)
        $timeout = [Math]::Max(1000, [Math]::Min(30000, $TimeoutMs))
        $report.Target = ([string]$Target).Trim()
        $report.Urls = @($urls)
        try {
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        } catch {}
        $lines.Add(":: HTTP / HTTPS PROBE ($($urls -join ' , '), ${timeout} ms timeout) ::")
        $reachable = 0
        foreach ($url in $urls) {
            $u = [System.Uri]$url
            $rec = [ordered]@{
                Url = $url; Scheme = $u.Scheme; Host = $u.Host; StatusCode = 0; Status = ''
                Ok = $false; Ms = $null; Server = ''; Location = ''; ContentType = ''
                RemoteIp = ''; Error = ''
            }
            $remoteIp = ''
            try {
                $addrs = @([System.Net.Dns]::GetHostAddresses($u.Host) | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork })
                if ($addrs.Count -eq 0) { $addrs = @([System.Net.Dns]::GetHostAddresses($u.Host)) }
                if ($addrs.Count -gt 0) { $remoteIp = $addrs[0].IPAddressToString }
            } catch {}
            $rec.RemoteIp = $remoteIp
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $resp = $null
            try {
                $req = [System.Net.HttpWebRequest]::Create($u)
                $req.Method = 'GET'
                $req.Timeout = $timeout
                $req.ReadWriteTimeout = $timeout
                $req.AllowAutoRedirect = $false
                $req.KeepAlive = $false
                $req.UserAgent = 'RIGKIT/4.0 NetworkProbe'
                try { $req.Proxy = [System.Net.WebRequest]::DefaultWebProxy } catch {}
                try { $resp = $req.GetResponse() } catch [System.Net.WebException] {
                    if ($_.Exception.Response) { $resp = $_.Exception.Response }
                    else { throw }
                }
                $sw.Stop()
                $rec.Ms = [int][Math]::Round($sw.Elapsed.TotalMilliseconds)
                if ($resp) {
                    $rec.StatusCode = [int]$resp.StatusCode
                    $rec.Status = [string]$resp.StatusDescription
                    try { $rec.Server = [string]$resp.Headers['Server'] } catch {}
                    try { $rec.Location = [string]$resp.Headers['Location'] } catch {}
                    try { $rec.ContentType = [string]$resp.ContentType } catch {}
                    $code = $rec.StatusCode
                    if ($code -ge 200 -and $code -lt 400) { $rec.Ok = $true }
                    $tag = if ($code -ge 200 -and $code -lt 400) { '[PASS]' } elseif ($code -ge 400) { '[WARN]' } else { '[INFO]' }
                    $extra = ''
                    if ($rec.Server) { $extra += " | server: $($rec.Server)" }
                    if ($rec.Location) { $extra += " | redirect: $($rec.Location)" }
                    if ($rec.RemoteIp) { $extra += " | remote: $($rec.RemoteIp)" }
                    $lines.Add(("{0} {1} -> HTTP {2} {3} ({4} ms){5}" -f $tag, $url, $rec.StatusCode, $rec.Status, $rec.Ms, $extra))
                    if ($rec.StatusCode -gt 0) { $reachable++ }
                }
            } catch {
                $sw.Stop()
                $rec.Ms = [int][Math]::Round($sw.Elapsed.TotalMilliseconds)
                $msg = $_.Exception.Message
                if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
                $rec.Error = $msg
                $lines.Add(("[FAIL] $url -> $msg ($($rec.Ms) ms)" + $(if ($remoteIp) { " | remote: $remoteIp" } else { '' })))
            } finally {
                if ($resp) { try { $resp.Close() } catch {} }
            }
            $results += [pscustomobject]$rec
        }
        $report.Reachable = $reachable
        $lines.Add('---')
        if ($reachable -gt 0) {
            $lines.Add("[INFO] $reachable of $($urls.Count) probe(s) got an HTTP response. Redirects are shown, not followed.")
        } else {
            $lines.Add('[FAIL] No HTTP response from any probe target.')
        }
        $report.Ok = $true
        $report.Results = @($results)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# MTU DISCOVERY
# ------------------------------------------------------------------------------
function Test-NetMtuPayload {
    param([string]$Target, [int]$PayloadSize, [int]$TimeoutMs = 1200)
    try {
        $out = & ping.exe -4 -n 1 -f -l $PayloadSize -w $TimeoutMs $Target 2>$null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    }
}

function Test-NetMtu {
    param(
        [string]$Target,
        [int]$MaxMtu = 1500,
        [int]$MinMtu = 1200,
        [int]$TimeoutMs = 1200
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Target = ''; Mtu = $null; Payload = $null
        MinMtu = $MinMtu; MaxMtu = $MaxMtu; Lines = @()
    }
    try {
        $cleanTarget = ConvertTo-NetCleanHost -Value $Target
        if ($cleanTarget.Contains(':')) { throw 'MTU discovery uses IPv4; enter an IPv4 address or hostname.' }
        $report.Target = $cleanTarget
        $min = [Math]::Max(576, [Math]::Min(9000, $MinMtu))
        $max = [Math]::Max(576, [Math]::Min(9000, $MaxMtu))
        if ($min -gt $max) { throw "Min MTU $min cannot be greater than Max MTU $max." }
        $report.MinMtu = $min; $report.MaxMtu = $max
        $timeout = [Math]::Max(300, [Math]::Min(5000, $TimeoutMs))
        $header = 28
        $maxPayload = $max - $header
        $minPayload = $min - $header
        $lines.Add(":: PATH MTU DISCOVERY ($cleanTarget, DF probes, IPv4/ICMP overhead ${header} bytes) ::")
        $bestPayload = $null
        $hitMax = $false

        if (Test-NetMtuPayload -Target $cleanTarget -PayloadSize $maxPayload -TimeoutMs $timeout) {
            $bestPayload = $maxPayload
            $hitMax = $true
        } elseif (-not (Test-NetMtuPayload -Target $cleanTarget -PayloadSize $minPayload -TimeoutMs $timeout)) {
            $lines.Add("[WARN] No reply with DF at the minimum payload ($minPayload bytes = $min MTU).")
            $lines.Add('[INFO] The target may block ICMP, require IPv4, or the path MTU is below the minimum.')
            $report.Lines = @($lines.ToArray())
            return [pscustomobject]$report
        } else {
            $low = $minPayload
            $high = $maxPayload - 1
            $bestPayload = $minPayload
            $guard = 0
            while ($low -le $high -and $guard -lt 16) {
                $guard++
                $mid = [int][Math]::Floor(($low + $high) / 2)
                if (Test-NetMtuPayload -Target $cleanTarget -PayloadSize $mid -TimeoutMs $timeout) {
                    $bestPayload = $mid
                    $low = $mid + 1
                } else {
                    $high = $mid - 1
                }
                Start-Sleep -Milliseconds 40
            }
        }

        $mtu = $bestPayload + $header
        $report.Ok = $true
        $report.Payload = $bestPayload
        $report.Mtu = $mtu
        $tag = if ($mtu -ge 1500) { '[PASS]' } else { '[WARN]' }
        $lines.Add(("{0} Largest unfragmented payload: {1} bytes -> Path MTU {2} bytes" -f $tag, $bestPayload, $mtu))
        if ($hitMax) {
            $lines.Add("[INFO] Upper limit $max MTU succeeded; the real path MTU may be higher. Re-run with a larger Max MTU to probe further.")
        } elseif ($mtu -lt 1500) {
            $lines.Add('[INFO] Path MTU is below standard Ethernet 1500 (common with PPPoE, VPN, or tunnels).')
        } else {
            $lines.Add('[INFO] Path MTU is at or above standard Ethernet 1500.')
        }
        $lines.Add('[INFO] Formula: payload + 28 bytes (20 IPv4 header + 8 ICMP header). Read-only probe.')
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# ARP / ROUTING VIEW
# ------------------------------------------------------------------------------
function Get-NetDefaultGatewayInfo {
    try {
        $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric)
        if ($routes.Count -gt 0) {
            $r = $routes[0]
            return [pscustomobject]@{
                NextHop = [string]$r.NextHop
                InterfaceAlias = [string]$r.InterfaceAlias
                InterfaceIndex = [int]$r.InterfaceIndex
                RouteMetric = $r.RouteMetric
            }
        }
    } catch {}
    return $null
}

function Get-NetMacVendor {
    param([string]$MacAddress)
    $raw = ([string]$MacAddress).Trim()
    $hex = ($raw -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if ($hex.Length -ne 12) { throw "Invalid MAC address '$MacAddress'. Use 12 hex digits like AA-BB-CC-DD-EE-FF." }
    $oui = $hex.Substring(0, 6)
    $norm = ($hex -split '(.{2})' | Where-Object { $_ }) -join '-'
    $table = Get-NetOuiTable
    $vendor = ''
    $known = $false
    if ($table.ContainsKey($oui)) { $vendor = [string]$table[$oui]; $known = $true }
    $firstOctet = [Convert]::ToInt32($hex.Substring(0, 2), 16)
    $locallyAdministered = (($firstOctet -band 2) -ne 0)
    if (-not $known) {
        if ($locallyAdministered) { $vendor = 'Locally administered / randomized (not in offline table)' }
        else { $vendor = 'Unknown vendor (not in offline table)' }
    }
    return [pscustomobject]@{
        Input = $raw; Normalized = $norm; Oui = $oui; Vendor = $vendor
        Known = $known; LocallyAdministered = $locallyAdministered
    }
}

function Get-NetOuiTable {
    $table = @{}
    $path = Join-Path $script:NetToolsRoot 'Config\oui-vendors.json'
    if (-not (Test-Path -LiteralPath $path)) { return $table }
    try {
        $raw = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        if ($raw -and $raw.vendors) {
            foreach ($p in $raw.vendors.PSObject.Properties) {
                $key = ($p.Name.ToUpperInvariant() -replace '[^0-9A-F]', '')
                if ($key.Length -eq 6 -and $p.Value) { $table[$key] = [string]$p.Value }
            }
        }
    } catch {
        Write-NetToolLog "NetTools: failed to parse oui-vendors.json: $($_.Exception.Message)"
    }
    return $table
}

function Get-NetArpRouteView {
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{ Ok = $false; Error = ''; Neighbors = @(); Routes = @(); Lines = @() }
    try {
        $lines.Add(':: ARP / NEIGHBOR TABLE (IPv4) ::')
        $neighbors = @()
        try {
            $neighbors = @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
                $_.LinkLayerAddress -and
                $_.LinkLayerAddress -notmatch '^(00-00-00-00-00-00|FF-FF-FF-FF-FF-FF)$' -and
                $_.State -notin @('Unreachable', 'Incomplete') -and
                -not (Test-NetMulticastIPv4 -Address ([string]$_.IPAddress))
            } | Sort-Object InterfaceAlias, IPAddress)
        } catch { $neighbors = @() }

        if ($neighbors.Count -gt 0) {
            $shown = 0
            foreach ($n in $neighbors) {
                if ($shown -ge 40) { break }
                $mac = [string]$n.LinkLayerAddress
                $vendor = ''
                try {
                    $v = Get-NetMacVendor -MacAddress $mac
                    if ($v.Known) { $vendor = $v.Vendor }
                } catch {}
                $vShort = if ($vendor.Length -gt 30) { $vendor.Substring(0, 27) + '...' } else { $vendor }
                $lines.Add(("  {0,-15}  {1,-17}  {2,-11}  {3,-18}  {4}" -f $n.IPAddress, $mac, $n.State, $n.InterfaceAlias, $vShort))
                $shown++
            }
            if ($neighbors.Count -gt $shown) { $lines.Add("  ... $($neighbors.Count - $shown) more neighbor(s) not shown ...") }
        } else {
            $lines.Add('  No neighbor entries from Get-NetNeighbor; falling back to arp -a.')
            try {
                $arpOut = @(& arp.exe -a 2>$null)
                foreach ($l in $arpOut) { if ($l.Trim()) { $lines.Add("  $l") } }
            } catch { $lines.Add('  [INFO] ARP table could not be read.') }
        }

        $lines.Add('')
        $lines.Add(':: ROUTING TABLE (IPv4, default route first) ::')
        $routes = @()
        try {
            $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop | Sort-Object `
                @{ Expression = { if ($_.DestinationPrefix -eq '0.0.0.0/0') { 0 } else { 1 } } }, RouteMetric, DestinationPrefix | Select-Object -First 40)
        } catch { $routes = @() }
        if ($routes.Count -gt 0) {
            foreach ($r in $routes) {
                $lines.Add(("  {0,-18} via {1,-15} dev {2,-28} metric {3}" -f $r.DestinationPrefix, $r.NextHop, $r.InterfaceAlias, $r.RouteMetric))
            }
        } else {
            $lines.Add('  [INFO] No IPv4 routes returned.')
        }
        $lines.Add('---')
        $lines.Add('[INFO] Read-only ARP/neighbor cache and IPv4 routing table. Vendor names use the offline OUI table.')
        $report.Ok = $true
        $report.Neighbors = @($neighbors)
        $report.Routes = @($routes)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# SUBNET / IP CALCULATOR (IPv4)
# ------------------------------------------------------------------------------
function Get-NetSubnetInfo {
    param([string]$Cidr)
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Input = ''; IpAddress = ''; Prefix = 0; Cidr = ''
        NetworkAddress = ''; BroadcastAddress = ''; FirstHost = ''; LastHost = ''
        Mask = ''; Wildcard = ''; TotalAddresses = 0; UsableAddresses = 0
        IsHostAddress = $false; Lines = @()
    }
    try {
        $s = ([string]$Cidr).Trim()
        if (-not $s) { throw 'CIDR or IP + mask is empty.' }
        $report.Input = $s
        $ipText = ''; $prefix = $null
        if ($s -match '^([^/\s]+)\s*/\s*(\d{1,2})$') {
            $ipText = $Matches[1]; $prefix = [int]$Matches[2]
        } elseif ($s -match '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s+(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$') {
            $ipText = $Matches[1]
            $maskNum = ConvertTo-NetIPv4Number -Address $Matches[2]
            $binary = [Convert]::ToString([uint64]$maskNum, 2).PadLeft(32, '0')
            if ($binary -notmatch '^1*0*$') { throw "Dotted mask '$($Matches[2])' is not contiguous." }
            $prefix = ($binary.ToCharArray() | Where-Object { $_ -eq '1' }).Count
        } elseif ($s -match '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s+(\d{1,2})$') {
            $ipText = $Matches[1]; $prefix = [int]$Matches[2]
        } else {
            throw 'Use CIDR like 192.168.1.10/24 or IP + dotted mask like 192.168.1.10 255.255.255.0.'
        }
        if ($prefix -lt 0 -or $prefix -gt 32) { throw "Prefix /$prefix is out of range (0-32)." }
        $ipNum = ConvertTo-NetIPv4Number -Address $ipText
        if ($prefix -eq 0) { $maskNum = [uint64]0 }
        else { $maskNum = ([uint64]4294967295 -shl (32 - $prefix)) -band [uint64]4294967295 }
        $total = [uint64]1 -shl (32 - $prefix)
        $wildcard = [uint64]4294967295 - $maskNum
        $network = $ipNum -band $maskNum
        $broadcast = $network + $total - 1
        if ($prefix -ge 31) { $first = $network; $last = $broadcast; $usable = $total }
        else { $first = $network + 1; $last = $broadcast - 1; $usable = $total - 2 }

        $report.IpAddress = ConvertFrom-NetIPv4Number -Number $ipNum
        $report.Prefix = $prefix
        $report.Cidr = "$(ConvertFrom-NetIPv4Number -Number $network)/$prefix"
        $report.NetworkAddress = ConvertFrom-NetIPv4Number -Number $network
        $report.BroadcastAddress = ConvertFrom-NetIPv4Number -Number $broadcast
        $report.FirstHost = ConvertFrom-NetIPv4Number -Number $first
        $report.LastHost = ConvertFrom-NetIPv4Number -Number $last
        $report.Mask = ConvertFrom-NetIPv4Number -Number $maskNum
        $report.Wildcard = ConvertFrom-NetIPv4Number -Number $wildcard
        $report.TotalAddresses = [uint64]$total
        $report.UsableAddresses = [uint64]$usable
        $report.IsHostAddress = ($ipNum -ne $network)

        $lines.Add(":: SUBNET / IP CALCULATOR (IPv4) ::")
        $lines.Add("  Input           : $($report.Input)")
        $lines.Add("  Address         : $($report.IpAddress)")
        $lines.Add("  CIDR            : $($report.Cidr)")
        $lines.Add("  Subnet mask     : $($report.Mask)  (prefix /$prefix)")
        $lines.Add("  Wildcard mask   : $($report.Wildcard)")
        $lines.Add("  Network address : $($report.NetworkAddress)")
        if ($prefix -eq 32) {
            $lines.Add("  Host range      : $($report.FirstHost)  (single host route /32)")
            $lines.Add("  Broadcast       : n/a for /32")
        } elseif ($prefix -eq 31) {
            $lines.Add("  Host range      : $($report.FirstHost) - $($report.LastHost)  (point-to-point /31)")
            $lines.Add("  Broadcast       : $($report.BroadcastAddress)  (RFC 3021 /31 uses both addresses)")
        } else {
            $lines.Add("  Host range      : $($report.FirstHost) - $($report.LastHost)")
            $lines.Add("  Broadcast       : $($report.BroadcastAddress)")
        }
        $lines.Add("  Total addresses : $($report.TotalAddresses)")
        $lines.Add("  Usable hosts    : $($report.UsableAddresses)")
        if ($report.IsHostAddress) {
            $lines.Add("[INFO] Input has host bits set; network base is $($report.NetworkAddress)/$prefix.")
        } else {
            $lines.Add('[INFO] Input is the network address itself (all host bits are zero).')
        }
        $report.Ok = $true
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

# ------------------------------------------------------------------------------
# DNS FLUSH, DHCP LEASE, GATEWAY ADMIN
# ------------------------------------------------------------------------------
function Invoke-NetFlushDns {
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{ Ok = $false; Error = ''; Lines = @(); Output = '' }
    try {
        $lines.Add(':: FLUSH DNS CACHE (ipconfig /flushdns) ::')
        $out = (& ipconfig.exe /flushdns 2>&1 | Out-String).Trim()
        $code = $LASTEXITCODE
        $report.Output = $out
        if ($code -eq 0) {
            $report.Ok = $true
            $lines.Add('[OK] DNS resolver cache flushed. (ipconfig /flushdns)')
        } else {
            $lines.Add("[FAIL] ipconfig /flushdns exited with code $code.")
        }
        if ($out) { $lines.Add("[INFO] $($out -replace '\s+', ' ')") }
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

function Get-NetDhcpPreview {
    $lines = New-Object System.Collections.Generic.List[string]
    $adapters = @()
    $report = [ordered]@{ Ok = $false; Error = ''; Adapters = @(); Lines = @() }
    try {
        $lines.Add(':: DHCP LEASE PREVIEW (current IPv4 state) ::')
        try {
            $cfgs = @(Get-NetIPConfiguration -ErrorAction Stop | Where-Object {
                $_.NetAdapter -and $_.NetAdapter.Status -eq 'Up' -and -not ($_.NetAdapter.PSObject.Properties['Virtual'] -and $_.NetAdapter.Virtual)
            })
        } catch { $cfgs = @() }
        foreach ($c in $cfgs) {
            $dhcp = $null
            try { $dhcp = (Get-NetIPInterface -InterfaceIndex $c.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).Dhcp } catch {}
            $ipv4 = @($c.IPv4Address | ForEach-Object { $_.IPAddress }) -join ', '
            $gw = @($c.IPv4DefaultGateway | ForEach-Object { $_.NextHop }) -join ', '
            $dhcpTxt = if ($dhcp) { [string]$dhcp } else { 'Unknown' }
            $adapters += [pscustomobject]@{
                Name = [string]$c.InterfaceAlias; InterfaceIndex = [int]$c.InterfaceIndex
                IPv4 = $ipv4; Gateway = $gw; DhcpEnabled = ($dhcpTxt -eq 'Enabled')
            }
            $lines.Add(("  {0,-30} IPv4: {1,-18} Gateway: {2,-15} DHCP: {3}" -f $c.InterfaceAlias, $(if ($ipv4) { $ipv4 } else { 'none' }), $(if ($gw) { $gw } else { 'none' }), $dhcpTxt))
        }
        if ($adapters.Count -eq 0) {
            $lines.Add('[INFO] No active physical adapter with IPv4 configuration was found.')
        }
        $lines.Add('')
        $lines.Add('[WARN] ipconfig /release drops IPv4 connectivity on DHCP adapters until /renew succeeds or the PC restarts.')
        $lines.Add('[INFO] Static IP adapters are not changed by DHCP release/renew.')
        $report.Ok = $true
        $report.Adapters = @($adapters)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

function Invoke-NetDhcpLease {
    param(
        [ValidateSet('Release', 'Renew', 'Both')]
        [string]$Mode = 'Both',
        [switch]$DryRun
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{
        Ok = $false; Error = ''; Mode = $Mode; DryRun = [bool]$DryRun
        ExitCodes = @(); Lines = @()
    }
    try {
        $actions = switch ($Mode) {
            'Release' { @('release') }
            'Renew'   { @('renew') }
            default   { @('release', 'renew') }
        }
        if ($DryRun) {
            $lines.Add(":: DHCP LEASE - DRY RUN ($Mode, nothing changed) ::")
            foreach ($a in $actions) { $lines.Add("[PLAN] ipconfig /$a") }
            $lines.Add('[INFO] Release drops IPv4 connectivity on DHCP adapters; run Renew or Both to get a lease back.')
            $lines.Add('[INFO] Run from the menu and type YES to execute for real.')
            $report.Ok = $true
            $report.Lines = @($lines.ToArray())
            return [pscustomobject]$report
        }
        $lines.Add(":: DHCP LEASE ($Mode) ::")
        $codes = @()
        $allOk = $true
        foreach ($a in $actions) {
            $out = ''
            $code = 1
            try {
                $out = (& ipconfig.exe "/$a" 2>&1 | Out-String).Trim()
                $code = $LASTEXITCODE
            } catch {
                $out = $_.Exception.Message
                $code = 1
            }
            $codes += $code
            if ($code -eq 0) {
                $lines.Add("[OK] ipconfig /$a completed.")
            } else {
                $allOk = $false
                $lines.Add("[FAIL] ipconfig /$a exited with code $code.")
            }
            if ($out) {
                $outLines = @($out -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 12)
                foreach ($ol in $outLines) { $lines.Add("    $($ol.Trim())") }
            }
            if ($a -eq 'release') { Start-Sleep -Milliseconds 400 }
        }
        $report.Ok = $allOk
        $report.ExitCodes = @($codes)
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}

function Get-NetGatewayAdminUrl {
    param([string]$Gateway = '')
    $gw = ([string]$Gateway).Trim()
    if (-not $gw) {
        $info = Get-NetDefaultGatewayInfo
        if ($info) { $gw = [string]$info.NextHop }
    }
    if (-not $gw) { throw 'No default IPv4 gateway detected.' }
    $null = ConvertTo-NetIPv4Number -Address $gw
    return "http://$gw/"
}

function Open-NetGatewayAdminPage {
    param([string]$Gateway = '', [switch]$DryRun)
    $lines = New-Object System.Collections.Generic.List[string]
    $report = [ordered]@{ Ok = $false; Error = ''; Url = ''; Gateway = ''; DryRun = [bool]$DryRun; Lines = @() }
    try {
        $gw = ([string]$Gateway).Trim()
        if (-not $gw) {
            $info = Get-NetDefaultGatewayInfo
            if ($info) { $gw = [string]$info.NextHop }
        }
        if (-not $gw) { throw 'No default IPv4 gateway detected.' }
        $null = ConvertTo-NetIPv4Number -Address $gw
        $url = Get-NetGatewayAdminUrl -Gateway $gw
        $report.Gateway = $gw; $report.Url = $url
        $lines.Add(":: GATEWAY ADMIN PAGE ::")
        $lines.Add("  Gateway : $gw")
        $lines.Add("  URL     : $url")
        if ($DryRun) {
            $lines.Add('[INFO] Dry run only. No browser was opened.')
            $report.Ok = $true
            $report.Lines = @($lines.ToArray())
            return [pscustomobject]$report
        }
        Start-Process $url
        $lines.Add('[OK] Opened the gateway admin page in the default browser.')
        $lines.Add('[INFO] If the page does not load, try https://' + $gw + '/ or check the router label.')
        $report.Ok = $true
        $report.Lines = @($lines.ToArray())
    } catch {
        $report.Error = $_.Exception.Message
        $lines.Add("[FAIL] $($report.Error)")
        $report.Lines = @($lines.ToArray())
    }
    return [pscustomobject]$report
}
