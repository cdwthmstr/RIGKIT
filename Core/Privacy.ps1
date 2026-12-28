# Core/Privacy.ps1 - Privacy redaction & safe report export helpers

function Protect-ToolkitReport {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,
        [switch]$KeepLanSubnet
    )

    $out = $Text
    # Mask MAC addresses
    $out = [regex]::Replace($out, '([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}', 'XX:XX:XX:XX:XX:XX')
    # Mask IPv6 addresses
    $out = [regex]::Replace($out, '\b([0-9a-fA-F]{1,4}:){2,7}[0-9a-fA-F]{1,4}\b', '<IPV6_REDACTED>')
    # Mask IPv4 addresses (optionally preserve RFC1918 LAN subnet prefix for debugging)
    $out = [regex]::Replace($out, '\b(?:\d{1,3}\.){3}\d{1,3}\b', {
        param($m)
        $ip = $m.Value
        if ($KeepLanSubnet -and ($ip -match '^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)')) {
            $parts = $ip.Split('.')
            return "$($parts[0]).$($parts[1]).$($parts[2]).x"
        }
        return '<IP_REDACTED>'
    })
    # Mask Windows user profile paths
    $out = [regex]::Replace($out, '(?i)C:\\Users\\[^\\\s]+', 'C:\Users\<USER>')
    # Mask computer name and account name (WDT-style identity tokens)
    if ($env:COMPUTERNAME) {
        $out = [regex]::Replace($out, [regex]::Escape($env:COMPUTERNAME), '<HOST>')
    }
    if ($env:USERNAME -and $env:USERNAME.Length -ge 3) {
        $out = [regex]::Replace($out, [regex]::Escape($env:USERNAME), '<USER>')
    }
    return $out
}

function Export-ToolkitReport {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,
        [Parameter(Mandatory = $true)]
        [string]$Body,
        [string]$BaseDir = $PSScriptRoot,
        [switch]$Redact,
        [switch]$KeepLanSubnet
    )

    $logsDir = Join-Path (Split-Path -Parent $BaseDir) 'Logs'
    if (-not (Test-Path -LiteralPath $logsDir)) {
        New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $safeTitle = ($Title -replace '[^a-zA-Z0-9_-]', '_')
    $outPath = Join-Path $logsDir "$safeTitle-$stamp.txt"

    $finalBody = if ($Redact) {
        Protect-ToolkitReport -Text $Body -KeepLanSubnet:$KeepLanSubnet
    } else {
        $Body
    }

    $header = @(
        "RIGKIT v4.0.0 - $Title"
        "Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        "Redacted: $($Redact.IsPresent)"
        ("-" * 72)
    ) -join [Environment]::NewLine

    Set-Content -LiteralPath $outPath -Value ($header + [Environment]::NewLine + $finalBody) -Encoding UTF8
    return $outPath
}


function Export-RedactedToolkitBundle {
    param(
        [string]$LastOutput = ''
    )
    $cfgPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Config\RigKit.config.json'
    $redact = $true
    $keepLan = $true
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
            if ($null -ne $cfg.defaults.redactExports) { $redact = [bool]$cfg.defaults.redactExports }
            if ($null -ne $cfg.defaults.keepLanSubnet) { $keepLan = [bool]$cfg.defaults.keepLanSubnet }
        } catch {}
    }

    $body = if ([string]::IsNullOrWhiteSpace($LastOutput)) {
        Invoke-NetworkHealthCard
    } else {
        $LastOutput
    }

    $outFile = Export-ToolkitReport -Title 'rigkit_v4_diagnostics' -Body $body -BaseDir (Join-Path (Split-Path -Parent $PSScriptRoot) 'Core') -Redact:$redact -KeepLanSubnet:$keepLan
    Write-Host ""
    Write-Host "[OK] Exported report to: $outFile" -ForegroundColor Green
    return $outFile
}
