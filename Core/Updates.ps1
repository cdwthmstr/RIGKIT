# Core/Updates.ps1 - explicit, read-only GitHub release update check
# No telemetry, no auto-download, no auto-install, and no background polling.
# The only network action is one GET request to the public GitHub releases API.

function ConvertTo-RigKitVersionParts {
    param([string]$Version)
    if ([string]::IsNullOrWhiteSpace($Version)) { return $null }
    $m = [regex]::Match(([string]$Version).Trim(), '^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:[-+].*)?$')
    if (-not $m.Success) { return $null }
    $major = 0
    $minor = 0
    $patch = 0
    if ($m.Groups[1].Success) { $major = [int]$m.Groups[1].Value }
    if ($m.Groups[2].Success) { $minor = [int]$m.Groups[2].Value }
    if ($m.Groups[3].Success) { $patch = [int]$m.Groups[3].Value }
    return [pscustomobject]@{ Major = $major; Minor = $minor; Patch = $patch }
}

function Test-RigKitVersionNewer {
    param(
        [string]$Candidate,
        [string]$Current
    )
    $c = ConvertTo-RigKitVersionParts -Version $Candidate
    $cur = ConvertTo-RigKitVersionParts -Version $Current
    if ($null -eq $c -or $null -eq $cur) { return $false }
    if ($c.Major -gt $cur.Major) { return $true }
    if ($c.Major -lt $cur.Major) { return $false }
    if ($c.Minor -gt $cur.Minor) { return $true }
    if ($c.Minor -lt $cur.Minor) { return $false }
    if ($c.Patch -gt $cur.Patch) { return $true }
    return $false
}

function Format-RigKitUpdateCheck {
    param($Result)
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Result) { return @('No update check result available.') }
    $lines.Add('RIGKIT Update Check (read-only, no telemetry, no auto-download)')
    $lines.Add("Current version: v$($Result.localVersion)")
    if ($Result.ok) {
        $nameSuffix = if ($Result.releaseName) { " ($($Result.releaseName))" } else { '' }
        $lines.Add("Latest release: v$($Result.latestVersion)$nameSuffix")
        if ($Result.publishedAt) { $lines.Add("Published: $($Result.publishedAt)") }
        if ($Result.updateAvailable) {
            $lines.Add("Status: UPDATE AVAILABLE - v$($Result.latestVersion) is newer than v$($Result.localVersion).")
        } else {
            $lines.Add("Status: UP TO DATE - local v$($Result.localVersion) is current or newer than the latest public release.")
        }
        if ($Result.releaseUrl) { $lines.Add("Release page: $($Result.releaseUrl)") }
        if ($Result.assetName -and $Result.assetUrl) {
            $lines.Add("Download asset: $($Result.assetName) -> $($Result.assetUrl)")
        }
        $lines.Add('Nothing was downloaded or installed. Open the release page only if you choose to update.')
        $lines.Add('No telemetry or local history is sent; GitHub sees one public read-only API request.')
    } else {
        $lines.Add("Status: CHECK FAILED ($($Result.status))")
        if ($Result.error) { $lines.Add($Result.error) }
        if ($Result.releaseUrl) { $lines.Add("Release page: $($Result.releaseUrl)") }
        $lines.Add('Nothing was changed. Try again when online; no auto-retry or background check runs.')
    }
    return @($lines.ToArray())
}

function Get-RigKitUpdateCheck {
    param(
        [string]$ApiUrl = 'https://api.github.com/repos/cdwthmstr/RIGKIT/releases/latest',
        [string]$CurrentVersion = '',
        [int]$TimeoutSec = 15
    )
    if ([string]::IsNullOrWhiteSpace($CurrentVersion)) {
        $CurrentVersion = if ($script:RigKitVersion) { [string]$script:RigKitVersion } else { '0.0.0' }
    }
    $result = [ordered]@{
        ok = $false
        status = 'error'
        localVersion = $CurrentVersion
        latestVersion = ''
        latestTag = ''
        updateAvailable = $false
        releaseUrl = 'https://github.com/cdwthmstr/RIGKIT/releases'
        releaseName = ''
        publishedAt = ''
        assetName = ''
        assetUrl = ''
        checkedAt = (Get-Date).ToString('o')
        error = ''
        lines = @()
    }
    try {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        } catch { }
        $headers = @{
            'User-Agent' = 'RIGKIT-UpdateCheck'
            'Accept' = 'application/vnd.github+json'
            'X-GitHub-Api-Version' = '2022-11-28'
        }
        $rel = Invoke-RestMethod -Uri $ApiUrl -Headers $headers -Method Get -TimeoutSec $TimeoutSec -ErrorAction Stop
        $tag = if ($rel -and $rel.PSObject.Properties['tag_name']) { [string]$rel.tag_name } else { '' }
        if (-not $tag) { throw 'Release response did not include a tag name.' }
        $latest = $tag.Trim()
        if ($latest -match '^[vV]') { $latest = $latest.Substring(1) }
        $result.ok = $true
        $result.latestTag = $tag
        $result.latestVersion = $latest
        $result.releaseName = if ($rel.PSObject.Properties['name']) { [string]$rel.name } else { '' }
        if ($rel.PSObject.Properties['html_url'] -and $rel.html_url) { $result.releaseUrl = [string]$rel.html_url }
        $result.publishedAt = if ($rel.PSObject.Properties['published_at']) { [string]$rel.published_at } else { '' }
        if ($rel.PSObject.Properties['assets']) {
            $assets = @($rel.assets | Where-Object { $_ -and $_.PSObject.Properties['browser_download_url'] -and $_.browser_download_url })
            if ($assets.Count -gt 0) {
                $result.assetName = if ($assets[0].PSObject.Properties['name']) { [string]$assets[0].name } else { '' }
                $result.assetUrl = [string]$assets[0].browser_download_url
            }
        }
        $result.updateAvailable = Test-RigKitVersionNewer -Candidate $latest -Current $CurrentVersion
        $result.status = if ($result.updateAvailable) { 'update-available' } else { 'up-to-date' }
    } catch {
        $msg = $_.Exception.Message
        $statusCode = 0
        try {
            if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }
        } catch { }
        if ($statusCode -eq 403 -or $msg -match '(?i)rate limit') {
            $result.status = 'rate-limited'
            $result.error = 'GitHub API rate limit reached or request forbidden. Try again later.'
        } elseif ($statusCode -eq 404) {
            $result.status = 'no-release'
            $result.error = 'No published GitHub release was found yet.'
        } else {
            $result.status = 'offline'
            $result.error = "Could not reach GitHub (offline, blocked, or timed out): $msg"
        }
        $result.ok = $false
    }
    $obj = [pscustomobject]$result
    $obj.lines = @(Format-RigKitUpdateCheck -Result $obj)
    return $obj
}

function Show-RigKitUpdateCheck {
    param([switch]$PromptOpen)
    Clear-Host
    try { Show-HubBanner } catch { }
    Write-Host "  ${cyn}:: CHECK FOR UPDATES (READ-ONLY) ::$rst"
    Write-Host "  ${gry}Queries the public GitHub latest release once; no telemetry, no auto-download, no auto-install.$rst"
    Write-Host ''
    Write-Host "  ${gry}Checking GitHub releases...$rst"
    $res = Get-RigKitUpdateCheck
    $out = @($res.lines)
    Clear-Host
    try { Show-HubBanner } catch { }
    Write-Host "  ${cyn}:: CHECK FOR UPDATES (READ-ONLY) ::$rst"
    Write-Host ''
    foreach ($line in $out) { Write-Host "  $line" }
    if ($PromptOpen -and $res.releaseUrl) {
        Write-Host ''
        $open = (Read-Host "  Open release page in browser? [Y/N]").Trim().ToUpperInvariant()
        if ($open -eq 'Y') {
            try {
                Start-Process -FilePath $res.releaseUrl | Out-Null
                Write-Host "  ${grn}Opened release page in your default browser.$rst"
            } catch {
                Write-Host "  ${yel}Could not open browser: $($_.Exception.Message)$rst"
            }
        }
    }
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        if ($res.ok) {
            $msg = if ($res.updateAvailable) { "Update available: v$($res.latestVersion)." } else { "RIGKIT v$($res.localVersion) is up to date." }
            Write-Log "Update check: $msg"
        } else {
            Write-Log "Update check failed ($($res.status)): $($res.error)"
        }
    }
    return ($out -join [Environment]::NewLine)
}
