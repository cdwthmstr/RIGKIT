# Modules/ClayPotato/ClayPotato.ps1 - experimental Clay Potato Lab
#
# Two separate experimental/educational features:
#   1. Full Clay Potato: local x64 d3d9.dll and/or d3d11.dll sampler-bias proxy
#      that forwards to System32 and adjusts mip LOD bias in the selected API.
#      User bias range is 0.00 to +15.99, wider than official DXVK's +1.0 clamp.
#   2. No Grass / Vegetation: edits a plaintext UE4 Engine.ini with
#      [SystemSettings] grass/foliage cvars. Encrypted .ini.Encrypt profiles are
#      detected and blocked; if no-grass is blocked or unavailable, preview and
#      install fall back to clay-only with a warning and no config edits.
#
# The mini CLI scan is read-only. It detects static PE import offsets and cvar
# string offsets, checks plaintext vs encrypted configs, and reports feature
# availability. It never reads or patches live game memory and never bypasses
# anti-cheat. Every install is preview-first, typed CLAY, per-game backup
# manifest, and reversible with typed RESTORE.
#
# Config:   Config\ClayPotato\claypotato.json
#           Config\ClayPotato\signatures.json
# Native:   Modules\ClayPotato\Native\x64\d3d11.dll and d3d9.dll (sources and probes included)
# Log:      Logs\claypotato.log
# Manifest: Backups\ClayPotato\<game>_<timestamp>.json

if (-not $script:ClayPotatoRoot) {
    $script:ClayPotatoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
if (-not (Test-Path variable:script:ClayPotatoSelectedGame)) { $script:ClayPotatoSelectedGame = $null }
if (-not (Test-Path variable:script:ClayPotatoSelectedReport)) { $script:ClayPotatoSelectedReport = $null }
if (-not (Test-Path variable:script:ClayPotatoBias)) { $script:ClayPotatoBias = [decimal]0 }
if (-not (Test-Path variable:script:ClayPotatoIncludeNoGrass)) { $script:ClayPotatoIncludeNoGrass = $false }
if (-not $script:ClayPotatoConfigPath) { $script:ClayPotatoConfigPath = Join-Path $script:ClayPotatoRoot 'Config\ClayPotato\claypotato.json' }
if (-not $script:ClayPotatoSignaturesPath) { $script:ClayPotatoSignaturesPath = Join-Path $script:ClayPotatoRoot 'Config\ClayPotato\signatures.json' }
if (-not $script:ClayPotatoBackupDir) { $script:ClayPotatoBackupDir = Join-Path $script:ClayPotatoRoot 'Backups\ClayPotato' }
if (-not $script:ClayPotatoLogPath) { $script:ClayPotatoLogPath = Join-Path $script:ClayPotatoRoot 'Logs\claypotato.log' }
if (-not $script:ClayPotatoPeCache) { $script:ClayPotatoPeCache = @{} }
if (-not $script:ClayPotatoScanCache) { $script:ClayPotatoScanCache = @{} }

if (-not ('RigKit.ClayPotatoScan' -as [type])) {
    $scannerPath = Join-Path $PSScriptRoot 'ClayPotatoScanner.cs'
    Add-Type -Path $scannerPath -ErrorAction Stop
}

# ==============================================================================
# Paths, logging, hashing, and config validation
# ==============================================================================
function Get-ClayPotatoNormalizedPath {
    param([string]$Path)
    $p = ([string]$Path).Trim().Trim('"').Trim("'")
    if ([string]::IsNullOrWhiteSpace($p)) { throw 'Path is empty.' }
    $full = [System.IO.Path]::GetFullPath($p)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\', '/') }
    return $full
}

function Test-ClayPotatoPathWithin {
    param([string]$Path, [string]$Parent)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Parent)) { return $false }
    if ($Path -ieq $Parent) { return $true }
    $prefix = $Parent.TrimEnd('\', '/') + '\'
    return $Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-ClayPotatoSafeGameDir {
    param([string]$Directory)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return $false }
    try { $full = Get-ClayPotatoNormalizedPath -Path $Directory } catch { return $false }
    if (-not $full -or $full.Length -le 3) { return $false }
    if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
        if (Test-ClayPotatoPathWithin -Path $full -Parent $env:SystemRoot) { return $false }
        foreach ($sysDir in @((Join-Path $env:SystemRoot 'System32'), (Join-Path $env:SystemRoot 'SysWOW64'))) {
            if (Test-ClayPotatoPathWithin -Path $full -Parent $sysDir) { return $false }
        }
    }
    return $true
}

function Write-ClayPotatoLog {
    param([string]$Message)
    $line = '[{0}] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message
    try {
        $dir = Split-Path -Parent $script:ClayPotatoLogPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Add-Content -LiteralPath $script:ClayPotatoLogPath -Value $line -Encoding UTF8
    } catch { }
}

function Get-ClayPotatoSha256 {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $hash = $sha.ComputeHash($stream)
        $sb = New-Object System.Text.StringBuilder
        foreach ($b in $hash) { [void]$sb.Append($b.ToString('x2')) }
        return $sb.ToString()
    } catch {
        return ''
    } finally {
        if ($stream) { $stream.Dispose() }
        $sha.Dispose()
    }
}

function Get-ClayPotatoConfig {
    $path = $script:ClayPotatoConfigPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Clay Potato config not found: $path" }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Clay Potato config could not be parsed: $($_.Exception.Message)"
    }
    if (-not $raw.proxy -or -not $raw.proxy9 -or -not $raw.noGrass) { throw 'Clay Potato config is missing proxy, proxy9, or noGrass sections.' }
    return $raw
}

function Get-ClayPotatoSignatureCatalog {
    $path = $script:ClayPotatoSignaturesPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Clay Potato signature catalog not found: $path" }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Clay Potato signature catalog could not be parsed: $($_.Exception.Message)"
    }
    $list = @($raw.signatures | Where-Object { $_ -and $_.id -and $_.pattern })
    if ($list.Count -eq 0) { throw 'Clay Potato signature catalog has no entries.' }
    return @($list)
}

function Get-ClayPotatoProxyInfo {
    param(
        $Config = $null,
        [string]$Api = 'D3D11'
    )
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    $proxyKey = if ($Api -match '^(?i)(d3d9|dx9|proxy9)$') { 'proxy9' } else { 'proxy' }
    $p = $Config.$proxyKey
    if (-not $p) { throw "Clay Potato config is missing $proxyKey section." }
    $rel = ([string]$p.binaryPath) -replace '/', '\'
    $full = Join-Path $script:ClayPotatoRoot $rel
    $expected = ([string]$p.sha256).Trim().ToLowerInvariant()
    $exists = Test-Path -LiteralPath $full -PathType Leaf
    $actual = ''
    if ($exists) { $actual = Get-ClayPotatoSha256 -Path $full }
    $apiName = if ($p.PSObject.Properties['api'] -and $p.api) { [string]$p.api } elseif ($proxyKey -eq 'proxy9') { 'DX9' } else { 'DX11' }
    $vtableIndex = if ($p.PSObject.Properties['vtableIndex']) { [int]$p.vtableIndex } else { 0 }
    $out = [ordered]@{
        path = $full
        exists = [bool]$exists
        expectedSha256 = $expected
        actualSha256 = $actual
        sha256Match = [bool]($exists -and $actual -eq $expected)
        version = [string]$p.version
        fileName = [string]$p.fileName
        iniFileName = [string]$p.iniFileName
        sourcePath = ([string]$p.sourcePath) -replace '/', '\'
        architecture = [string]$p.architecture
        vtableIndex = $vtableIndex
        nativeClampMin = [decimal]$p.nativeClampMin
        nativeClampMax = [decimal]$p.nativeClampMax
        exports = @($p.exports)
        api = $apiName
        proxyKey = $proxyKey
        name = [string]$p.name
    }
    if ($p.PSObject.Properties['createDeviceVtableIndex']) { $out['createDeviceVtableIndex'] = [int]$p.createDeviceVtableIndex }
    if ($p.PSObject.Properties['resetVtableIndex']) { $out['resetVtableIndex'] = [int]$p.resetVtableIndex }
    if ($p.PSObject.Properties['stateBlockVtableIndex']) { $out['stateBlockVtableIndex'] = [int]$p.stateBlockVtableIndex }
    if ($p.PSObject.Properties['samplerState']) { $out['samplerState'] = [string]$p.samplerState }
    return [pscustomobject]$out
}

function Test-ClayPotatoProxyPackage {
    param(
        $Config = $null,
        [string]$Api = 'D3D11'
    )
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    $info = Get-ClayPotatoProxyInfo -Config $Config -Api $Api
    $errorText = ''
    if (-not $info.exists) {
        $errorText = "Pinned proxy DLL is missing: $($info.path)"
    } elseif (-not $info.expectedSha256) {
        $errorText = 'Proxy SHA256 is missing from config.'
    } elseif (-not $info.sha256Match) {
        $errorText = "Proxy SHA256 mismatch. Expected $($info.expectedSha256), got $($info.actualSha256)."
    }
    return [pscustomobject][ordered]@{
        ok = [bool]($errorText -eq '')
        info = $info
        error = $errorText
    }
}

# ==============================================================================
# Read-only PE and signature scanning
# ==============================================================================
function Get-ClayPotatoPeInfo {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [pscustomobject][ordered]@{
            isPe = $false; is64Bit = $false; architecture = ''; machine = ''; sha256 = ''
            fileSize = [int64]0; error = 'No path supplied.'; importedDlls = @(); apis = @()
            d3d9Imports = @(); d3d11Imports = @(); dxgiImports = @()
            dynamicD3D11LoadHint = $false; dynamicLoaderImports = @(); dynamicD3D11Strings = @(); dynamicD3D11EntryPoints = @()
            dynamicStringScanTruncated = $false; importEntries = @(); sections = @()
        }
    }
    $full = Get-ClayPotatoNormalizedPath -Path $Path
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        return [pscustomobject][ordered]@{
            isPe = $false; is64Bit = $false; architecture = ''; machine = ''; sha256 = ''
            fileSize = [int64]0; error = 'File not found.'; importedDlls = @(); apis = @()
            d3d9Imports = @(); d3d11Imports = @(); dxgiImports = @()
            dynamicD3D11LoadHint = $false; dynamicLoaderImports = @(); dynamicD3D11Strings = @(); dynamicD3D11EntryPoints = @()
            dynamicStringScanTruncated = $false; importEntries = @(); sections = @()
        }
    }
    $fi = Get-Item -LiteralPath $full -ErrorAction SilentlyContinue
    $cacheKey = $full.ToLowerInvariant()
    $stamp = if ($fi) { "$($fi.Length):$($fi.LastWriteTimeUtc.Ticks)" } else { '0:0' }
    if ($script:ClayPotatoPeCache.ContainsKey($cacheKey)) {
        $cached = $script:ClayPotatoPeCache[$cacheKey]
        if ($cached.Stamp -eq $stamp) { return $cached.Info }
    }
    $raw = [RigKit.ClayPotatoScan]::ProbePe($full)
    $importEntries = @()
    foreach ($e in @($raw.ImportEntries)) {
        if (-not $e) { continue }
        $importEntries += [pscustomobject][ordered]@{
            dll = [string]$e.Dll
            function = [string]$e.Function
            isOrdinal = [bool]$e.IsOrdinal
            iatRva = [int64]$e.IatRva
            iatRvaHex = [string]$e.IatRvaHex
            iatFileOffset = [int64]$e.IatFileOffset
            iatFileOffsetHex = [string]$e.IatFileOffsetHex
            nameRva = [int64]$e.NameRva
            nameRvaHex = [string]$e.NameRvaHex
            nameFileOffset = [int64]$e.NameFileOffset
            nameFileOffsetHex = [string]$e.NameFileOffsetHex
        }
    }
    $sections = @()
    foreach ($s in @($raw.Sections)) {
        if (-not $s) { continue }
        $sections += [pscustomobject][ordered]@{
            name = [string]$s.Name
            virtualAddress = [int64]$s.VirtualAddress
            virtualAddressHex = [string]$s.VirtualAddressHex
            virtualSize = [int64]$s.VirtualSize
            rawPointer = [int64]$s.PointerToRawData
            rawSize = [int64]$s.SizeOfRawData
            fileOffsetHex = [string]$s.FileOffsetHex
        }
    }
    $info = [pscustomobject][ordered]@{
        isPe = [bool]$raw.IsPe
        is64Bit = [bool]$raw.Is64Bit
        architecture = [string]$raw.Architecture
        machine = [string]$raw.Machine
        sha256 = [string]$raw.Sha256
        fileSize = [int64]$raw.FileSize
        error = [string]$raw.Error
        importedDlls = @($raw.ImportedDlls)
        apis = @($raw.DetectedApis)
        d3d9Imports = @($raw.D3D9Imports)
        d3d11Imports = @($raw.D3D11Imports)
        dxgiImports = @($raw.DxgiImports)
        dynamicD3D11LoadHint = [bool]$raw.DynamicD3D11LoadHint
        dynamicLoaderImports = @($raw.DynamicLoaderImports)
        dynamicD3D11Strings = @($raw.DynamicD3D11Strings)
        dynamicD3D11EntryPoints = @($raw.DynamicD3D11EntryPoints)
        dynamicStringScanTruncated = [bool]$raw.DynamicStringScanTruncated
        importEntries = @($importEntries)
        sections = @($sections)
    }
    $script:ClayPotatoPeCache[$cacheKey] = [pscustomobject]@{ Stamp = $stamp; Info = $info }
    return $info
}

function Invoke-ClayPotatoSignatureScan {
    param(
        [string]$Path,
        [object[]]$Catalog = @(),
        $Config = $null
    )
    if (@($Catalog).Count -eq 0) { $Catalog = Get-ClayPotatoSignatureCatalog }
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    $max = 8
    try { if ($null -ne $Config.safety.maxSignatureMatchesPerPattern) { $max = [int]$Config.safety.maxSignatureMatchesPerPattern } } catch { $max = 8 }
    $ids = New-Object System.Collections.Generic.List[string]
    $patterns = New-Object System.Collections.Generic.List[string]
    $byId = @{}
    foreach ($sig in @($Catalog)) {
        if (-not $sig -or -not $sig.id -or -not $sig.pattern) { continue }
        if ($ids.Count -ge 64) { break }
        $ids.Add([string]$sig.id)
        $patterns.Add([string]$sig.pattern)
        $byId[[string]$sig.id] = $sig
    }
    try {
        $raw = [RigKit.ClayPotatoScan]::ScanSignatures($Path, $ids.ToArray(), $patterns.ToArray(), $max)
    } catch {
        return [pscustomobject][ordered]@{
            ok = $false; error = $_.Exception.Message; scannedBytes = [int64]0
            patternsScanned = 0; matches = @()
        }
    }
    $matches = @()
    foreach ($m in @($raw.Matches)) {
        if (-not $m) { continue }
        $sig = $byId[[string]$m.Id]
        $features = @()
        $label = [string]$m.Id
        $category = ''
        $description = ''
        if ($sig) {
            $features = @($sig.features)
            $label = [string]$sig.label
            $category = [string]$sig.category
            $description = [string]$sig.description
        }
        $matches += [pscustomobject][ordered]@{
            id = [string]$m.Id
            label = $label
            category = $category
            description = $description
            features = @($features)
            pattern = [string]$m.Pattern
            encoding = [string]$m.Encoding
            section = [string]$m.Section
            fileOffset = [int64]$m.FileOffset
            fileOffsetHex = [string]$m.FileOffsetHex
            rva = [int64]$m.Rva
            rvaHex = [string]$m.RvaHex
        }
    }
    return [pscustomobject][ordered]@{
        ok = [bool]([string]::IsNullOrEmpty([string]$raw.Error))
        error = [string]$raw.Error
        scannedBytes = [int64]$raw.ScannedBytes
        patternsScanned = [int]$raw.PatternsScanned
        matches = @($matches)
    }
}

# ==============================================================================
# Config discovery (plaintext Engine.ini vs encrypted .ini.Encrypt)
# ==============================================================================
function Get-ClayPotatoProjectNames {
    param([string]$ExePath)
    $out = New-Object System.Collections.Generic.List[string]
    $exeBase = [System.IO.Path]::GetFileNameWithoutExtension([string]$ExePath)
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($exeBase) {
        $candidates.Add($exeBase)
        $clean = $exeBase -replace '-(Win64|Win32|Shipping).*$', ''
        $candidates.Add($clean)
        $candidates.Add(($clean -replace '(Client|Game)$', ''))
        $parts = $exeBase -split '[-_]'
        if ($parts.Count -gt 0) { $candidates.Add([string]$parts[0]) }
    }
    $dir = Split-Path -Parent ([string]$ExePath)
    $skipNames = '^(Win64|Win32|Binaries|WindowsClient|WindowsNoEditor|Windows|Game|bin|x64|x86|Saved|Config)$'
    for ($i = 0; $i -lt 4; $i++) {
        if ([string]::IsNullOrWhiteSpace($dir)) { break }
        $leaf = Split-Path -Leaf $dir
        if ($leaf -and $leaf -notmatch $skipNames) { $candidates.Add($leaf) }
        $parent = Split-Path -Parent $dir
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $dir) { break }
        $dir = $parent
    }
    foreach ($c in $candidates) {
        $n = ([string]$c).Trim()
        if ([string]::IsNullOrWhiteSpace($n) -or $n.Length -gt 80) { continue }
        if ($n.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { continue }
        if (-not ($out -contains $n)) { $out.Add($n) }
        if ($out.Count -ge 8) { break }
    }
    return @($out.ToArray())
}

function Test-ClayPotatoPlainTextFile {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $len = [int][Math]::Min([int64]512, $fs.Length)
            $buf = New-Object byte[] $len
            $read = 0
            while ($read -lt $len) {
                $n = $fs.Read($buf, $read, $len - $read)
                if ($n -le 0) { break }
                $read += $n
            }
        } finally {
            $fs.Dispose()
        }
        if ($read -eq 0) { return $true }
        if ($read -ge 2 -and (($buf[0] -eq 0xFF -and $buf[1] -eq 0xFE) -or ($buf[0] -eq 0xFE -and $buf[1] -eq 0xFF))) { return $false }
        $control = 0
        for ($i = 0; $i -lt $read; $i++) {
            $b = $buf[$i]
            if ($b -eq 0) { return $false }
            if ($b -lt 9 -or ($b -gt 13 -and $b -lt 32) -or $b -eq 127) { $control++ }
        }
        if ($control -gt [Math]::Max(2, [int]($read * 0.1))) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Get-ClayPotatoIniSections {
    param([string]$Path, [int]$MaxSections = 64)
    $out = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    try {
        $text = [System.IO.File]::ReadAllText($Path)
        $rx = [regex]'(?m)^[ \t]*\[([^\]\r\n]+)\][ \t\r]*$'
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        foreach ($m in $rx.Matches($text)) {
            if ($out.Count -ge $MaxSections) { break }
            $prefix = $text.Substring(0, $m.Index)
            $line = ([regex]::Matches($prefix, "`n")).Count + 1
            $out.Add([pscustomobject][ordered]@{
                name = $m.Groups[1].Value.Trim()
                line = $line
                charOffset = [int64]$m.Index
                byteOffset = [int64]$utf8.GetByteCount($prefix)
            })
        }
    } catch { }
    return @($out.ToArray())
}

function Find-ClayPotatoEncryptedConfigs {
    param(
        [string]$Root,
        [string[]]$EncryptedNames = @('Engine.ini.Encrypt'),
        [int]$MaxDepth = 6,
        [hashtable]$Budget = $null,
        [string]$SkipDirPattern = '^(node_modules|\.git|WinSxS|game|game copy|Content|Paks|Binaries|Screenshots|Crashes|Logs)$'
    )
    $out = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root -PathType Container)) { return @() }
    $wanted = @($EncryptedNames | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() })
    if ($wanted.Count -eq 0) { return @() }
    $rootFull = Get-ClayPotatoNormalizedPath -Path $Root
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ Path = $rootFull; Depth = 0 })
    while ($stack.Count -gt 0) {
        if ($Budget) {
            if ([int]$Budget.Dirs -ge [int]$Budget.Max) { $Budget.Truncated = $true; break }
            $Budget.Dirs = [int]$Budget.Dirs + 1
        }
        $item = $stack.Pop()
        try { $entries = [System.IO.Directory]::GetFileSystemEntries($item.Path) } catch { continue }
        foreach ($entry in $entries) {
            try {
                $attr = [System.IO.File]::GetAttributes($entry)
                if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    if ([int]$item.Depth -lt $MaxDepth) {
                        $leaf = [System.IO.Path]::GetFileName($entry)
                        if ($leaf -match $SkipDirPattern) { continue }
                        $stack.Push(@{ Path = $entry; Depth = [int]$item.Depth + 1 })
                    }
                } else {
                    $leaf = [System.IO.Path]::GetFileName($entry)
                    if ($wanted -contains $leaf.ToLowerInvariant()) {
                        $out.Add([pscustomobject][ordered]@{
                            path = $entry
                            fileName = $leaf
                            directory = [System.IO.Path]::GetDirectoryName($entry)
                            source = 'ProfileScan'
                        })
                    }
                }
            } catch { continue }
        }
    }
    return @($out.ToArray())
}

function Get-ClayPotatoConfigDiscovery {
    param([string]$ExePath, $Config = $null)
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    $exeFull = Get-ClayPotatoNormalizedPath -Path $ExePath
    $exeDir = Split-Path -Parent $exeFull
    $configFileNames = @($Config.noGrass.configFileNames | Where-Object { $_ })
    if ($configFileNames.Count -eq 0) { $configFileNames = @('Engine.ini') }
    $encryptedFileNames = @($Config.noGrass.encryptedFileNames | Where-Object { $_ })
    if ($encryptedFileNames.Count -eq 0) { $encryptedFileNames = @('Engine.ini.Encrypt') }
    $maxScanDirs = 350
    try { if ($null -ne $Config.safety.maxConfigScanDirectories) { $maxScanDirs = [int]$Config.safety.maxConfigScanDirectories } } catch { $maxScanDirs = 350 }
    $budget = @{ Dirs = 0; Max = $maxScanDirs; Truncated = $false }
    $warnings = New-Object System.Collections.Generic.List[string]
    $plainCandidates = New-Object System.Collections.Generic.List[object]
    $encryptedAll = New-Object System.Collections.Generic.List[object]
    $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $dirsToCheck = New-Object System.Collections.Generic.List[object]
    $subDirs = @('Saved\Config\WindowsClient', 'Saved\Config\WindowsNoEditor', 'Saved\Config\Windows')

    $anc = $exeDir
    for ($i = 0; $i -lt 3; $i++) {
        if ([string]::IsNullOrWhiteSpace($anc)) { break }
        foreach ($sub in $subDirs) {
            $p = Join-Path $anc $sub
            if (Test-Path -LiteralPath $p -PathType Container) {
                $dirsToCheck.Add([pscustomobject]@{ path = $p; source = 'GameSaved' })
            }
        }
        $parent = Split-Path -Parent $anc
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $anc) { break }
        $anc = $parent
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        foreach ($name in @(Get-ClayPotatoProjectNames -ExePath $exeFull)) {
            foreach ($sub in $subDirs) {
                $p = Join-Path (Join-Path $env:LOCALAPPDATA $name) $sub
                if (Test-Path -LiteralPath $p -PathType Container) {
                    $dirsToCheck.Add([pscustomobject]@{ path = $p; source = 'LocalAppData' })
                }
            }
        }
    }

    foreach ($d in $dirsToCheck) {
        if (-not $seenDirs.Add([string]$d.path)) { continue }
        foreach ($cf in $configFileNames) {
            $file = Join-Path ([string]$d.path) ([string]$cf)
            if (Test-Path -LiteralPath $file -PathType Leaf) {
                $plain = Test-ClayPotatoPlainTextFile -Path $file
                $fi = $null
                try { $fi = Get-Item -LiteralPath $file -ErrorAction Stop } catch { $fi = $null }
                $hasBlock = $false
                $sections = @()
                if ($plain) {
                    try { $txt = [System.IO.File]::ReadAllText($file); $hasBlock = $txt.Contains([string]$Config.noGrass.markerStart) } catch { }
                    try { $sections = @(Get-ClayPotatoIniSections -Path $file) } catch { $sections = @() }
                }
                $plainCandidates.Add([pscustomobject][ordered]@{
                    path = $file
                    fileName = [string]$cf
                    directory = [string]$d.path
                    source = [string]$d.source
                    plainText = [bool]$plain
                    size = if ($fi) { [int64]$fi.Length } else { [int64]0 }
                    lastWriteUtc = if ($fi) { $fi.LastWriteTimeUtc.ToString('o') } else { '' }
                    encryptedSibling = [bool](Test-Path -LiteralPath ($file + '.Encrypt') -PathType Leaf)
                    hasManagedBlock = [bool]$hasBlock
                    sections = @($sections)
                })
            }
        }
        foreach ($ef in $encryptedFileNames) {
            $ep = Join-Path ([string]$d.path) ([string]$ef)
            if (Test-Path -LiteralPath $ep -PathType Leaf) {
                $encryptedAll.Add([pscustomobject][ordered]@{
                    path = $ep; fileName = [string]$ef; directory = [string]$d.path; source = 'ConfigFolder'
                })
            }
        }
    }

    $anc = $exeDir
    for ($i = 0; $i -le 6; $i++) {
        if ([string]::IsNullOrWhiteSpace($anc)) { break }
        foreach ($rel in @('profile', 'launcher-data\profile', 'UserData')) {
            $pc = Join-Path $anc $rel
            if (Test-Path -LiteralPath $pc -PathType Container) {
                $found = @(Find-ClayPotatoEncryptedConfigs -Root $pc -EncryptedNames ([string[]]$encryptedFileNames) -MaxDepth 6 -Budget $budget)
                foreach ($f in $found) { if ($f) { $encryptedAll.Add($f) } }
            }
        }
        $parent = Split-Path -Parent $anc
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $anc) { break }
        $anc = $parent
    }

    $encryptedSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $encrypted = New-Object System.Collections.Generic.List[object]
    foreach ($e in $encryptedAll) {
        if ($encryptedSeen.Add([string]$e.path)) { $encrypted.Add($e) }
    }
    if ($budget.Truncated) {
        $warnings.Add("Bounded encrypted-config scan reached its $maxScanDirs directory limit; some profile folders may not have been checked.")
    }
    $sortedCandidates = @($plainCandidates | Sort-Object `
        @{ Expression = { if ($_.source -eq 'LocalAppData') { 0 } elseif ($_.source -eq 'GameSaved') { 1 } else { 2 } } }, `
        @{ Expression = { $_.path.Length } })
    $encryptedEngine = @($encrypted | Where-Object { $_.fileName -ieq 'Engine.ini.Encrypt' })
    return [pscustomobject][ordered]@{
        candidates = @($sortedCandidates)
        encrypted = @($encrypted.ToArray())
        encryptedEngineDetected = [bool]($encryptedEngine.Count -gt 0)
        warnings = @($warnings.ToArray())
        scanTruncated = [bool]$budget.Truncated
    }
}

# ==============================================================================
# Feature availability report
# ==============================================================================
function Get-ClayPotatoFeatureReport {
    param($Candidate, $Config = $null, [object[]]$Catalog = @(), [switch]$AllowDynamicD3D11)
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    if (@($Catalog).Count -eq 0) { $Catalog = Get-ClayPotatoSignatureCatalog }
    $proxyTest = Test-ClayPotatoProxyPackage -Config $Config -Api 'D3D11'
    $proxy9Test = Test-ClayPotatoProxyPackage -Config $Config -Api 'D3D9'
    $allowed = @('D3D11CreateDevice', 'D3D11CreateDeviceAndSwapChain')
    $allowed9 = @($Config.proxy9.exports | Where-Object { $_ })
    if ($allowed9.Count -eq 0) {
        $allowed9 = @(
            'Direct3DCreate9', 'Direct3DCreate9Ex', 'Direct3DCreate9On12', 'Direct3DCreate9On12Ex',
            'D3DPERF_BeginEvent', 'D3DPERF_EndEvent', 'D3DPERF_GetStatus', 'D3DPERF_QueryRepeatFrame',
            'D3DPERF_SetMarker', 'D3DPERF_SetOptions', 'D3DPERF_SetRegion', 'DebugSetLevel', 'DebugSetMute',
            'Direct3D9EnableMaximizedWindowedModeShim', 'Direct3DShaderValidatorCreate9',
            'PSGPError', 'PSGPSampleTexture'
        )
    }
    $d3d11Imports = @($Candidate.d3d11Imports | Where-Object { $_ })
    $d3d9Imports = @($Candidate.d3d9Imports | Where-Object { $_ })
    $unsupported11 = @($d3d11Imports | Where-Object { $_ -notin $allowed })
    $unsupported9 = @($d3d9Imports | Where-Object { $_ -notin $allowed9 })
    $apis = @($Candidate.apis)
    $dx11Detected = [bool](($apis -contains 'DX11') -or ($d3d11Imports.Count -gt 0))
    $dx9Detected = [bool](($apis -contains 'DX9') -or ($d3d9Imports.Count -gt 0))
    $dx11Supported = [bool]($dx11Detected -and $d3d11Imports.Count -gt 0 -and $unsupported11.Count -eq 0)
    $dx9Supported = [bool]($dx9Detected -and $d3d9Imports.Count -gt 0 -and $unsupported9.Count -eq 0)
    $dynamicLoaderImports = if ($Candidate.PSObject.Properties['dynamicLoaderImports']) { @($Candidate.dynamicLoaderImports | Where-Object { $_ }) } else { @() }
    $dynamicDllStrings = if ($Candidate.PSObject.Properties['dynamicD3D11Strings']) { @($Candidate.dynamicD3D11Strings | Where-Object { $_ }) } else { @() }
    $dynamicEntryPoints = if ($Candidate.PSObject.Properties['dynamicD3D11EntryPoints']) { @($Candidate.dynamicD3D11EntryPoints | Where-Object { $_ }) } else { @() }
    $dynamicTruncated = [bool]($Candidate.PSObject.Properties['dynamicStringScanTruncated'] -and [bool]$Candidate.dynamicStringScanTruncated)
    $dynamicHintRaw = [bool]($Candidate.PSObject.Properties['dynamicD3D11LoadHint'] -and [bool]$Candidate.dynamicD3D11LoadHint)
    $dynamicHint = [bool]($dynamicHintRaw -and [string]$Candidate.architecture -eq 'x64' -and $d3d11Imports.Count -eq 0)
    $dynamicOptInAvailable = [bool]$dynamicHint
    $dynamicOptInUsed = [bool]($AllowDynamicD3D11 -and $dynamicOptInAvailable -and -not $dx11Supported -and [string]$Candidate.architecture -eq 'x64')
    $dx11StaticSupported = [bool]$dx11Supported
    $dx11EffectiveSupported = [bool]($dx11Supported -or $dynamicOptInUsed)
    $requiredApis = @()
    if ($dx9Supported) { $requiredApis += 'DX9' }
    if ($dx11EffectiveSupported) { $requiredApis += 'DX11' }
    $incompatibleGame = Get-ClayPotatoIncompatibleGame -Candidate $Candidate -Config $Config
    $clayBlockers = New-Object System.Collections.Generic.List[string]
    $clayWarnings = New-Object System.Collections.Generic.List[string]
    if ([string]$Candidate.architecture -ne 'x64') {
        $clayBlockers.Add("Proxy supports x64 executables only; detected architecture is '$($Candidate.architecture)'.")
    }
    if ($incompatibleGame) {
        $clayBlockers.Add("Known incompatibility ($($incompatibleGame.name)): $($incompatibleGame.reason)")
    }
    if ($dynamicOptInUsed) {
        $clayWarnings.Add('Dynamic D3D11 load hint selected by explicit opt-in (d3d11.dll + D3D11CreateDevice strings with LoadLibrary/GetProcAddress imports). This is heuristic only: runtime loading may still fail, and the unsigned local d3d11.dll proxy may be rejected by anti-cheat or online game policies.')
    } elseif ($dynamicHint) {
        $clayWarnings.Add('Dynamic D3D11 load hint detected (d3d11.dll + D3D11CreateDevice strings with LoadLibrary/GetProcAddress imports). This is heuristic only and never automatic; D3D11 proxy install requires explicit opt-in and may still fail or be rejected by anti-cheat or online game policies.')
    }
    if (-not $dx11EffectiveSupported -and -not $dx9Supported) {
        $apiBlockerAdded = $false
        if ($dx11Detected) {
            if ($d3d11Imports.Count -eq 0) {
                $clayBlockers.Add('No static d3d11.dll imports were detected. The local D3D11 proxy needs D3D11CreateDevice or D3D11CreateDeviceAndSwapChain.')
                $apiBlockerAdded = $true
            } elseif ($unsupported11.Count -gt 0) {
                $clayBlockers.Add("Unsupported d3d11.dll imports detected: $($unsupported11 -join ', '). The pinned proxy exports only D3D11CreateDevice and D3D11CreateDeviceAndSwapChain.")
                $apiBlockerAdded = $true
            }
        }
        if ($dx9Detected) {
            if ($d3d9Imports.Count -eq 0) {
                $clayBlockers.Add('No static d3d9.dll imports were detected. The local D3D9 proxy needs a supported d3d9.dll export such as Direct3DCreate9 or D3DPERF_EndEvent.')
                $apiBlockerAdded = $true
            } elseif ($unsupported9.Count -gt 0) {
                $clayBlockers.Add("Unsupported d3d9.dll imports detected: $($unsupported9 -join ', '). The pinned D3D9 proxy exports the standard Direct3D 9 entry points and D3DPERF helpers.")
                $apiBlockerAdded = $true
            }
        }
        if ($dynamicHint -and -not $dynamicOptInUsed) {
            $clayBlockers.Add('No static d3d11.dll imports were detected. Dynamic D3D11 loading was inferred from d3d11.dll and D3D11CreateDevice strings plus LoadLibrary/GetProcAddress imports; the D3D11 proxy is opt-in only and may still fail or be rejected by anti-cheat or online services.')
            $apiBlockerAdded = $true
        }
        if (-not $dx11Detected -and -not $dx9Detected -and -not $dynamicHint) {
            $clayBlockers.Add('Direct3D 9 or Direct3D 11 was not detected in the PE import table.')
            $apiBlockerAdded = $true
        }
        if (-not $apiBlockerAdded) {
            $clayBlockers.Add('No supported static d3d9.dll or d3d11.dll imports were detected.')
        }
    } else {
        if ($dx11Detected -and -not $dx11Supported -and $unsupported11.Count -gt 0) {
            $clayWarnings.Add("D3D11 imports include unsupported functions: $($unsupported11 -join ', '). The D3D11 proxy will be skipped; supported D3D9 coverage still installs.")
        }
        if ($dx9Detected -and -not $dx9Supported -and $unsupported9.Count -gt 0) {
            $clayWarnings.Add("D3D9 imports include unsupported functions: $($unsupported9 -join ', '). The D3D9 proxy will be skipped; supported D3D11 coverage still installs.")
        }
    }
    if (($requiredApis -contains 'DX11') -and -not $proxyTest.ok) {
        $clayBlockers.Add("Proxy package check failed (D3D11): $($proxyTest.error)")
    }
    if (($requiredApis -contains 'DX9') -and -not $proxy9Test.ok) {
        $clayBlockers.Add("Proxy package check failed (D3D9): $($proxy9Test.error)")
    }
    if (-not (Test-ClayPotatoSafeGameDir -Directory ([string]$Candidate.directory))) {
        $clayBlockers.Add('Refusing to write into a Windows system directory.')
    }
    $clayStatus = if ($clayBlockers.Count -eq 0) { 'available' } else { 'blocked' }
    $requiredProxies = @()
    foreach ($apiName in @($requiredApis)) {
        $info = if ($apiName -eq 'DX9') { $proxy9Test.info } else { $proxyTest.info }
        $section = if ($apiName -eq 'DX9') { $Config.proxy9 } else { $Config.proxy }
        $isDynamicProxy = [bool]($apiName -eq 'DX11' -and $dynamicOptInUsed)
        $requiredProxies += [pscustomobject][ordered]@{
            api = $apiName
            proxyKey = [string]$info.proxyKey
            name = [string]$info.name
            fileName = [string]$info.fileName
            version = [string]$info.version
            vtableIndex = [int]$info.vtableIndex
            expectedSha256 = [string]$info.expectedSha256
            actualSha256 = [string]$info.actualSha256
            path = [string]$info.path
            sourcePath = [string]$info.sourcePath
            iniFileName = [string]$info.iniFileName
            biasMin = [decimal]$section.biasMin
            biasMax = [decimal]$section.biasMax
            nativeClampMin = [decimal]$section.nativeClampMin
            nativeClampMax = [decimal]$section.nativeClampMax
            exports = @($section.exports)
            dynamicOptIn = $isDynamicProxy
            detection = if ($isDynamicProxy) { 'dynamic-opt-in' } else { 'static' }
        }
    }
    $unsupported = @($unsupported11 + $unsupported9)
    $d3d9Offsets = @($Candidate.importEntries | Where-Object { $_.dll -ieq 'd3d9.dll' })
    $d3d11Offsets = @($Candidate.importEntries | Where-Object { $_.dll -ieq 'd3d11.dll' })
    $importOffsets = @($d3d11Offsets + $d3d9Offsets)
    $clay = [pscustomobject][ordered]@{
        id = 'clay-potato'
        label = 'Full Clay Potato (D3D9/D3D11 Sampler Bias Proxy)'
        status = $clayStatus
        available = [bool]($clayStatus -eq 'available')
        blockers = @($clayBlockers.ToArray())
        warnings = @($clayWarnings.ToArray())
        biasMin = [decimal]$Config.proxy.biasMin
        biasMax = [decimal]$Config.proxy.biasMax
        nativeClampMin = [decimal]$Config.proxy.nativeClampMin
        nativeClampMax = [decimal]$Config.proxy.nativeClampMax
        vtableIndex = [int]$Config.proxy.vtableIndex
        proxy = $proxyTest.info
        proxyError = $proxyTest.error
        proxy9 = $proxy9Test.info
        proxy9Error = $proxy9Test.error
        requiredProxies = @($requiredProxies)
        allowedImports = @($allowed)
        allowedD3D11Imports = @($allowed)
        allowedD3D9Imports = @($allowed9)
        detectedImports = @($d3d11Imports)
        detectedD3D11Imports = @($d3d11Imports)
        detectedD3D9Imports = @($d3d9Imports)
        unsupportedImports = @($unsupported)
        unsupportedD3D11Imports = @($unsupported11)
        unsupportedD3D9Imports = @($unsupported9)
        importOffsets = @($importOffsets)
        d3d11ImportOffsets = @($d3d11Offsets)
        d3d9ImportOffsets = @($d3d9Offsets)
        apiSupport = [pscustomobject][ordered]@{
            DX9 = [pscustomobject][ordered]@{
                detected = $dx9Detected
                supported = $dx9Supported
                required = [bool]($requiredApis -contains 'DX9')
                imports = @($d3d9Imports)
                unsupportedImports = @($unsupported9)
            }
            DX11 = [pscustomobject][ordered]@{
                detected = $dx11Detected
                supported = $dx11EffectiveSupported
                staticSupported = $dx11StaticSupported
                required = [bool]($requiredApis -contains 'DX11')
                imports = @($d3d11Imports)
                unsupportedImports = @($unsupported11)
                dynamicHintDetected = $dynamicHint
                dynamicOptInAvailable = $dynamicOptInAvailable
                dynamicOptInUsed = $dynamicOptInUsed
            }
        }
        dynamicD3D11Hint = $dynamicHint
        dynamicD3D11OptInAvailable = $dynamicOptInAvailable
        dynamicD3D11OptInUsed = $dynamicOptInUsed
        dynamicD3D11 = [pscustomobject][ordered]@{
            detected = [bool]$dynamicHint
            optInAvailable = [bool]$dynamicOptInAvailable
            optInUsed = [bool]$dynamicOptInUsed
            loaderImports = @($dynamicLoaderImports)
            dllStrings = @($dynamicDllStrings)
            entryPoints = @($dynamicEntryPoints)
            scanTruncated = [bool]$dynamicTruncated
            note = 'Heuristic only: d3d11.dll and D3D11CreateDevice strings plus LoadLibrary/GetProcAddress imports. Explicit opt-in is required; dynamic loading may still fail and unsigned proxies may be rejected by anti-cheat or online policies.'
        }
        incompatible = [bool]($null -ne $incompatibleGame)
        incompatibleName = if ($incompatibleGame) { [string]$incompatibleGame.name } else { '' }
        incompatibleReason = if ($incompatibleGame) { [string]$incompatibleGame.reason } else { '' }
        note = 'Static DX9/DX11 import detection plus opt-in dynamic D3D11 load hints. No live game memory is read or patched; sampler bias is applied inside the local proxy DLL(s).'
    }

    $noGrassBlockers = New-Object System.Collections.Generic.List[string]
    $noGrassWarnings = New-Object System.Collections.Generic.List[string]
    $discovery = $Candidate.configDiscovery
    $encrypted = @($discovery.encrypted)
    $encryptedEngine = @($encrypted | Where-Object { $_.fileName -ieq 'Engine.ini.Encrypt' })
    $plainEngine = @($discovery.candidates | Where-Object { $_.fileName -ieq 'Engine.ini' -and $_.plainText })
    $selectedConfig = $null
    $noGrassStatus = 'unavailable'
    if ($plainEngine.Count -gt 0) {
        $selectedConfig = $plainEngine[0]
        if ($selectedConfig.encryptedSibling) {
            $noGrassStatus = 'blocked'
            $noGrassBlockers.Add('An Engine.ini.Encrypt file sits beside the plaintext config; encrypted config handling is not supported.')
        } else {
            $noGrassStatus = 'available'
        }
        if ($selectedConfig.hasManagedBlock) {
            $noGrassStatus = 'blocked'
            $noGrassBlockers.Add('A RIGKIT no-grass block already exists in the selected Engine.ini without an active manifest.')
        }
        if ($noGrassStatus -eq 'available') {
            $otherEncrypted = @($encryptedEngine | Where-Object { ([string]$_.directory) -ine ([string]$selectedConfig.directory) })
            if ($otherEncrypted.Count -gt 0) {
                $noGrassWarnings.Add("Encrypted Engine.ini.Encrypt also detected outside the selected config folder ($($otherEncrypted[0].path)). RIGKIT will not read, decrypt, or edit encrypted configs; No Grass only edits the selected plaintext Engine.ini.")
            }
            if ($plainEngine.Count -gt 1) {
                $noGrassWarnings.Add("Multiple plaintext Engine.ini files were found; selected $($selectedConfig.path).")
            }
        }
    } elseif ($encryptedEngine.Count -gt 0) {
        $noGrassStatus = 'blocked'
        $noGrassBlockers.Add('Encrypted UE4 Engine.ini.Encrypt config detected. RIGKIT does not decrypt, edit, or bypass encrypted game configs.')
    } else {
        $noGrassStatus = 'unavailable'
        $noGrassBlockers.Add('No plaintext UE4 Engine.ini config was found near the game or in LocalAppData.')
    }
    if ($selectedConfig -and -not (Test-ClayPotatoSafeGameDir -Directory ([string]$selectedConfig.directory))) {
        $noGrassStatus = 'blocked'
        $noGrassBlockers.Add('Refusing to edit a config inside a Windows system directory.')
    }
    $detectedCvars = @()
    foreach ($m in @($Candidate.signatureMatches)) {
        if ($m.category -eq 'ue4-cvar' -and (@($m.features) -contains 'no-grass')) {
            if ($detectedCvars -notcontains $m.pattern) { $detectedCvars += [string]$m.pattern }
        }
    }
    $noGrass = [pscustomobject][ordered]@{
        id = 'no-grass'
        label = 'No Grass / Vegetation (UE4 Engine.ini)'
        status = $noGrassStatus
        available = [bool]($noGrassStatus -eq 'available')
        blockers = @($noGrassBlockers.ToArray())
        warnings = @($noGrassWarnings.ToArray())
        selectedConfig = $selectedConfig
        configCandidates = @($discovery.candidates)
        encryptedConfigs = @($encrypted)
        detectedCvars = @($detectedCvars)
        overrides = @($Config.noGrass.overrides)
        note = 'Config-file only. RIGKIT does not edit live memory, decrypt .ini.Encrypt files, or bypass launcher protection.'
    }
    return [pscustomobject][ordered]@{
        clayPotato = $clay
        noGrass = $noGrass
        proxyTest = $proxyTest
        proxy9Test = $proxy9Test
    }
}

# ==============================================================================
# Game candidates and bounded discovery
# ==============================================================================
function New-ClayPotatoGameCandidate {
    param(
        [string]$ExePath,
        [string]$Source = 'Manual',
        $Config = $null,
        [object[]]$Catalog = @(),
        [switch]$SkipSignatureScan
    )
    if ([string]::IsNullOrWhiteSpace($ExePath)) { return $null }
    $full = Get-ClayPotatoNormalizedPath -Path $ExePath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return $null }
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    if (@($Catalog).Count -eq 0) { $Catalog = Get-ClayPotatoSignatureCatalog }
    $pe = Get-ClayPotatoPeInfo -Path $full
    if ($SkipSignatureScan) {
        $sig = [pscustomobject][ordered]@{ ok = $true; error = ''; scannedBytes = [int64]0; patternsScanned = 0; matches = @() }
    } else {
        $sig = Invoke-ClayPotatoSignatureScan -Path $full -Catalog $Catalog -Config $Config
    }
    $discovery = [pscustomobject][ordered]@{
        candidates = @(); encrypted = @(); encryptedEngineDetected = $false; warnings = @(); scanTruncated = $false
    }
    if ($pe.isPe) {
        try { $discovery = Get-ClayPotatoConfigDiscovery -ExePath $full -Config $Config } catch { }
    }
    $candidate = [pscustomobject][ordered]@{
        name = [System.IO.Path]::GetFileNameWithoutExtension($full)
        exeName = [System.IO.Path]::GetFileName($full)
        exePath = $full
        directory = Split-Path -Parent $full
        architecture = [string]$pe.architecture
        bitness = if ($pe.architecture -eq 'x64') { 64 } elseif ($pe.architecture -eq 'x86') { 32 } else { 0 }
        machine = [string]$pe.machine
        sha256 = [string]$pe.sha256
        fileSize = [int64]$pe.fileSize
        apis = @($pe.apis)
        d3d9Imports = @($pe.d3d9Imports)
        d3d11Imports = @($pe.d3d11Imports)
        dxgiImports = @($pe.dxgiImports)
        dynamicD3D11LoadHint = [bool]$pe.dynamicD3D11LoadHint
        dynamicLoaderImports = @($pe.dynamicLoaderImports)
        dynamicD3D11Strings = @($pe.dynamicD3D11Strings)
        dynamicD3D11EntryPoints = @($pe.dynamicD3D11EntryPoints)
        dynamicStringScanTruncated = [bool]$pe.dynamicStringScanTruncated
        importedDlls = @($pe.importedDlls)
        importEntries = @($pe.importEntries)
        sections = @($pe.sections)
        signatureScan = $sig
        signatureMatches = @($sig.matches)
        configDiscovery = $discovery
        features = $null
        warnings = @()
        sources = @($Source)
    }
    $warnings = New-Object System.Collections.Generic.List[string]
    if (-not $pe.isPe -and $pe.error) { $warnings.Add("PE check failed: $($pe.error)") }
    if ($sig.error) { $warnings.Add("Signature scan note: $($sig.error)") }
    foreach ($w in @($discovery.warnings)) { if ($w) { $warnings.Add([string]$w) } }
    $features = Get-ClayPotatoFeatureReport -Candidate $candidate -Config $Config -Catalog $Catalog
    $candidate.features = $features
    $candidate.warnings = @($warnings.ToArray())
    return $candidate
}

function Find-ClayPotatoExeFiles {
    param(
        [string]$Root,
        [int]$MaxDepth = 5,
        [int]$MaxFiles = 300,
        [int]$MaxDirectories = 1200
    )
    $result = [ordered]@{ files = @(); truncated = $false; warnings = @() }
    $warnings = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root -PathType Container)) {
        return [pscustomobject]$result
    }
    $rootFull = Get-ClayPotatoNormalizedPath -Path $Root
    if ($env:SystemRoot -and (Test-ClayPotatoPathWithin -Path $rootFull -Parent $env:SystemRoot)) {
        $warnings.Add('Scan skipped: the Windows system directory is never scanned for game targets.')
        $result.warnings = @($warnings.ToArray())
        return [pscustomobject]$result
    }
    $files = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ Path = $rootFull; Depth = 0 })
    $dirCount = 0
    $truncated = $false
    $skipDirPattern = '^(\$RECYCLE\.BIN|System Volume Information|node_modules|\.git|WinSxS|redist|_CommonRedist|DirectX|DirectXRedist|Support|Docs|Documentation|Manual)$'
    while ($stack.Count -gt 0) {
        $item = $stack.Pop()
        $dirCount++
        if ($dirCount -gt $MaxDirectories) {
            $truncated = $true
            $warnings.Add("Folder scan stopped after $MaxDirectories directories (bounded read-only scan).")
            break
        }
        try { $entries = [System.IO.Directory]::GetFileSystemEntries($item.Path) } catch { continue }
        foreach ($entry in $entries) {
            try {
                $attr = [System.IO.File]::GetAttributes($entry)
                if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    if ([int]$item.Depth -lt $MaxDepth) {
                        $dirName = [System.IO.Path]::GetFileName($entry)
                        if ($dirName -match $skipDirPattern) { continue }
                        $stack.Push(@{ Path = $entry; Depth = [int]$item.Depth + 1 })
                    }
                } elseif ($entry -match '\.exe$') {
                    if ($files.Count -ge $MaxFiles) {
                        $truncated = $true
                        $warnings.Add("Executable scan stopped after $MaxFiles files in a folder (bounded read-only scan).")
                        break
                    }
                    $files.Add($entry)
                }
            } catch { continue }
        }
        if ($truncated) { break }
    }
    $result.files = @($files.ToArray())
    $result.truncated = $truncated
    $result.warnings = @($warnings.ToArray())
    return [pscustomobject]$result
}

function Select-ClayPotatoBestPeCandidate {
    param([object[]]$Candidates)
    $list = @($Candidates | Where-Object { $_ })
    if ($list.Count -eq 0) { return $null }
    $ranked = foreach ($c in $list) {
        $apis = @($c.pe.apis)
        $rank = 4
        if ($apis -contains 'DX11' -and $c.pe.architecture -eq 'x64') { $rank = 0 }
        elseif ($apis -contains 'DX11') { $rank = 1 }
        elseif ($c.pe.dynamicD3D11LoadHint -and $c.pe.architecture -eq 'x64') { $rank = 1 }
        elseif (@($apis | Where-Object { $_ -in @('DX9', 'DX10') }).Count -gt 0) { $rank = 2 }
        elseif ($apis -contains 'DX12') { $rank = 3 }
        $exeName = [System.IO.Path]::GetFileName([string]$c.exePath)
        $launcherPenalty = if ($exeName -match '(launcher|bootstrap|updater|patcher|setup|install|crash|report|helper|eac|battleye|easyanticheat)') { 1 } else { 0 }
        [pscustomobject]@{
            Candidate = $c
            Rank = $rank
            LauncherPenalty = $launcherPenalty
            Size = [int64]$c.pe.fileSize
            NameLen = ([string]$c.exePath).Length
            ExeName = $exeName
        }
    }
    $best = @($ranked | Sort-Object `
        @{ Expression = 'Rank'; Ascending = $true }, `
        @{ Expression = 'LauncherPenalty'; Ascending = $true }, `
        @{ Expression = 'Size'; Descending = $true }, `
        @{ Expression = 'NameLen'; Ascending = $true }, `
        @{ Expression = 'ExeName'; Ascending = $true } | Select-Object -First 1)
    if ($best.Count -eq 0) { return $null }
    return $best[0].Candidate
}

function Get-ClayPotatoBestPeCandidateInFolder {
    param(
        [string]$Root,
        [string]$Source = 'Manual',
        [int]$MaxDepth = 6,
        [int]$MaxFiles = 600,
        [int]$MaxInspections = 400
    )
    $warnings = New-Object System.Collections.Generic.List[string]
    $enum = Find-ClayPotatoExeFiles -Root $Root -MaxDepth $MaxDepth -MaxFiles $MaxFiles
    foreach ($w in @($enum.warnings)) { if ($w) { $warnings.Add([string]$w) } }
    $peCandidates = New-Object System.Collections.Generic.List[object]
    $inspected = 0
    foreach ($file in @($enum.files)) {
        if ($inspected -ge $MaxInspections) {
            $warnings.Add("Executable PE probe stopped after $MaxInspections files (bounded read-only scan).")
            break
        }
        $inspected++
        $pe = Get-ClayPotatoPeInfo -Path $file
        if (-not $pe.isPe) { continue }
        if (@($pe.apis).Count -eq 0 -and -not $pe.dynamicD3D11LoadHint) { continue }
        $peCandidates.Add([pscustomobject]@{ exePath = [string]$file; pe = $pe; source = $Source })
    }
    $best = Select-ClayPotatoBestPeCandidate -Candidates @($peCandidates.ToArray())
    return [pscustomobject][ordered]@{
        best = $best
        warnings = @($warnings.ToArray())
        truncated = [bool]$enum.truncated
    }
}

function New-ClayPotatoScanReport {
    param(
        [object[]]$Games = @(),
        [string[]]$Warnings = @(),
        [string[]]$SourcesUsed = @(),
        [string]$RequestedPath = ''
    )
    $gameList = @($Games | Where-Object { $_ })
    $warnList = @($Warnings | Where-Object { $_ })
    $sourceList = @($SourcesUsed | Where-Object { $_ })
    return [pscustomobject][ordered]@{
        kind = 'RigKitClayPotatoGameScan'
        version = 1
        readOnly = $true
        scannedAt = (Get-Date).ToString('o')
        requestedPath = $RequestedPath
        sourcesUsed = @($sourceList)
        count = $gameList.Count
        games = @($gameList)
        warnings = @($warnList)
        offsetPolicy = 'Read-only static PE/import and config file offsets only. No live process memory access, no anti-cheat bypass, and no encrypted config decryption.'
    }
}

function Get-ClayPotatoManualScan {
    param([string]$Path)
    $clean = ([string]$Path).Trim().Trim('"').Trim("'")
    if ([string]::IsNullOrWhiteSpace($clean)) { throw 'No manual path was supplied.' }
    $expanded = [Environment]::ExpandEnvironmentVariables($clean)
    try { $full = Get-ClayPotatoNormalizedPath -Path $expanded } catch { throw "Invalid manual path: $clean" }
    if (-not (Test-Path -LiteralPath $full)) { throw "Path not found: $full" }
    $warnings = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        if ($full -notmatch '\.exe$') { throw 'Manual target must be an .exe file or a folder.' }
        $pe = Get-ClayPotatoPeInfo -Path $full
        if ($pe.isPe -and (@($pe.apis).Count -gt 0 -or $pe.dynamicD3D11LoadHint)) {
            $cand = New-ClayPotatoGameCandidate -ExePath $full -Source 'Manual'
            return New-ClayPotatoScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full
        }
        $parent = Split-Path -Parent $full
        $bestInfo = Get-ClayPotatoBestPeCandidateInFolder -Root $parent -Source 'Manual' -MaxDepth 6 -MaxFiles 500 -MaxInspections 300
        foreach ($w in @($bestInfo.warnings)) { if ($w) { $warnings.Add([string]$w) } }
        if ($bestInfo.best) {
            $cand = New-ClayPotatoGameCandidate -ExePath ([string]$bestInfo.best.exePath) -Source 'Manual'
            $note = "Selected renderer '$([System.IO.Path]::GetFileName([string]$bestInfo.best.exePath))' instead of '$([System.IO.Path]::GetFileName($full))'."
            $cand.sources = @('Manual', 'BootstrapFallback')
            $warnings.Add($note)
            return New-ClayPotatoScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full
        }
        $cand = New-ClayPotatoGameCandidate -ExePath $full -Source 'Manual'
        $warnings.Add('Selected executable did not show Direct3D usage and no renderer executable was found in its folder.')
        return New-ClayPotatoScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full
    }
    if (Test-Path -LiteralPath $full -PathType Container) {
        $bestInfo = Get-ClayPotatoBestPeCandidateInFolder -Root $full -Source 'Manual' -MaxDepth 6 -MaxFiles 600 -MaxInspections 400
        foreach ($w in @($bestInfo.warnings)) { if ($w) { $warnings.Add([string]$w) } }
        if (-not $bestInfo.best) {
            $warnings.Add("No Direct3D game executable was found under '$full'.")
            return New-ClayPotatoScanReport -Games @() -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full
        }
        $cand = New-ClayPotatoGameCandidate -ExePath ([string]$bestInfo.best.exePath) -Source 'Manual'
        return New-ClayPotatoScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full
    }
    throw "Path is neither a file nor a folder: $full"
}

function Get-ClayPotatoSteamRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $registryPaths = @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')
    foreach ($reg in $registryPaths) {
        try {
            $props = Get-ItemProperty -LiteralPath $reg -ErrorAction Stop
            $p = ''
            if ($props.PSObject.Properties['SteamPath'] -and $props.SteamPath) { $p = [string]$props.SteamPath }
            elseif ($props.PSObject.Properties['InstallPath'] -and $props.InstallPath) { $p = [string]$props.InstallPath }
            if ($p) {
                $p = $p.Replace('/', '\')
                if ((Test-Path -LiteralPath $p -PathType Container) -and $seen.Add($p)) { $roots.Add($p) }
            }
        } catch { }
    }
    $baseRoots = @($roots.ToArray())
    foreach ($root in $baseRoots) {
        $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
        if (-not (Test-Path -LiteralPath $vdf -PathType Leaf)) { continue }
        try {
            $raw = Get-Content -LiteralPath $vdf -Raw -ErrorAction Stop
            foreach ($m in [regex]::Matches($raw, '"path"\s*"([^"]+)"')) {
                $p = $m.Groups[1].Value.Replace('\\', '\')
                if ((Test-Path -LiteralPath $p -PathType Container) -and $seen.Add($p)) { $roots.Add($p) }
            }
        } catch { }
    }
    return @($roots.ToArray())
}

function Get-ClayPotatoGameScan {
    param([string]$Path = '')
    if (-not [string]::IsNullOrWhiteSpace($Path)) { return Get-ClayPotatoManualScan -Path $Path }
    $warnings = New-Object System.Collections.Generic.List[string]
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $peCandidates = New-Object System.Collections.Generic.List[object]
    $exePaths = New-Object System.Collections.Generic.List[object]
    $procCount = 0
    try {
        foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
            if ($procCount -ge 40) { break }
            try {
                $p = [string]$proc.Path
                if ([string]::IsNullOrWhiteSpace($p)) { continue }
                if ($p -notmatch '\.exe$') { continue }
                if ($proc.Id -eq $PID) { continue }
                if ($env:SystemRoot -and (Test-ClayPotatoPathWithin -Path $p -Parent $env:SystemRoot)) { continue }
                $procCount++
                if ($seenPaths.Add($p)) { $exePaths.Add([pscustomobject]@{ exePath = $p; source = 'Running' }) }
            } catch { }
        }
    } catch { }
    $inspectBudget = @{ Inspected = 0; Max = 160; Exhausted = $false }
    foreach ($root in @(Get-ClayPotatoSteamRoots)) {
        if ($inspectBudget.Exhausted) { break }
        $common = Join-Path $root 'steamapps\common'
        if (-not (Test-Path -LiteralPath $common -PathType Container)) { continue }
        $gameDirs = @()
        try { $gameDirs = @(Get-ChildItem -LiteralPath $common -Directory -ErrorAction SilentlyContinue | Select-Object -First 18) } catch { $gameDirs = @() }
        foreach ($gd in $gameDirs) {
            if ($inspectBudget.Exhausted) { break }
            $enum = Find-ClayPotatoExeFiles -Root $gd.FullName -MaxDepth 4 -MaxFiles 20 -MaxDirectories 160
            foreach ($file in @($enum.files)) {
                if ([int]$inspectBudget.Inspected -ge [int]$inspectBudget.Max) { $inspectBudget.Exhausted = $true; break }
                $inspectBudget.Inspected = [int]$inspectBudget.Inspected + 1
                if ($seenPaths.Add([string]$file)) { $exePaths.Add([pscustomobject]@{ exePath = [string]$file; source = 'Steam' }) }
            }
        }
    }
    if ($inspectBudget.Exhausted) { $warnings.Add("Steam scan stopped after $($inspectBudget.Max) executable probes (bounded read-only scan).") }

    foreach ($item in $exePaths) {
        $pe = Get-ClayPotatoPeInfo -Path ([string]$item.exePath)
        if (-not $pe.isPe) { continue }
        if (@($pe.apis).Count -eq 0 -and -not $pe.dynamicD3D11LoadHint) { continue }
        $peCandidates.Add([pscustomobject]@{ exePath = [string]$item.exePath; pe = $pe; source = [string]$item.source })
    }

    $games = New-Object System.Collections.Generic.List[object]
    $picked = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $remaining = New-Object System.Collections.Generic.List[object]
    foreach ($c in @($peCandidates.ToArray())) { $remaining.Add($c) }
    $maxGames = 3
    while ($games.Count -lt $maxGames -and $remaining.Count -gt 0) {
        $best = Select-ClayPotatoBestPeCandidate -Candidates @($remaining.ToArray())
        if (-not $best) { break }
        $key = ([string]$best.exePath).ToLowerInvariant()
        # remove best from remaining
        $next = New-Object System.Collections.Generic.List[object]
        foreach ($c in $remaining) { if (([string]$c.exePath).ToLowerInvariant() -ne $key) { $next.Add($c) } }
        $remaining = $next
        if (-not $picked.Add($key)) { continue }
        $cand = New-ClayPotatoGameCandidate -ExePath ([string]$best.exePath) -Source ([string]$best.source)
        if ($cand) { $games.Add($cand) }
    }
    if ($remaining.Count -gt 0) { $warnings.Add("Showing $($games.Count) of $($picked.Count + $remaining.Count) discovered Direct3D candidates. Pass -GameScan <path> for a specific game.") }

    if ($games.Count -eq 0) {
        $warnings.Add('No running Direct3D game or Steam library game was found. Pass -GameScan <path> with a game .exe or folder.')
    }
    return New-ClayPotatoScanReport -Games @($games.ToArray()) -Warnings @($warnings.ToArray()) -SourcesUsed @('Running', 'Steam') -RequestedPath ''
}

function Format-ClayPotatoGameScanReport {
    param($Report)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('RIGKIT Clay Potato Lab - Read-Only Game Signature & Offset Scan')
    $sourcesText = if (@($Report.sourcesUsed).Count -gt 0) { @($Report.sourcesUsed) -join ', ' } else { 'none' }
    $lines.Add("Scanned: $($Report.scannedAt) | Sources: $sourcesText | Games: $($Report.count)")
    $lines.Add('Policy: read-only static PE/import and config offsets only; no live memory patch; no anti-cheat bypass; no config decryption.')
    if (@($Report.warnings).Count -gt 0) {
        $lines.Add('Scan notes:')
        foreach ($w in @($Report.warnings)) { $lines.Add("  - $w") }
    }
    if (@($Report.games).Count -eq 0) {
        $lines.Add('No game candidate found.')
        return @($lines.ToArray())
    }
    foreach ($g in @($Report.games)) {
        $lines.Add('')
        $lines.Add("Game: $($g.name) [$($g.architecture)]")
        $lines.Add("  Exe: $($g.exePath)")
        $apiText = if (@($g.apis).Count -gt 0) { @($g.apis) -join '+' } else { 'none' }
        $lines.Add("  Size: $($g.fileSize) bytes | APIs: $apiText | SHA256: $($g.sha256)")
        $clay = $g.features.clayPotato
        $ng = $g.features.noGrass
        $clayTag = if ($clay.available) { '[OK]' } else { '[BLOCKED]' }
        $proxyDesc = @($clay.requiredProxies | ForEach-Object { "$($_.api) $($_.fileName) v$($_.version) vtable[$($_.vtableIndex)]" }) -join ', '
        if (-not $proxyDesc) { $proxyDesc = 'no supported proxy selected' }
        $lines.Add("  Full Clay Potato $clayTag | bias 0.00 to +$([string]$clay.biasMax) | $proxyDesc")
        if ($clay.PSObject.Properties['dynamicD3D11Hint'] -and [bool]$clay.dynamicD3D11Hint) {
            $dynOptUsed = [bool]($clay.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$clay.dynamicD3D11OptInUsed)
            if ($dynOptUsed) {
                $lines.Add('    D3D11 dynamic hint: OPTED IN (experimental d3d11.dll proxy; heuristic only)')
            } else {
                $lines.Add('    D3D11 dynamic hint: DETECTED, OPT-IN REQUIRED (heuristic only; never automatic)')
            }
            $dynInfo = $clay.dynamicD3D11
            $evidence = @()
            if ($dynInfo -and @($dynInfo.dllStrings).Count -gt 0) { $evidence += @($dynInfo.dllStrings) }
            if ($dynInfo -and @($dynInfo.entryPoints).Count -gt 0) { $evidence += @($dynInfo.entryPoints) }
            if ($dynInfo -and @($dynInfo.loaderImports).Count -gt 0) { $evidence += @($dynInfo.loaderImports) }
            if ($evidence.Count -gt 0) { $lines.Add("    Evidence: $($evidence -join ', ')") }
            if ($dynInfo -and $dynInfo.scanTruncated) { $lines.Add('    Note: string scan was bounded/truncated (large file).') }
        }
        if ($clay.available) {
            if (@($clay.detectedImports).Count -gt 0) {
                $lines.Add("    D3D11 imports: $(@($clay.detectedImports) -join ', ')")
            }
            if (@($clay.detectedD3D9Imports).Count -gt 0) {
                $lines.Add("    D3D9 imports: $(@($clay.detectedD3D9Imports) -join ', ')")
            }
            foreach ($w in @($clay.warnings | Select-Object -First 2)) { $lines.Add("    Note: $w") }
        } else {
            foreach ($b in @($clay.blockers | Select-Object -First 2)) { $lines.Add("    Reason: $b") }
        }
        $offsets = @($clay.importOffsets)
        if ($offsets.Count -gt 0) {
            foreach ($o in @($offsets | Select-Object -First 8)) {
                $lines.Add("    Offset: $($o.function) IAT RVA $($o.iatRvaHex) file $($o.iatFileOffsetHex) hint/name RVA $($o.nameRvaHex) [$($o.dll)]")
            }
        } else {
            $lines.Add('    Offset: no d3d9.dll or d3d11.dll import entry detected')
        }
        $ngTag = if ($ng.available) { '[OK]' } elseif ($ng.status -eq 'blocked') { '[BLOCKED]' } else { '[UNAVAILABLE]' }
        $lines.Add("  No Grass / Vegetation $ngTag | config-file feature only")
        if ($ng.available -and $ng.selectedConfig) {
            $lines.Add("    Config: $($ng.selectedConfig.path)")
            $ss = @($ng.selectedConfig.sections | Where-Object { $_.name -ieq 'SystemSettings' } | Select-Object -First 1)
            if ($ss.Count -gt 0) {
                $lines.Add("    [SystemSettings] at line $($ss[0].line) | byte offset $($ss[0].byteOffset) | char offset $($ss[0].charOffset)")
            } else {
                $lines.Add('    [SystemSettings] not present yet; install would append it to the plaintext config')
            }
            $ngWarnings = @()
            if ($ng.PSObject.Properties['warnings']) { $ngWarnings = @($ng.warnings | Where-Object { $_ }) }
            foreach ($w in @($ngWarnings | Select-Object -First 2)) { $lines.Add("    Note: $w") }
        } else {
            foreach ($b in @($ng.blockers | Select-Object -First 2)) { $lines.Add("    Reason: $b") }
            if (@($ng.encryptedConfigs).Count -gt 0) {
                $lines.Add("    Encrypted config sample: $(@($ng.encryptedConfigs)[0].path)")
            }
        }
        if (@($ng.detectedCvars).Count -gt 0) {
            $lines.Add("    CVar strings detected: $(@($ng.detectedCvars) -join ', ')")
        }
        $matches = @($g.signatureMatches)
        if ($matches.Count -gt 0) {
            $lines.Add('  Signature offsets (read-only, capped per pattern):')
            foreach ($grp in @($matches | Group-Object id | Select-Object -First 12)) {
                $first = $grp.Group[0]
                $lines.Add("    $($first.id) [$($first.section)] file $($first.fileOffsetHex) RVA $($first.rvaHex) $($first.encoding) x$($grp.Count)")
            }
        } else {
            $lines.Add('  Signature offsets: no catalog pattern found (bounded read-only string scan)')
        }
    }
    return @($lines.ToArray())
}

# ==============================================================================
# Install planning (preview first, per-game files only)
# ==============================================================================
function ConvertTo-ClayPotatoBiasValue {
    param([object]$Value)
    $cfg = Get-ClayPotatoConfig
    $min = [decimal]$cfg.proxy.biasMin
    $max = [decimal]$cfg.proxy.biasMax
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return [decimal]0 }
    $text = ([string]$Value).Trim().Replace(',', '.')
    $parsed = [decimal]0
    $styles = [System.Globalization.NumberStyles]::AllowLeadingSign -bor [System.Globalization.NumberStyles]::AllowDecimalPoint
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $minLabel = $min.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
    $maxLabel = $max.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
    if (-not [decimal]::TryParse($text, $styles, $inv, [ref]$parsed)) {
        throw "Texture bias must be a number from $minLabel to $maxLabel."
    }
    $rounded = [decimal]::Round($parsed, 2)
    if ($rounded -lt $min -or $rounded -gt $max) {
        $minText = $min.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
        $maxText = $max.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
        throw "Texture bias must be from $minText to $maxText (local proxy range; official DXVK clamps at +1.0)."
    }
    return $rounded
}

function Format-ClayPotatoBiasValue {
    param([decimal]$Value)
    return $Value.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-ClayPotatoDefaultBiasPresets {
    return @(
        [pscustomobject]@{ name = 'Off';     value = 0.0;   description = 'Passthrough: proxy loads but the mip-bias vtable is not patched.' },
        [pscustomobject]@{ name = 'Subtle';  value = 1.0;   description = 'Official DXVK ceiling; very slight mip softening.' },
        [pscustomobject]@{ name = 'Light';   value = 3.0;   description = 'Gentle clay look; most texture detail stays readable.' },
        [pscustomobject]@{ name = 'Medium';  value = 6.0;   description = 'Noticeable soft clay; distant textures get blurrier.' },
        [pscustomobject]@{ name = 'Strong';  value = 10.0;  description = 'Heavy clay effect; strong low-resolution mip sampling.' },
        [pscustomobject]@{ name = 'Max';     value = 15.99; description = 'Maximum local proxy bias; native Direct3D upper clamp.' }
    )
}

function Get-ClayPotatoBiasPresets {
    $cfg = Get-ClayPotatoConfig
    $min = [decimal]$cfg.proxy.biasMin
    $max = [decimal]$cfg.proxy.biasMax
    $raw = @()
    if ($cfg.PSObject.Properties['biasPresets']) { $raw = @($cfg.biasPresets | Where-Object { $_ }) }
    if ($raw.Count -eq 0) { $raw = @(Get-ClayPotatoDefaultBiasPresets) }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($p in $raw) {
        if (-not $p -or -not $p.PSObject.Properties['name']) { continue }
        $name = ([string]$p.name).Trim()
        if (-not $name) { continue }
        $rawValue = if ($p.PSObject.Properties['value']) { $p.value } else { $null }
        try { $val = ConvertTo-ClayPotatoBiasValue -Value $rawValue } catch { continue }
        if ($val -lt $min -or $val -gt $max) { continue }
        $desc = if ($p.PSObject.Properties['description']) { ([string]$p.description).Trim() } else { '' }
        $out.Add([pscustomobject][ordered]@{
            name = $name
            value = $val
            valueText = Format-ClayPotatoBiasValue -Value $val
            description = $desc
        })
    }
    if ($out.Count -eq 0) {
        foreach ($p in @(Get-ClayPotatoDefaultBiasPresets)) {
            $val = ConvertTo-ClayPotatoBiasValue -Value $p.value
            $out.Add([pscustomobject][ordered]@{
                name = [string]$p.name
                value = $val
                valueText = Format-ClayPotatoBiasValue -Value $val
                description = [string]$p.description
            })
        }
    }
    return @($out.ToArray())
}

function Get-ClayPotatoDefaultTestedGames {
    return @(
        [pscustomobject][ordered]@{
            name = 'Paladins'
            status = 'Tested'
            executable = 'Paladins.exe'
            api = 'DX11 via dynamic D3D11 load hint (static DX9 imports)'
            proxies = @('d3d9.dll', 'd3d11.dll')
            biasTested = 'Tested at +0.00, +10.00, +15.99'
            noGrass = 'Clay-only fallback (no plaintext Engine.ini found)'
            notes = 'Static d3d9.dll imports plus dynamic D3D11 hint. Default preview selects d3d9.dll; type D3D11 during install to opt in to the experimental d3d11.dll proxy. Restart the game after install.'
        },
        [pscustomobject][ordered]@{
            name = 'FL84 Reborn'
            status = 'Tested'
            executable = 'SolarlandClient-Win64-Shipping.exe'
            api = 'DX9 + DX11 static imports'
            proxies = @('d3d9.dll', 'd3d11.dll')
            biasTested = 'Tested at +1.00, +3.00, +6.00, +15.99'
            noGrass = 'Plaintext Engine.ini available; separate Engine.ini.Encrypt left untouched'
            notes = 'Mixed static DX9/DX11 target; both proxies install together with one shared claypotato.ini. No Grass edits only the separate plaintext Engine.ini and leaves Engine.ini.Encrypt untouched. Restore an older clay-only manifest before reinstalling if you want No Grass.'
        },
        [pscustomobject][ordered]@{
            name = 'ROS Legacy'
            status = 'Blocked'
            executable = 'ros64.exe'
            api = 'DX9 static imports (blocked by game policy)'
            proxies = @('d3d9.dll')
            biasTested = 'Not allowed during gameplay (game notice rejects graphics proxy DLLs)'
            noGrass = 'Unavailable (no plaintext UE4 Engine.ini found)'
            notes = 'Mirae Labs Launcher / ROS Legacy shows a graphics proxy notice and refuses gameplay when a graphics proxy DLL is attached. RIGKIT marks this target blocked and does not bypass the notice.'
        }
    )
}

function Get-ClayPotatoDefaultIncompatibleGames {
    return @(
        [pscustomobject][ordered]@{
            name = 'ROS Legacy'
            executable = 'ros64.exe'
            pathContains = @('ROS Legacy')
            reason = 'ROS Legacy (Mirae Labs Launcher) shows a graphics proxy notice and refuses gameplay when a graphics proxy DLL is attached. Graphics debugging, frame capture, shader override, render override, and graphics proxy tools are not allowed during gameplay. RIGKIT does not bypass this policy.'
        }
    )
}

function Get-ClayPotatoIncompatibleGames {
    param($Config = $null)
    if (-not $Config) { try { $Config = Get-ClayPotatoConfig } catch { $Config = $null } }
    $raw = @()
    if ($Config -and $Config.PSObject.Properties['incompatibleGames']) {
        $raw = @($Config.incompatibleGames | Where-Object { $_ })
    }
    if ($raw.Count -eq 0) { $raw = @(Get-ClayPotatoDefaultIncompatibleGames) }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($g in $raw) {
        if (-not $g) { continue }
        $name = if ($g.PSObject.Properties['name'] -and $g.name) { ([string]$g.name).Trim() } else { '' }
        $executable = if ($g.PSObject.Properties['executable'] -and $g.executable) { ([string]$g.executable).Trim() } else { '' }
        $reason = if ($g.PSObject.Properties['reason'] -and $g.reason) { ([string]$g.reason).Trim() } else { '' }
        $pathContains = @()
        if ($g.PSObject.Properties['pathContains'] -and $g.pathContains) {
            $rawPaths = if ($g.pathContains -is [string]) { @($g.pathContains) } else { @($g.pathContains) }
            $pathContains = @($rawPaths | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        }
        if (-not $name) { $name = if ($executable) { $executable } else { 'Incompatible target' } }
        if (-not $reason) { $reason = 'This target is marked incompatible with local graphics proxy DLLs.' }
        $out.Add([pscustomobject][ordered]@{
            name = $name
            executable = $executable
            pathContains = @($pathContains)
            reason = $reason
        })
    }
    if ($out.Count -eq 0) {
        foreach ($g in @(Get-ClayPotatoDefaultIncompatibleGames)) {
            $out.Add([pscustomobject][ordered]@{
                name = [string]$g.name
                executable = [string]$g.executable
                pathContains = @($g.pathContains)
                reason = [string]$g.reason
            })
        }
    }
    return @($out.ToArray())
}

function Get-ClayPotatoIncompatibleGame {
    param($Candidate, $Config = $null)
    if (-not $Candidate) { return $null }
    $exeName = if ($Candidate.PSObject.Properties['exeName'] -and $Candidate.exeName) {
        [string]$Candidate.exeName
    } elseif ($Candidate.PSObject.Properties['exePath']) {
        [System.IO.Path]::GetFileName([string]$Candidate.exePath)
    } else { '' }
    $pathText = if ($Candidate.PSObject.Properties['exePath']) { [string]$Candidate.exePath } else { '' }
    foreach ($g in @(Get-ClayPotatoIncompatibleGames -Config $Config)) {
        if (-not $g) { continue }
        if ([string]::IsNullOrWhiteSpace($g.executable) -and @($g.pathContains).Count -eq 0) { continue }
        $exeMatch = (-not $g.executable) -or ($exeName -ieq [string]$g.executable)
        if (-not $exeMatch) { continue }
        $pathMatch = $true
        if (@($g.pathContains).Count -gt 0) {
            $pathMatch = $false
            foreach ($needle in @($g.pathContains)) {
                if ($needle -and $pathText.IndexOf([string]$needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $pathMatch = $true; break }
            }
        }
        if ($pathMatch) { return $g }
    }
    return $null
}

function Get-ClayPotatoTestedGames {
    $raw = @()
    try {
        $cfg = Get-ClayPotatoConfig
        if ($cfg.PSObject.Properties['testedGames']) { $raw = @($cfg.testedGames | Where-Object { $_ }) }
    } catch { }
    if ($raw.Count -eq 0) { $raw = @(Get-ClayPotatoDefaultTestedGames) }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($g in $raw) {
        if (-not $g -or -not $g.PSObject.Properties['name']) { continue }
        $name = ([string]$g.name).Trim()
        if (-not $name) { continue }
        $status = if ($g.PSObject.Properties['status']) { ([string]$g.status).Trim() } else { '' }
        if (-not $status) { $status = 'Tested' }
        $executable = if ($g.PSObject.Properties['executable']) { ([string]$g.executable).Trim() } else { '' }
        $api = if ($g.PSObject.Properties['api']) { ([string]$g.api).Trim() } else { '' }
        $proxies = @()
        if ($g.PSObject.Properties['proxies']) {
            $proxies = @($g.proxies | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        }
        $proxyText = if ($proxies.Count -gt 0) { $proxies -join ', ' } else { '' }
        $biasTested = if ($g.PSObject.Properties['biasTested']) { ([string]$g.biasTested).Trim() } else { '' }
        $noGrass = if ($g.PSObject.Properties['noGrass']) { ([string]$g.noGrass).Trim() } else { '' }
        $notes = if ($g.PSObject.Properties['notes']) { ([string]$g.notes).Trim() } else { '' }
        $out.Add([pscustomobject][ordered]@{
            name = $name
            status = $status
            executable = $executable
            api = $api
            proxies = @($proxies)
            proxyText = $proxyText
            biasTested = $biasTested
            noGrass = $noGrass
            notes = $notes
        })
    }
    if ($out.Count -eq 0) {
        foreach ($g in @(Get-ClayPotatoDefaultTestedGames)) {
            $proxyText = @($g.proxies | ForEach-Object { [string]$_ }) -join ', '
            $out.Add([pscustomobject][ordered]@{
                name = [string]$g.name
                status = [string]$g.status
                executable = [string]$g.executable
                api = [string]$g.api
                proxies = @($g.proxies)
                proxyText = $proxyText
                biasTested = [string]$g.biasTested
                noGrass = [string]$g.noGrass
                notes = [string]$g.notes
            })
        }
    }
    return @($out.ToArray())
}

function Get-ClayPotatoTextSha256 {
    param([string]$Text)
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $bytes = $utf8.GetBytes([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        $sb = New-Object System.Text.StringBuilder
        foreach ($b in $hash) { [void]$sb.Append($b.ToString('x2')) }
        return $sb.ToString()
    } finally {
        $sha.Dispose()
    }
}

function Get-ClayPotatoProxyIniContent {
    param($Config, [decimal]$Bias)
    $mode = if ($Config.proxy.mode) { [string]$Config.proxy.mode } else { 'Add' }
    $require = if ($Config.proxy.requireMips) { 1 } else { 0 }
    $skip = if ($Config.proxy.skipComparison) { 1 } else { 0 }
    $log = if ($Config.proxy.log) { 1 } else { 0 }
    $section = if ($Config.proxy.iniSection) { [string]$Config.proxy.iniSection } else { 'ClayPotato' }
    $lines = @(
        '; RIGKIT Clay Potato Lab - generated by RIGKIT v4.1.0',
        '; Experimental local D3D9/D3D11 sampler-bias proxy. NOT official DXVK.',
        '; Restore through RIGKIT; this file is recorded in a RIGKIT manifest.',
        "[$section]",
        "Bias=$(Format-ClayPotatoBiasValue -Value $Bias)",
        "Mode=$mode",
        "RequireMips=$require",
        "SkipComparison=$skip",
        "Log=$log"
    )
    return (($lines -join "`r`n") + "`r`n")
}

function Get-ClayPotatoNoGrassBlock {
    param($Config = $null)
    if (-not $Config) { $Config = Get-ClayPotatoConfig }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add([string]$Config.noGrass.markerStart)
    $lines.Add("[$([string]$Config.noGrass.section)]")
    foreach ($o in @($Config.noGrass.overrides)) {
        if ($o -and $o.name) { $lines.Add("$([string]$o.name)=$([string]$o.value)") }
    }
    $lines.Add([string]$Config.noGrass.markerEnd)
    return (($lines.ToArray() -join "`r`n") + "`r`n")
}

function Get-ClayPotatoEditedIniContent {
    param([string]$Original, [string]$Block)
    if ([string]::IsNullOrEmpty($Original)) { return $Block }
    $sep = if ($Original.EndsWith("`n")) { '' } else { "`r`n" }
    return ($Original + $sep + "`r`n" + $Block)
}

function Test-ClayPotatoGameRunning {
    param([string]$TargetExe)
    if ([string]::IsNullOrWhiteSpace($TargetExe)) { return $false }
    try { $exeFull = Get-ClayPotatoNormalizedPath -Path $TargetExe } catch { return $false }
    $exeName = [System.IO.Path]::GetFileNameWithoutExtension($exeFull)
    try {
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            try {
                if ($p.Path) {
                    $pFull = Get-ClayPotatoNormalizedPath -Path ([string]$p.Path)
                    if ($pFull -ieq $exeFull) { return $true }
                }
            } catch { }
            if ($exeName -and ($p.ProcessName -ieq $exeName)) { return $true }
        }
    } catch { }
    return $false
}

function Format-ClayPotatoLocalTimeText {
    param([string]$Timestamp)
    if ([string]::IsNullOrWhiteSpace($Timestamp)) { return '' }
    try {
        $dto = [System.DateTimeOffset]::Parse([string]$Timestamp, [System.Globalization.CultureInfo]::InvariantCulture)
        return $dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm')
    } catch {
        return [string]$Timestamp
    }
}

function Get-ClayPotatoManifestLastEdit {
    param($Manifest)
    $result = [ordered]@{
        kind = 'unknown'
        at = ''
        atDisplay = ''
        summary = 'No edit record'
        historyCount = 0
    }
    if (-not $Manifest) { return [pscustomobject]$result }
    $history = @()
    if ($Manifest.PSObject.Properties['biasHistory']) { $history = @($Manifest.biasHistory | Where-Object { $_ }) }
    $result.historyCount = [int]$history.Count
    $updatedAt = if ($Manifest.PSObject.Properties['updatedAt']) { [string]$Manifest.updatedAt } else { '' }
    $installedAt = if ($Manifest.PSObject.Properties['installedAt']) { [string]$Manifest.installedAt } else { '' }
    $uninstalledAt = if ($Manifest.PSObject.Properties['uninstalledAt']) { [string]$Manifest.uninstalledAt } else { '' }
    if ($Manifest.PSObject.Properties['uninstalled'] -and [bool]$Manifest.uninstalled -and $uninstalledAt) {
        $atDisplay = Format-ClayPotatoLocalTimeText -Timestamp $uninstalledAt
        $result.kind = 'uninstall'
        $result.at = $uninstalledAt
        $result.atDisplay = $atDisplay
        $result.summary = "Restored / uninstalled at $atDisplay"
        return [pscustomobject]$result
    }
    if ($history.Count -gt 0) {
        $last = $history[$history.Count - 1]
        $from = if ($last.PSObject.Properties['from']) { [string]$last.from } else { '' }
        $to = if ($last.PSObject.Properties['to']) { [string]$last.to } else { '' }
        $at = if ($last.PSObject.Properties['at']) { [string]$last.at } else { '' }
        if (-not $at) { $at = $updatedAt }
        $atDisplay = Format-ClayPotatoLocalTimeText -Timestamp $at
        $result.kind = 'bias'
        $result.at = $at
        $result.atDisplay = $atDisplay
        $result.summary = "Bias +$from -> +$to"
        if ($atDisplay) { $result.summary += " at $atDisplay" }
        return [pscustomobject]$result
    }
    if ($updatedAt) {
        $atDisplay = Format-ClayPotatoLocalTimeText -Timestamp $updatedAt
        $result.kind = 'update'
        $result.at = $updatedAt
        $result.atDisplay = $atDisplay
        $result.summary = "Updated at $atDisplay"
        return [pscustomobject]$result
    }
    if ($installedAt) {
        $atDisplay = Format-ClayPotatoLocalTimeText -Timestamp $installedAt
        $result.kind = 'install'
        $result.at = $installedAt
        $result.atDisplay = $atDisplay
        $result.summary = "Installed at $atDisplay"
        return [pscustomobject]$result
    }
    return [pscustomobject]$result
}

function Get-ClayPotatoManifestList {
    param([switch]$IncludeUninstalled)
    $dir = $script:ClayPotatoBackupDir
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $files = @()
    try { $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) } catch { return @() }
    foreach ($f in $files) {
        try {
            $m = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch { continue }
        if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitClayPotatoManifest') { continue }
        $uninstalled = $false
        if ($m.PSObject.Properties['uninstalled']) { $uninstalled = [bool]$m.uninstalled }
        if (-not $IncludeUninstalled -and $uninstalled) { continue }
        $lastEdit = Get-ClayPotatoManifestLastEdit -Manifest $m
        $out.Add([pscustomobject][ordered]@{
            manifestPath = $f.FullName
            manifest = $m
            active = (-not $uninstalled)
            gameName = if ($m.PSObject.Properties['gameName']) { [string]$m.gameName } else { '' }
            targetExe = if ($m.PSObject.Properties['targetExe']) { [string]$m.targetExe } else { '' }
            targetDir = if ($m.PSObject.Properties['targetDir']) { [string]$m.targetDir } else { '' }
            bias = if ($m.PSObject.Properties['bias']) { [string]$m.bias } else { '' }
            noGrass = [bool]($m.PSObject.Properties['includeNoGrass'] -and $m.includeNoGrass)
            noGrassSkipped = [bool]($m.PSObject.Properties['noGrassSkipped'] -and $m.noGrassSkipped)
            installedAt = if ($m.PSObject.Properties['installedAt']) { [string]$m.installedAt } else { '' }
            updatedAt = if ($m.PSObject.Properties['updatedAt']) { [string]$m.updatedAt } else { '' }
            uninstalledAt = if ($m.PSObject.Properties['uninstalledAt']) { [string]$m.uninstalledAt } else { '' }
            lastEdit = [string]$lastEdit.summary
            lastEditKind = [string]$lastEdit.kind
            lastEditAt = [string]$lastEdit.atDisplay
            biasHistoryCount = [int]$lastEdit.historyCount
            proxies = if ($m.PSObject.Properties['proxies']) { @($m.proxies | Where-Object { $_ -and $_.name } | ForEach-Object { [string]$_.name }) } else { @() }
            uninstalled = $uninstalled
        })
    }
    return @($out.ToArray())
}

function Get-ClayPotatoActiveManifestForDir {
    param([string]$Directory)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return $null }
    try { $full = Get-ClayPotatoNormalizedPath -Path $Directory } catch { return $null }
    foreach ($entry in @(Get-ClayPotatoManifestList)) {
        try {
            $md = Get-ClayPotatoNormalizedPath -Path ([string]$entry.manifest.targetDir)
            if ($md -ieq $full) { return $entry }
        } catch { continue }
    }
    return $null
}

function Get-ClayPotatoSafeSlug {
    param([string]$Text, [string]$Fallback = 'game')
    $s = ([string]$Text -replace '[^A-Za-z0-9._-]+', '_').Trim('_', '.', '-')
    if (-not $s) { $s = $Fallback }
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40).TrimEnd('_', '.', '-') }
    if (-not $s) { $s = 'game' }
    return $s
}

function New-ClayPotatoInstallPlan {
    param(
        $Game,
        [object]$Bias = 0,
        [switch]$IncludeNoGrass,
        [switch]$AllowDynamicD3D11
    )
    if (-not $Game -or -not $Game.PSObject.Properties['exePath'] -or [string]::IsNullOrWhiteSpace([string]$Game.exePath)) {
        throw 'A game target is required.'
    }
    try { $exe = Get-ClayPotatoNormalizedPath -Path ([string]$Game.exePath) } catch { throw 'Invalid game executable path.' }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Game executable not found: $exe" }
    $targetDir = Split-Path -Parent $exe
    $gameName = if ($Game.PSObject.Properties['name'] -and $Game.name) { [string]$Game.name } else { [System.IO.Path]::GetFileNameWithoutExtension($exe) }
    $cfg = Get-ClayPotatoConfig
    $biasValue = ConvertTo-ClayPotatoBiasValue -Value $Bias
    $biasText = Format-ClayPotatoBiasValue -Value $biasValue

    $features = Get-ClayPotatoFeatureReport -Candidate $Game -Config $cfg -AllowDynamicD3D11:$AllowDynamicD3D11
    $clay = $features.clayPotato
    $ng = $features.noGrass
    $blockers = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]

    foreach ($b in @($clay.blockers)) { if ($b) { $blockers.Add([string]$b) } }
    if (-not (Test-ClayPotatoSafeGameDir -Directory $targetDir)) {
        $blockers.Add('Refusing to write into a Windows system directory.')
    }
    if (Test-ClayPotatoGameRunning -TargetExe $exe) {
        $blockers.Add('The game executable is currently running. Close the game before installing.')
    }
    $activeManifest = Get-ClayPotatoActiveManifestForDir -Directory $targetDir
    if ($activeManifest) {
        $blockers.Add('A RIGKIT Clay Potato manifest is already active for this folder. Restore it before installing again.')
    }

    $iniFileName = if ($cfg.proxy.iniFileName) { [string]$cfg.proxy.iniFileName } else { 'claypotato.ini' }
    $allowedNameList = New-Object System.Collections.Generic.List[string]
    foreach ($wrapperName in @($cfg.proxy.fileName, $cfg.proxy9.fileName, $cfg.proxy.iniFileName, $cfg.proxy9.iniFileName)) {
        if ([string]::IsNullOrWhiteSpace([string]$wrapperName)) { continue }
        $lowerName = ([string]$wrapperName).ToLowerInvariant()
        if (-not $allowedNameList.Contains($lowerName)) { $allowedNameList.Add($lowerName) }
    }
    $allowedWrapper = @($allowedNameList.ToArray())
    $required = New-Object System.Collections.Generic.List[object]
    $conflicts = New-Object System.Collections.Generic.List[object]

    $proxyInfo = $clay.proxy
    foreach ($rp in @($clay.requiredProxies)) {
        if (-not $rp) { continue }
        $proxyFileName = [string]$rp.fileName
        $required.Add([pscustomobject][ordered]@{
            name = $proxyFileName
            kind = 'proxy'
            api = [string]$rp.api
            proxyKey = [string]$rp.proxyKey
            version = [string]$rp.version
            vtableIndex = [int]$rp.vtableIndex
            sourcePath = [string]$rp.path
            expectedSha256 = [string]$rp.expectedSha256
            dynamicOptIn = [bool]($rp.PSObject.Properties['dynamicOptIn'] -and [bool]$rp.dynamicOptIn)
            detection = if ($rp.PSObject.Properties['detection'] -and $rp.detection) { [string]$rp.detection } else { 'static' }
            content = ''
            destinationPath = (Join-Path $targetDir $proxyFileName)
        })
    }
    $iniContent = Get-ClayPotatoProxyIniContent -Config $cfg -Bias $biasValue
    $required.Add([pscustomobject][ordered]@{
        name = $iniFileName
        kind = 'ini'
        sourcePath = ''
        expectedSha256 = (Get-ClayPotatoTextSha256 -Text $iniContent)
        content = $iniContent
        destinationPath = (Join-Path $targetDir $iniFileName)
    })
    foreach ($rf in $required) {
        $dest = [string]$rf.destinationPath
        if (-not (Test-ClayPotatoPathWithin -Path $dest -Parent $targetDir)) {
            $blockers.Add("Destination escaped the game folder: $dest")
            continue
        }
        if (Test-Path -LiteralPath $dest) {
            $isDir = Test-Path -LiteralPath $dest -PathType Container
            $isReparse = $false
            $size = [int64]0
            $hash = ''
            if (-not $isDir) {
                $fi = Get-Item -LiteralPath $dest -ErrorAction SilentlyContinue
                if ($fi) {
                    $size = [int64]$fi.Length
                    $isReparse = (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
                }
                $hash = Get-ClayPotatoSha256 -Path $dest
            }
            if ($isReparse) {
                $blockers.Add("Existing $($rf.name) is a reparse point. RIGKIT refuses to overwrite it.")
            } elseif ($isDir) {
                $blockers.Add("Existing $($rf.name) is a directory, not a file. RIGKIT refuses to replace it.")
            }
            $conflicts.Add([pscustomobject][ordered]@{
                name = [string]$rf.name
                path = $dest
                isDirectory = [bool]$isDir
                isReparsePoint = [bool]$isReparse
                sizeBytes = $size
                sha256 = $hash
            })
        }
    }

    $configEdit = $null
    $noGrassRequested = [bool]$IncludeNoGrass
    $noGrassSkipped = $false
    $noGrassSkipReasons = New-Object System.Collections.Generic.List[string]
    if ($IncludeNoGrass) {
        $ngReasons = New-Object System.Collections.Generic.List[string]
        if (-not $ng.available -or -not $ng.selectedConfig) {
            $ngBlockers = @($ng.blockers | Where-Object { $_ })
            if ($ngBlockers.Count -gt 0) {
                foreach ($b in $ngBlockers) { $ngReasons.Add([string]$b) }
            } else {
                $ngReasons.Add('No plaintext UE4 Engine.ini config was found.')
            }
        } else {
            $cfgPath = [string]$ng.selectedConfig.path
            $cfgOk = $true
            if (-not (Test-ClayPotatoPlainTextFile -Path $cfgPath)) {
                $ngReasons.Add('Selected Engine.ini is not readable plaintext; no-grass editing is blocked.')
                $cfgOk = $false
            } elseif ([string]$ng.selectedConfig.fileName -ine 'Engine.ini') {
                $ngReasons.Add('Selected config is not Engine.ini; no-grass editing is blocked.')
                $cfgOk = $false
            }
            if ($cfgOk) {
                $originalText = ''
                try { $originalText = [System.IO.File]::ReadAllText($cfgPath) } catch { $ngReasons.Add("Could not read selected Engine.ini: $($_.Exception.Message)"); $cfgOk = $false }
                if ($cfgOk -and $originalText.Contains([string]$cfg.noGrass.markerStart)) {
                    $ngReasons.Add('A RIGKIT no-grass block already exists in the selected Engine.ini.')
                    $cfgOk = $false
                }
                if ($cfgOk) {
                    $block = Get-ClayPotatoNoGrassBlock -Config $cfg
                    $editedText = Get-ClayPotatoEditedIniContent -Original $originalText -Block $block
                    $fi = Get-Item -LiteralPath $cfgPath -ErrorAction SilentlyContinue
                    $utf8Probe = New-Object System.Text.UTF8Encoding($false)
                    $configEdit = [pscustomobject][ordered]@{
                        name = [System.IO.Path]::GetFileName($cfgPath)
                        path = $cfgPath
                        directory = Split-Path -Parent $cfgPath
                        source = [string]$ng.selectedConfig.source
                        section = [string]$cfg.noGrass.section
                        originalText = $originalText
                        editedText = $editedText
                        originalSha256 = Get-ClayPotatoSha256 -Path $cfgPath
                        originalSizeBytes = if ($fi) { [int64]$fi.Length } else { [int64]0 }
                        editedSha256 = Get-ClayPotatoTextSha256 -Text $editedText
                        editedSizeBytes = [int64]$utf8Probe.GetByteCount($editedText)
                        backupName = 'Engine.ini'
                    }
                }
            }
        }
        if ($ngReasons.Count -gt 0) {
            $noGrassSkipped = $true
            foreach ($r in $ngReasons) { $noGrassSkipReasons.Add([string]$r) }
        }
    }
    $effectiveNoGrass = [bool]($IncludeNoGrass -and $configEdit)

    $warnings.Add('Experimental and educational only. Full Clay Potato uses local unsigned proxy DLL(s) (d3d9.dll and/or d3d11.dll as selected for the game), NOT official DXVK.')
    $warnings.Add('Anti-cheat and online game policies may reject local proxy DLLs. Use only on games you own and accept the risk.')
    $warnings.Add('Overlays (Steam, Discord, RTSS, MSI Afterburner, Game Bar) can conflict with local proxy DLL(s).')
    $warnings.Add('Texture bias changes mip sampling only. Native resolution is preserved; no resolution scaling or automatic clay preset is applied.')
    $warnings.Add('Results vary by game and no FPS gain is promised. Close the game before installing; restart it after install.')
    if ($biasValue -eq 0) {
        $warnings.Add('Bias is 0.00: the proxy will be installed but left in passthrough mode (vtable not patched).')
    } else {
        $warnings.Add("Texture bias +$biasText will be written to $iniFileName. Valid local proxy range is 0.00 to +$([string]$cfg.proxy.biasMax); the DLL clamps mip bias to -16.0 to +15.99.")
    }
    if ($IncludeNoGrass -and $configEdit) {
        $warnings.Add("No Grass will append a marked [$($cfg.noGrass.section)] block to the plaintext config: $($configEdit.path)")
        $warnings.Add('No Grass removes field grass/foliage assets through UE4 cvars only. Results vary by game; some games may ignore cvars or regenerate configs on launch.')
    }
    if ($noGrassRequested -and $noGrassSkipped) {
        $warnings.Add("No Grass skipped for this install; Clay Potato will install clay-only without config edits. Reason: $(@($noGrassSkipReasons.ToArray()) -join ' ')")
    }
    if ($conflicts.Count -gt 0) {
        $warnings.Add('Existing wrapper file(s) will be backed up and replaced only after explicit OVERWRITE approval. Restore brings the backed-up files back.')
    }
    $warnings.Add('Files are written only inside the selected game folder and, when No Grass is included, the selected plaintext Engine.ini. RIGKIT never writes to System32 or SysWOW64.')
    if ($ng.PSObject.Properties['warnings']) {
        foreach ($ngw in @($ng.warnings | Where-Object { $_ })) {
            if ([string]$ngw -and -not ($warnings -contains [string]$ngw)) { $warnings.Add([string]$ngw) }
        }
    }
    if ($ng.encryptedEngineDetected -and -not $ng.available -and (-not $IncludeNoGrass -or $noGrassSkipped)) {
        $warnings.Add('Encrypted UE4 config (.ini.Encrypt) detected. No Grass stays blocked for encrypted profiles; RIGKIT never decrypts or bypasses them.')
    }
    foreach ($cw in @($clay.warnings | Where-Object { $_ })) { $warnings.Add([string]$cw) }

    $canInstall = [bool]($blockers.Count -eq 0)
    return [pscustomobject][ordered]@{
        kind = 'RigKitClayPotatoInstallPlan'
        game = $Game
        gameName = $gameName
        targetExe = $exe
        targetDir = $targetDir
        architecture = [string]$Game.architecture
        apis = @($Game.apis)
        bias = $biasText
        biasValue = $biasValue
        includeNoGrass = $effectiveNoGrass
        requestedNoGrass = [bool]$noGrassRequested
        noGrassSkipped = [bool]$noGrassSkipped
        noGrassSkipReasons = @($noGrassSkipReasons.ToArray())
        dynamicD3D11Hint = [bool]$clay.dynamicD3D11Hint
        dynamicD3D11OptInAvailable = [bool]$clay.dynamicD3D11OptInAvailable
        dynamicD3D11OptInUsed = [bool]$clay.dynamicD3D11OptInUsed
        dynamicD3D11 = $clay.dynamicD3D11
        featureReport = $features
        proxy = $proxyInfo
        proxies = @($clay.requiredProxies)
        requiredFiles = @($required.ToArray())
        conflicts = @($conflicts.ToArray())
        configEdit = $configEdit
        warnings = @($warnings.ToArray())
        blockers = @($blockers.ToArray())
        canInstall = $canInstall
        requiresOverwrite = [bool]($conflicts.Count -gt 0)
        readyToInstall = [bool]$canInstall
        activeManifest = $activeManifest
        allowedWrapperNames = @($allowedWrapper)
    }
}

function Format-ClayPotatoInstallPlan {
    param($Plan)
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Plan) { return @('No Clay Potato install plan available.') }
    $lines.Add('RIGKIT Clay Potato Lab - Install Preview (read-only)')
    $lines.Add("Game: $($Plan.gameName) [$($Plan.architecture)]")
    $lines.Add("Target: $($Plan.targetExe)")
    $proxyParts = @($Plan.proxies | ForEach-Object {
        $suffix = if ($_.PSObject.Properties['dynamicOptIn'] -and [bool]$_.dynamicOptIn) { ' (dynamic opt-in)' } else { '' }
        "$($_.api) $($_.fileName) vtable[$($_.vtableIndex)]$suffix"
    }) -join ', '
    if (-not $proxyParts) { $proxyParts = "no supported proxy selected" }
    $lines.Add("Texture bias: +$($Plan.bias) (local proxy: $proxyParts)")
    $dynUsed = [bool]($Plan.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$Plan.dynamicD3D11OptInUsed)
    $dynAvail = [bool]($Plan.PSObject.Properties['dynamicD3D11OptInAvailable'] -and [bool]$Plan.dynamicD3D11OptInAvailable)
    if ($dynUsed) {
        $lines.Add('D3D11 dynamic hint: OPTED IN (experimental d3d11.dll proxy; heuristic only, may still fail or be rejected by anti-cheat/online services)')
    } elseif ($dynAvail) {
        $lines.Add('D3D11 dynamic hint: DETECTED, OPT-IN REQUIRED (heuristic only; d3d11.dll proxy is never added automatically)')
    }
    $ngState = if ($Plan.includeNoGrass) { 'ON (plaintext Engine.ini block)' } elseif ($Plan.PSObject.Properties['noGrassSkipped'] -and $Plan.noGrassSkipped) { 'SKIPPED (requested ON; clay-only fallback, no config edit)' } else { 'OFF' }
    $lines.Add("No Grass / Vegetation: $ngState")
    $lines.Add('')
    $lines.Add('Files:')
    foreach ($rf in @($Plan.requiredFiles)) {
        $tag = if ($rf.kind -eq 'proxy') { '[PROXY DLL]' } else { '[INI]' }
        $lines.Add("  $tag $($rf.name) -> $($rf.destinationPath)")
    }
    if ($Plan.configEdit) {
        $lines.Add("  [CONFIG] $($Plan.configEdit.name) -> $($Plan.configEdit.path)")
        $lines.Add("    section [$($Plan.configEdit.section)], marker block appended; original config is backed up.")
    }
    if (@($Plan.conflicts).Count -gt 0) {
        $lines.Add('')
        $lines.Add('Existing files that need OVERWRITE approval:')
        foreach ($c in @($Plan.conflicts)) {
            $lines.Add("  [CONFLICT] $($c.name) ($($c.sizeBytes) bytes) sha256 $($c.sha256)")
        }
    }
    if (@($Plan.blockers).Count -gt 0) {
        $lines.Add('')
        $lines.Add('Blockers:')
        foreach ($b in @($Plan.blockers)) { $lines.Add("  [BLOCKED] $b") }
    }
    if (@($Plan.warnings).Count -gt 0) {
        $lines.Add('')
        $lines.Add('Warnings:')
        foreach ($w in @($Plan.warnings)) { $lines.Add("  [WARN] $w") }
    }
    $lines.Add('')
    if ($Plan.canInstall) {
        if ($Plan.requiresOverwrite) {
            $lines.Add('Status: READY - existing wrapper files require typed OVERWRITE approval plus typed CLAY confirmation.')
        } else {
            $lines.Add('Status: READY - install requires typed CLAY confirmation.')
        }
    } else {
        $lines.Add('Status: BLOCKED - resolve the blockers above before installing.')
    }
    $lines.Add('Preview only: nothing has been written yet.')
    return @($lines.ToArray())
}

function Invoke-ClayPotatoInstall {
    param(
        $Plan,
        [switch]$Approved,
        [string]$ConfirmToken = '',
        [switch]$AllowOverwrite
    )
    $report = [ordered]@{
        ok = $false
        error = ''
        manifestPath = ''
        gameName = ''
        targetExe = ''
        targetDir = ''
        bias = ''
        includeNoGrass = $false
        requestedNoGrass = $false
        noGrassSkipped = $false
        noGrassSkipReasons = @()
        dynamicD3D11Hint = $false
        dynamicD3D11OptInUsed = $false
        filesWritten = 0
        configEdited = $false
        backedUp = 0
        results = @()
    }
    $written = New-Object System.Collections.Generic.List[object]
    $backupDir = ''
    try {
        if (-not $Approved) { throw 'Install refused: the explicit -Approved switch is required.' }
        $cfg = Get-ClayPotatoConfig
        $expectedToken = if ($cfg.safety.confirmationToken) { [string]$cfg.safety.confirmationToken } else { 'CLAY' }
        if (([string]$ConfirmToken).Trim().ToUpperInvariant() -ne $expectedToken.ToUpperInvariant()) {
            throw "Install refused: typed $expectedToken confirmation is required."
        }
        if (-not $Plan -or -not $Plan.PSObject.Properties['kind'] -or [string]$Plan.kind -ne 'RigKitClayPotatoInstallPlan') {
            throw 'Install refused: a valid preview plan is required.'
        }
        $planRequestedNoGrass = if ($Plan.PSObject.Properties['requestedNoGrass']) { [bool]$Plan.requestedNoGrass } else { [bool]$Plan.includeNoGrass }
        $planSkipReasons = if ($Plan.PSObject.Properties['noGrassSkipReasons']) { @($Plan.noGrassSkipReasons) } else { @() }
        $planDynamicOptIn = [bool]($Plan.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$Plan.dynamicD3D11OptInUsed)
        $freshCand = New-ClayPotatoGameCandidate -ExePath ([string]$Plan.targetExe) -Source 'PlanRevalidate'
        if (-not $freshCand) { throw 'Install refused: could not re-validate the selected game executable.' }
        $fresh = New-ClayPotatoInstallPlan -Game $freshCand -Bias ([string]$Plan.bias) -IncludeNoGrass:([bool]$Plan.includeNoGrass) -AllowDynamicD3D11:$planDynamicOptIn
        $report.gameName = [string]$fresh.gameName
        $report.targetExe = [string]$fresh.targetExe
        $report.targetDir = [string]$fresh.targetDir
        $report.bias = [string]$fresh.bias
        $report.includeNoGrass = [bool]$fresh.includeNoGrass
        $report.requestedNoGrass = [bool]$planRequestedNoGrass
        $report.noGrassSkipped = [bool]($planRequestedNoGrass -and -not $fresh.includeNoGrass)
        $report.dynamicD3D11Hint = [bool]$fresh.dynamicD3D11Hint
        $report.dynamicD3D11OptInUsed = [bool]$fresh.dynamicD3D11OptInUsed
        if ($report.noGrassSkipped) {
            $freshSkipReasons = if ($fresh.PSObject.Properties['noGrassSkipReasons']) { @($fresh.noGrassSkipReasons | Where-Object { $_ }) } else { @() }
            $plannedSkipReasons = @($planSkipReasons | Where-Object { $_ })
            if ($freshSkipReasons.Count -gt 0) {
                $report.noGrassSkipReasons = @($freshSkipReasons)
            } elseif ($plannedSkipReasons.Count -gt 0) {
                $report.noGrassSkipReasons = @($plannedSkipReasons)
            } else {
                $report.noGrassSkipReasons = @('No Grass was requested but skipped; Clay Potato installed clay-only without config edits.')
            }
        }
        if (-not $fresh.canInstall) {
            throw "Install refused: $(@($fresh.blockers) -join '; ')"
        }
        if (@($fresh.conflicts).Count -gt 0 -and -not $AllowOverwrite) {
            throw 'Install refused: existing wrapper file(s) would be overwritten. Explicit overwrite approval is required.'
        }
        foreach ($rf in @($fresh.requiredFiles)) {
            if (-not (Test-ClayPotatoPathWithin -Path ([string]$rf.destinationPath) -Parent ([string]$fresh.targetDir))) {
                throw 'Install refused: a destination path escaped the selected game folder.'
            }
            if (@($fresh.allowedWrapperNames) -notcontains ([string]$rf.name).ToLowerInvariant()) {
                throw "Install refused: unexpected wrapper file name '$($rf.name)'."
            }
        }
        if ($fresh.configEdit) {
            $cePath = [string]$fresh.configEdit.path
            if (-not (Test-ClayPotatoSafeGameDir -Directory (Split-Path -Parent $cePath))) {
                throw 'Install refused: config target is not in a safe folder.'
            }
            if (-not (Test-ClayPotatoPlainTextFile -Path $cePath)) {
                throw 'Install refused: selected Engine.ini is no longer plaintext.'
            }
        }

        $backupRoot = $script:ClayPotatoBackupDir
        if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) {
            New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        }
        $slug = Get-ClayPotatoSafeSlug -Text ([string]$fresh.gameName) -Fallback ([System.IO.Path]::GetFileNameWithoutExtension([string]$fresh.targetExe))
        $ts = Get-Date -Format 'yyyyMMdd_HHmmss'
        $manifestPath = Join-Path $backupRoot "${slug}_${ts}.json"
        $suffix = 2
        while (Test-Path -LiteralPath $manifestPath) {
            $manifestPath = Join-Path $backupRoot "${slug}_${ts}_${suffix}.json"
            $suffix++
        }
        $backupLeaf = [System.IO.Path]::GetFileNameWithoutExtension($manifestPath) + '_files'
        $conflictMap = @{}
        if (@($fresh.conflicts).Count -gt 0) {
            $backupDir = Join-Path $backupRoot $backupLeaf
            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            foreach ($c in @($fresh.conflicts)) {
                if ($c.isDirectory) { throw "Install refused: '$($c.name)' is a directory, not a file." }
                if ($c.isReparsePoint) { throw "Install refused: '$($c.name)' is a reparse point." }
                $backupDest = Join-Path $backupDir ([string]$c.name)
                Copy-Item -LiteralPath ([string]$c.path) -Destination $backupDest -Force -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $backupDest -PathType Leaf)) {
                    throw "Could not back up existing '$($c.name)'."
                }
                $conflictMap[[string]$c.name] = $backupDest
                $report.backedUp = [int]$report.backedUp + 1
            }
        }
        $configBackupPath = ''
        if ($fresh.configEdit) {
            if (-not $backupDir) {
                $backupDir = Join-Path $backupRoot $backupLeaf
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            }
            $configBackupPath = Join-Path $backupDir ([string]$fresh.configEdit.backupName)
            Copy-Item -LiteralPath ([string]$fresh.configEdit.path) -Destination $configBackupPath -Force -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $configBackupPath -PathType Leaf)) {
                throw 'Could not back up the selected Engine.ini.'
            }
            $report.backedUp = [int]$report.backedUp + 1
        }

        $utf8 = New-Object System.Text.UTF8Encoding($false)
        $fileEntries = New-Object System.Collections.Generic.List[object]
        $resultList = New-Object System.Collections.Generic.List[object]
        foreach ($rf in @($fresh.requiredFiles)) {
            $name = [string]$rf.name
            $destPath = [string]$rf.destinationPath
            $isConflict = @($fresh.conflicts | Where-Object { $_.name -ieq $name }).Count -gt 0
            $action = if ($isConflict) { 'replaced' } else { 'added' }
            $backupPath = ''
            $backupRel = ''
            $origHash = ''
            $origSize = [int64]0
            if ($isConflict) {
                $backupPath = [string]$conflictMap[$name]
                $origHash = Get-ClayPotatoSha256 -Path $backupPath
                $origSize = [int64](Get-Item -LiteralPath $backupPath -ErrorAction Stop).Length
                $backupRel = "Backups\ClayPotato\$backupLeaf\$name"
            }
            if ($rf.kind -eq 'proxy') {
                $srcPath = [string]$rf.sourcePath
                if (-not (Test-Path -LiteralPath $srcPath -PathType Leaf)) {
                    throw "Pinned proxy DLL is missing: $srcPath"
                }
                $srcHash = Get-ClayPotatoSha256 -Path $srcPath
                if ($srcHash -ine [string]$rf.expectedSha256) {
                    throw 'Install refused: proxy DLL SHA256 does not match the pinned config.'
                }
                Copy-Item -LiteralPath $srcPath -Destination $destPath -Force -ErrorAction Stop
                $destHash = Get-ClayPotatoSha256 -Path $destPath
                if ($destHash -ine [string]$rf.expectedSha256) {
                    throw 'Install failed: copied proxy DLL SHA256 verification failed.'
                }
            } else {
                [System.IO.File]::WriteAllText($destPath, [string]$rf.content, $utf8)
            }
            $newHash = Get-ClayPotatoSha256 -Path $destPath
            $newSize = [int64](Get-Item -LiteralPath $destPath -ErrorAction Stop).Length
            $written.Add([pscustomobject]@{ path = $destPath; action = $action; backupPath = $backupPath })
            $fileEntries.Add([pscustomobject][ordered]@{
                name = $name
                kind = [string]$rf.kind
                action = $action
                installedSha256 = $newHash
                installedSizeBytes = $newSize
                originalSha256 = $origHash
                originalSizeBytes = $origSize
                backupFile = $backupRel
            })
            $resultList.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$rf.kind; action = $action; ok = $true; sizeBytes = $newSize })
            $report.filesWritten = [int]$report.filesWritten + 1
        }

        $configEntries = New-Object System.Collections.Generic.List[object]
        if ($fresh.configEdit) {
            $ce = $fresh.configEdit
            [System.IO.File]::WriteAllText([string]$ce.path, [string]$ce.editedText, $utf8)
            $newHash = Get-ClayPotatoSha256 -Path ([string]$ce.path)
            $newSize = [int64](Get-Item -LiteralPath ([string]$ce.path) -ErrorAction Stop).Length
            $written.Add([pscustomobject]@{ path = [string]$ce.path; action = 'modified'; backupPath = $configBackupPath })
            $configEntries.Add([pscustomobject][ordered]@{
                name = [string]$ce.name
                kind = 'config'
                action = 'modified'
                path = [string]$ce.path
                installedSha256 = $newHash
                installedSizeBytes = $newSize
                originalSha256 = [string]$ce.originalSha256
                originalSizeBytes = [int64]$ce.originalSizeBytes
                backupFile = "Backups\ClayPotato\$backupLeaf\$([string]$ce.backupName)"
            })
            $resultList.Add([pscustomobject][ordered]@{ name = [string]$ce.name; kind = 'config'; action = 'modified'; ok = $true; sizeBytes = $newSize })
            $report.configEdited = $true
        }

        $proxyMetaList = New-Object System.Collections.Generic.List[object]
        foreach ($rf in @($fresh.requiredFiles | Where-Object { $_.kind -eq 'proxy' })) {
            $apiLabel = if ($rf.PSObject.Properties['api']) { [string]$rf.api } else { '' }
            $versionLabel = if ($rf.PSObject.Properties['version']) { [string]$rf.version } else { '' }
            $vtLabel = if ($rf.PSObject.Properties['vtableIndex']) { [int]$rf.vtableIndex } else { 0 }
            $isDynamicMeta = [bool]($rf.PSObject.Properties['dynamicOptIn'] -and [bool]$rf.dynamicOptIn)
            $detectionLabel = if ($rf.PSObject.Properties['detection'] -and $rf.detection) { [string]$rf.detection } elseif ($isDynamicMeta) { 'dynamic-opt-in' } else { 'static' }
            $proxyMetaList.Add([pscustomobject][ordered]@{
                name = [string]$rf.name
                api = $apiLabel
                version = $versionLabel
                vtableIndex = $vtLabel
                sha256 = [string]$rf.expectedSha256
                dynamicOptIn = $isDynamicMeta
                detection = $detectionLabel
            })
        }
        $primaryProxy = $null
        foreach ($pm in $proxyMetaList) { if ($pm.api -eq 'DX11') { $primaryProxy = $pm; break } }
        if (-not $primaryProxy -and $proxyMetaList.Count -gt 0) { $primaryProxy = $proxyMetaList[0] }
        $manifestSkipReasons = @($report.noGrassSkipReasons)
        if ($report.noGrassSkipped -and $manifestSkipReasons.Count -eq 0 -and $Plan.PSObject.Properties['noGrassSkipReasons']) {
            $manifestSkipReasons = @($Plan.noGrassSkipReasons)
        }
        $manifest = [pscustomobject][ordered]@{
            kind = 'RigKitClayPotatoManifest'
            schemaVersion = 1
            experimental = $true
            educationalOnly = $true
            gameName = [string]$fresh.gameName
            targetExe = [string]$fresh.targetExe
            targetDir = [string]$fresh.targetDir
            architecture = [string]$fresh.architecture
            bias = [string]$fresh.bias
            includeNoGrass = [bool]$fresh.includeNoGrass
            requestedNoGrass = [bool]$planRequestedNoGrass
            noGrassSkipped = [bool]$report.noGrassSkipped
            noGrassSkipReasons = @($manifestSkipReasons)
            dynamicD3D11Hint = [bool]$fresh.dynamicD3D11Hint
            dynamicD3D11OptInUsed = [bool]$fresh.dynamicD3D11OptInUsed
            noGrassMarkers = @{
                start = [string]$cfg.noGrass.markerStart
                end = [string]$cfg.noGrass.markerEnd
            }
            proxyVersion = if ($primaryProxy) { [string]$primaryProxy.version } else { [string]$fresh.proxy.version }
            proxySha256 = if ($primaryProxy) { [string]$primaryProxy.sha256 } else { [string]$fresh.proxy.expectedSha256 }
            proxies = @($proxyMetaList.ToArray())
            installedAt = (Get-Date).ToString('o')
            installedBy = 'RIGKIT v4.1.0'
            uninstalled = $false
            uninstalledAt = ''
            files = @($fileEntries.ToArray())
            configEdits = @($configEntries.ToArray())
        }
        [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 8), $utf8)
        $report.ok = $true
        $report.manifestPath = $manifestPath
        $report.results = @($resultList.ToArray())
        Write-ClayPotatoLog "Installed Clay Potato proxy bias=+$($fresh.bias) noGrass=$($fresh.includeNoGrass) requestedNoGrass=$planRequestedNoGrass skippedNoGrass=$($report.noGrassSkipped) dynamicD3D11OptIn=$($fresh.dynamicD3D11OptInUsed) into $($fresh.targetDir) for $($fresh.gameName); manifest $manifestPath; files=$($fileEntries.Count); configEdits=$($configEntries.Count); backedUp=$($report.backedUp)"
        return [pscustomobject]$report
    } catch {
        $err = $_.Exception.Message
        $rollbackOk = $true
        for ($i = $written.Count - 1; $i -ge 0; $i--) {
            $w = $written[$i]
            try {
                if (($w.action -eq 'replaced' -or $w.action -eq 'modified') -and $w.backupPath -and (Test-Path -LiteralPath $w.backupPath -PathType Leaf)) {
                    Copy-Item -LiteralPath $w.backupPath -Destination $w.path -Force -ErrorAction Stop
                } elseif ($w.action -eq 'added') {
                    if (Test-Path -LiteralPath $w.path) {
                        Remove-Item -LiteralPath $w.path -Force -ErrorAction Stop
                    }
                }
            } catch {
                $rollbackOk = $false
                Write-ClayPotatoLog "Rollback warning for $($w.path): $($_.Exception.Message)"
            }
        }
        if ($backupDir -and (Test-Path -LiteralPath $backupDir)) {
            if ($rollbackOk) {
                Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
            } else {
                Write-ClayPotatoLog "Rollback incomplete; original backup files kept at $backupDir"
            }
        }
        $report.ok = $false
        $report.error = $err
        Write-ClayPotatoLog "Install failed: $err"
        return [pscustomobject]$report
    }
}

function Resolve-ClayPotatoBackupFile {
    param([string]$Root, [string]$BackupRel, [string]$BackupRoot)
    if ([string]::IsNullOrWhiteSpace($BackupRel) -or [System.IO.Path]::IsPathRooted($BackupRel)) { return '' }
    try {
        $full = Get-ClayPotatoNormalizedPath -Path (Join-Path $Root $BackupRel)
        if (-not (Test-ClayPotatoPathWithin -Path $full -Parent $BackupRoot)) { return '' }
        return $full
    } catch {
        return ''
    }
}

function Get-ClayPotatoRestoreActions {
    param($Manifest)
    $actions = New-Object System.Collections.Generic.List[object]
    if (-not $Manifest) { return @() }
    $root = $script:ClayPotatoRoot
    $backupRoot = $script:ClayPotatoBackupDir
    $targetDir = [string]$Manifest.targetDir
    $targetOk = Test-ClayPotatoSafeGameDir -Directory $targetDir
    $cfg = Get-ClayPotatoConfig
    $allowedWrapper = New-Object System.Collections.Generic.List[string]
    foreach ($wrapperName in @($cfg.proxy.fileName, $cfg.proxy9.fileName, $cfg.proxy.iniFileName, $cfg.proxy9.iniFileName)) {
        if ([string]::IsNullOrWhiteSpace([string]$wrapperName)) { continue }
        $lowerName = ([string]$wrapperName).ToLowerInvariant()
        if (-not $allowedWrapper.Contains($lowerName)) { $allowedWrapper.Add($lowerName) }
    }

    foreach ($f in @($Manifest.files)) {
        if (-not $f) { continue }
        $name = [string]$f.name
        $action = ([string]$f.action).ToLowerInvariant()
        if (-not $allowedWrapper.Contains($name.ToLowerInvariant())) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Unexpected file name in manifest; skipped.'; installedSha256 = '' })
            continue
        }
        if (-not $targetOk) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Target folder is not a safe game folder.'; installedSha256 = '' })
            continue
        }
        $destPath = Join-Path $targetDir $name
        if (-not (Test-ClayPotatoPathWithin -Path $destPath -Parent $targetDir)) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Destination escaped the game folder.'; installedSha256 = '' })
            continue
        }
        $installedSha = if ($f.PSObject.Properties['installedSha256']) { [string]$f.installedSha256 } else { '' }
        if ($action -eq 'added') {
            if (-not (Test-Path -LiteralPath $destPath)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'missing'; destinationPath = $destPath; backupPath = ''; reason = 'File is already absent.'; installedSha256 = $installedSha })
            } else {
                $currentHash = Get-ClayPotatoSha256 -Path $destPath
                if ($installedSha -and ($currentHash -ine $installedSha)) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'File changed after install; left in place.'; installedSha256 = $installedSha })
                } else {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'remove'; destinationPath = $destPath; backupPath = ''; reason = 'Remove RIGKIT-added file.'; installedSha256 = $installedSha })
                }
            }
        } elseif ($action -eq 'replaced') {
            $backupRel = if ($f.PSObject.Properties['backupFile']) { [string]$f.backupFile } else { '' }
            $backupPath = Resolve-ClayPotatoBackupFile -Root $root -BackupRel $backupRel -BackupRoot $backupRoot
            if (-not $backupPath) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Backup path in manifest is invalid.'; installedSha256 = $installedSha })
                continue
            }
            if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Original backup file is missing.'; installedSha256 = $installedSha })
                continue
            }
            $origSha = if ($f.PSObject.Properties['originalSha256']) { [string]$f.originalSha256 } else { '' }
            if ($origSha) {
                $backupHash = Get-ClayPotatoSha256 -Path $backupPath
                if ($backupHash -ine $origSha) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Backup file hash does not match the manifest.'; installedSha256 = $installedSha })
                    continue
                }
            }
            if (Test-Path -LiteralPath $destPath -PathType Leaf) {
                $currentHash = Get-ClayPotatoSha256 -Path $destPath
                if ($installedSha -and ($currentHash -ine $installedSha)) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Wrapper file changed after install; original backup not restored over it.'; installedSha256 = $installedSha })
                    continue
                }
            }
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'restore'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Restore original file from RIGKIT backup.'; installedSha256 = $installedSha })
        } else {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = [string]$f.kind; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Unknown manifest action; skipped.'; installedSha256 = $installedSha })
        }
    }

    foreach ($ce in @($Manifest.configEdits)) {
        if (-not $ce) { continue }
        $name = [string]$ce.name
        $destPath = [string]$ce.path
        $action = ([string]$ce.action).ToLowerInvariant()
        $installedSha = if ($ce.PSObject.Properties['installedSha256']) { [string]$ce.installedSha256 } else { '' }
        if ($action -ne 'modified') {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Unknown config edit action; skipped.'; installedSha256 = $installedSha })
            continue
        }
        $destDir = ''
        try { $destDir = Split-Path -Parent $destPath } catch { $destDir = '' }
        if (-not $destPath -or [System.IO.Path]::GetFileName($destPath) -ine 'Engine.ini' -or -not (Test-ClayPotatoSafeGameDir -Directory $destDir)) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Config target path is invalid or unsafe.'; installedSha256 = $installedSha })
            continue
        }
        $backupRel = if ($ce.PSObject.Properties['backupFile']) { [string]$ce.backupFile } else { '' }
        $backupPath = Resolve-ClayPotatoBackupFile -Root $root -BackupRel $backupRel -BackupRoot $backupRoot
        if (-not $backupPath -or -not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Original Engine.ini backup is missing or invalid.'; installedSha256 = $installedSha })
            continue
        }
        $origSha = if ($ce.PSObject.Properties['originalSha256']) { [string]$ce.originalSha256 } else { '' }
        if ($origSha) {
            $backupHash = Get-ClayPotatoSha256 -Path $backupPath
            if ($backupHash -ine $origSha) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Engine.ini backup hash does not match the manifest.'; installedSha256 = $installedSha })
                continue
            }
        }
        if (Test-Path -LiteralPath $destPath -PathType Leaf) {
            $currentHash = Get-ClayPotatoSha256 -Path $destPath
            if ($installedSha -and ($currentHash -ine $installedSha)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Engine.ini changed after install; original backup not restored over it.'; installedSha256 = $installedSha })
                continue
            }
        }
        $actions.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; action = $action; status = 'restore'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Restore original Engine.ini from RIGKIT backup.'; installedSha256 = $installedSha })
    }
    return @($actions.ToArray())
}

function Get-ClayPotatoRestorePreview {
    param([string]$ManifestPath)
    $lines = New-Object System.Collections.Generic.List[string]
    $preview = [ordered]@{ ok = $false; error = ''; manifest = $null; manifestPath = $ManifestPath; actions = @(); lines = @() }
    if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        $preview.error = "Manifest not found: $ManifestPath"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    try {
        $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $preview.error = "Could not parse manifest: $($_.Exception.Message)"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitClayPotatoManifest') {
        $preview.error = 'Not a RIGKIT Clay Potato manifest.'
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    $preview.manifest = $m
    $lines.Add('RIGKIT Clay Potato Lab - Restore Preview (read-only)')
    $lines.Add("Game: $($m.gameName)")
    $lines.Add("Target: $($m.targetExe)")
    $ngPreviewText = if ($m.includeNoGrass) { 'ON' } elseif ($m.PSObject.Properties['requestedNoGrass'] -and [bool]$m.requestedNoGrass) { 'OFF (requested ON, skipped clay-only)' } else { 'OFF' }
    $lines.Add("Texture bias: +$([string]$m.bias) | No Grass: $ngPreviewText")
    $previewLastEdit = Get-ClayPotatoManifestLastEdit -Manifest $m
    $lines.Add("Last edit: $($previewLastEdit.summary)")
    if ($m.PSObject.Properties['proxies'] -and @($m.proxies).Count -gt 0) {
        $lines.Add("Proxies: $(@($m.proxies | ForEach-Object { "$($_.name) ($($_.api))" }) -join ', ')")
    }
    if ($m.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$m.dynamicD3D11OptInUsed) {
        $lines.Add('D3D11 detection: dynamic opt-in (experimental d3d11.dll proxy; heuristic only)')
    }
    if ($m.PSObject.Properties['uninstalled'] -and [bool]$m.uninstalled) {
        $lines.Add('Status: this manifest is already marked as uninstalled.')
    }
    $actions = @(Get-ClayPotatoRestoreActions -Manifest $m)
    $preview.actions = @($actions)
    foreach ($a in $actions) {
        switch ($a.status) {
            'remove' { $lines.Add("  [REMOVE]  $($a.name) - RIGKIT-added file") }
            'restore' { $lines.Add("  [RESTORE] $($a.name) - restore original from backup") }
            'missing' { $lines.Add("  [SKIP]    $($a.name) - already absent") }
            'blocked' { $lines.Add("  [BLOCKED] $($a.name) - $($a.reason)") }
            default { $lines.Add("  [SKIP]    $($a.name) - $($a.reason)") }
        }
    }
    $lines.Add('Only files recorded in this RIGKIT manifest are touched. Other DLLs, mods, or revival files are left alone.')
    $lines.Add('Preview only: nothing has been removed or restored yet.')
    $preview.ok = $true
    $preview.lines = @($lines.ToArray())
    return [pscustomobject]$preview
}

function Invoke-ClayPotatoRestore {
    param(
        [string]$ManifestPath,
        [switch]$Approved,
        [string]$ConfirmToken = ''
    )
    $report = [ordered]@{
        ok = $false
        error = ''
        manifestPath = $ManifestPath
        gameName = ''
        targetExe = ''
        targetDir = ''
        removed = 0
        restored = 0
        missing = 0
        blocked = 0
        failed = 0
        uninstalledAt = ''
        results = @()
    }
    try {
        if (-not $Approved) { throw 'Restore refused: the explicit -Approved switch is required.' }
        $cfg = Get-ClayPotatoConfig
        $expectedToken = if ($cfg.safety.restoreToken) { [string]$cfg.safety.restoreToken } else { 'RESTORE' }
        if (([string]$ConfirmToken).Trim().ToUpperInvariant() -ne $expectedToken.ToUpperInvariant()) {
            throw "Restore refused: typed $expectedToken confirmation is required."
        }
        if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
            throw "Manifest not found: $ManifestPath"
        }
        try {
            $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "Could not parse manifest: $($_.Exception.Message)"
        }
        if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitClayPotatoManifest') {
            throw 'Restore refused: not a RIGKIT Clay Potato manifest.'
        }
        $targetDir = [string]$m.targetDir
        $targetExe = if ($m.PSObject.Properties['targetExe']) { [string]$m.targetExe } else { '' }
        $report.gameName = if ($m.PSObject.Properties['gameName']) { [string]$m.gameName } else { '' }
        $report.targetDir = $targetDir
        $report.targetExe = $targetExe
        if (-not (Test-ClayPotatoSafeGameDir -Directory $targetDir)) {
            throw 'Restore refused: target folder is not a safe game folder.'
        }
        if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
            throw "Restore refused: game folder no longer exists: $targetDir"
        }
        if ($targetExe -and (Test-ClayPotatoGameRunning -TargetExe $targetExe)) {
            throw 'Restore refused: the game is currently running. Close it first.'
        }
        $actions = @(Get-ClayPotatoRestoreActions -Manifest $m)
        $results = New-Object System.Collections.Generic.List[object]
        foreach ($a in $actions) {
            $res = [ordered]@{ name = $a.name; kind = $a.kind; action = $a.action; status = ''; ok = $false; message = '' }
            try {
                if ($a.status -eq 'remove') {
                    if (-not (Test-ClayPotatoPathWithin -Path ([string]$a.destinationPath) -Parent $targetDir)) {
                        throw 'Destination escaped the game folder.'
                    }
                    Remove-Item -LiteralPath ([string]$a.destinationPath) -Force -ErrorAction Stop
                    if (Test-Path -LiteralPath ([string]$a.destinationPath)) { throw 'File was not removed.' }
                    $res.status = 'removed'; $res.ok = $true; $res.message = 'RIGKIT-added file removed.'
                    $report.removed = [int]$report.removed + 1
                } elseif ($a.status -eq 'restore') {
                    if ($a.kind -eq 'config') {
                        if ([System.IO.Path]::GetFileName([string]$a.destinationPath) -ine 'Engine.ini' -or -not (Test-ClayPotatoSafeGameDir -Directory (Split-Path -Parent ([string]$a.destinationPath)))) {
                            throw 'Config target escaped the safe game profile folder.'
                        }
                    } elseif (-not (Test-ClayPotatoPathWithin -Path ([string]$a.destinationPath) -Parent $targetDir)) {
                        throw 'Destination escaped the game folder.'
                    }
                    if (-not (Test-Path -LiteralPath ([string]$a.backupPath) -PathType Leaf)) {
                        throw 'Backup file is missing.'
                    }
                    Copy-Item -LiteralPath ([string]$a.backupPath) -Destination ([string]$a.destinationPath) -Force -ErrorAction Stop
                    if (-not (Test-Path -LiteralPath ([string]$a.destinationPath) -PathType Leaf)) {
                        throw 'Restored file is missing.'
                    }
                    $res.status = 'restored'; $res.ok = $true; $res.message = 'Original file restored from backup.'
                    $report.restored = [int]$report.restored + 1
                } elseif ($a.status -eq 'missing') {
                    $res.status = 'missing'; $res.ok = $true; $res.message = 'File was already absent.'
                    $report.missing = [int]$report.missing + 1
                } else {
                    $res.status = 'blocked'; $res.ok = $false; $res.message = [string]$a.reason
                    $report.blocked = [int]$report.blocked + 1
                }
            } catch {
                $res.status = 'failed'; $res.ok = $false; $res.message = $_.Exception.Message
                $report.failed = [int]$report.failed + 1
            }
            $results.Add([pscustomobject]$res)
        }
        $report.results = @($results.ToArray())
        if ($report.failed -eq 0 -and $report.blocked -eq 0) {
            $uninstalledAt = (Get-Date).ToString('o')
            $m | Add-Member -NotePropertyName uninstalled -NotePropertyValue $true -Force
            $m | Add-Member -NotePropertyName uninstalledAt -NotePropertyValue $uninstalledAt -Force
            $m | Add-Member -NotePropertyName uninstallResults -NotePropertyValue @($results.ToArray()) -Force
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($ManifestPath, ($m | ConvertTo-Json -Depth 8), $utf8)
            $report.ok = $true
            $report.uninstalledAt = $uninstalledAt
            Write-ClayPotatoLog "Restored Clay Potato for $($m.gameName): removed=$($report.removed), restored=$($report.restored), missing=$($report.missing), manifest $ManifestPath"
        } else {
            $report.error = "Restore incomplete: blocked=$($report.blocked), failed=$($report.failed). Manifest was left active."
            Write-ClayPotatoLog "Restore incomplete for $($m.gameName): blocked=$($report.blocked), failed=$($report.failed); manifest $ManifestPath"
        }
        return [pscustomobject]$report
    } catch {
        $report.ok = $false
        $report.error = $_.Exception.Message
        Write-ClayPotatoLog "Restore failed: $($_.Exception.Message)"
        return [pscustomobject]$report
    }
}

function Get-ClayPotatoManifestIntegrity {
    param($Manifest)
    $issues = New-Object System.Collections.Generic.List[object]
    $checks = New-Object System.Collections.Generic.List[object]
    $result = [ordered]@{
        ok = $false
        filesChecked = 0
        issues = @()
        checks = @()
    }
    if (-not $Manifest -or -not $Manifest.PSObject.Properties['kind'] -or [string]$Manifest.kind -ne 'RigKitClayPotatoManifest') {
        $issues.Add([pscustomobject][ordered]@{ name = 'manifest'; kind = 'manifest'; status = 'blocked'; reason = 'Not a RIGKIT Clay Potato manifest.' })
        $result.issues = @($issues.ToArray())
        return [pscustomobject]$result
    }
    if ($Manifest.PSObject.Properties['uninstalled'] -and [bool]$Manifest.uninstalled) {
        $issues.Add([pscustomobject][ordered]@{ name = 'manifest'; kind = 'manifest'; status = 'blocked'; reason = 'Manifest is already marked as uninstalled.' })
        $result.issues = @($issues.ToArray())
        return [pscustomobject]$result
    }
    $targetDir = [string]$Manifest.targetDir
    $targetOk = $true
    if (-not (Test-ClayPotatoSafeGameDir -Directory $targetDir)) {
        $issues.Add([pscustomobject][ordered]@{ name = 'target'; kind = 'target'; status = 'blocked'; reason = 'Target folder is not a safe game folder.' })
        $targetOk = $false
    } elseif (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        $issues.Add([pscustomobject][ordered]@{ name = 'target'; kind = 'target'; status = 'missing'; reason = 'Target game folder no longer exists.' })
        $targetOk = $false
    }
    $cfg = Get-ClayPotatoConfig
    $allowedWrapper = New-Object System.Collections.Generic.List[string]
    foreach ($wrapperName in @($cfg.proxy.fileName, $cfg.proxy9.fileName, $cfg.proxy.iniFileName, $cfg.proxy9.iniFileName)) {
        if ([string]::IsNullOrWhiteSpace([string]$wrapperName)) { continue }
        $lowerName = ([string]$wrapperName).ToLowerInvariant()
        if (-not $allowedWrapper.Contains($lowerName)) { $allowedWrapper.Add($lowerName) }
    }
    if ($targetOk) {
        foreach ($f in @($Manifest.files)) {
            if (-not $f) { continue }
            $name = [string]$f.name
            $kind = if ($f.PSObject.Properties['kind']) { [string]$f.kind } else { 'file' }
            $action = if ($f.PSObject.Properties['action']) { ([string]$f.action).ToLowerInvariant() } else { '' }
            if (-not $allowedWrapper.Contains($name.ToLowerInvariant())) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'blocked'; reason = 'Unexpected file name in manifest.' })
                continue
            }
            if ($action -ne 'added' -and $action -ne 'replaced') {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'blocked'; reason = 'Unknown manifest file action.' })
                continue
            }
            $destPath = Join-Path $targetDir $name
            if (-not (Test-ClayPotatoPathWithin -Path $destPath -Parent $targetDir)) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'blocked'; reason = 'Destination escaped the game folder.' })
                continue
            }
            $installedSha = if ($f.PSObject.Properties['installedSha256']) { [string]$f.installedSha256 } else { '' }
            if (-not $installedSha) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'blocked'; reason = 'Manifest file entry is missing its installed hash.' })
                continue
            }
            if (-not (Test-Path -LiteralPath $destPath -PathType Leaf)) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'missing'; reason = 'Installed file is missing.' })
                continue
            }
            $currentHash = Get-ClayPotatoSha256 -Path $destPath
            if ($currentHash -ine $installedSha) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'changed'; reason = 'File changed after install (hash mismatch).' })
                continue
            }
            $checks.Add([pscustomobject][ordered]@{ name = $name; kind = $kind; status = 'ok'; sha256 = $currentHash })
        }
        foreach ($ce in @($Manifest.configEdits)) {
            if (-not $ce) { continue }
            $name = [string]$ce.name
            $destPath = [string]$ce.path
            $action = if ($ce.PSObject.Properties['action']) { ([string]$ce.action).ToLowerInvariant() } else { '' }
            if ($action -ne 'modified') {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'blocked'; reason = 'Unknown config edit action.' })
                continue
            }
            $destDir = ''
            try { $destDir = Split-Path -Parent $destPath } catch { $destDir = '' }
            if (-not $destPath -or [System.IO.Path]::GetFileName($destPath) -ine 'Engine.ini' -or -not (Test-ClayPotatoSafeGameDir -Directory $destDir)) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'blocked'; reason = 'Config target path is invalid or unsafe.' })
                continue
            }
            $installedSha = if ($ce.PSObject.Properties['installedSha256']) { [string]$ce.installedSha256 } else { '' }
            if (-not $installedSha) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'blocked'; reason = 'Config edit entry is missing its installed hash.' })
                continue
            }
            if (-not (Test-Path -LiteralPath $destPath -PathType Leaf)) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'missing'; reason = 'Installed Engine.ini is missing.' })
                continue
            }
            $currentHash = Get-ClayPotatoSha256 -Path $destPath
            if ($currentHash -ine $installedSha) {
                $issues.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'changed'; reason = 'Engine.ini changed after install (hash mismatch).' })
                continue
            }
            $checks.Add([pscustomobject][ordered]@{ name = $name; kind = 'config'; status = 'ok'; sha256 = $currentHash })
        }
    }
    $result.ok = [bool]($issues.Count -eq 0)
    $result.filesChecked = [int]$checks.Count
    $result.issues = @($issues.ToArray())
    $result.checks = @($checks.ToArray())
    return [pscustomobject]$result
}

function Get-ClayPotatoBiasChangePreview {
    param(
        [string]$ManifestPath,
        [object]$Bias = 0
    )
    $preview = [ordered]@{
        ok = $false
        canApply = $false
        error = ''
        manifestPath = $ManifestPath
        gameName = ''
        targetExe = ''
        targetDir = ''
        oldBias = ''
        newBias = ''
        iniPath = ''
        newIniSha256 = ''
        newIniSizeBytes = 0
        filesChecked = 0
        issues = @()
        proxies = @()
        lastEdit = ''
        lastEditAt = ''
        biasHistoryCount = 0
        lines = @()
    }
    $lines = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        $preview.error = "Manifest not found: $ManifestPath"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    try {
        $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $preview.error = "Could not parse manifest: $($_.Exception.Message)"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitClayPotatoManifest') {
        $preview.error = 'Not a RIGKIT Clay Potato manifest.'
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    $cfg = Get-ClayPotatoConfig
    $iniFileName = if ($cfg.proxy.iniFileName) { [string]$cfg.proxy.iniFileName } else { 'claypotato.ini' }
    try {
        $newBiasValue = ConvertTo-ClayPotatoBiasValue -Value $Bias
    } catch {
        $preview.error = $_.Exception.Message
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    $newBiasText = Format-ClayPotatoBiasValue -Value $newBiasValue
    $oldRaw = if ($m.PSObject.Properties['bias']) { [string]$m.bias } else { '' }
    $oldBiasText = $oldRaw
    try { $oldBiasText = Format-ClayPotatoBiasValue -Value (ConvertTo-ClayPotatoBiasValue -Value $oldRaw) } catch { }
    $preview.gameName = if ($m.PSObject.Properties['gameName']) { [string]$m.gameName } else { '' }
    $preview.targetExe = if ($m.PSObject.Properties['targetExe']) { [string]$m.targetExe } else { '' }
    $preview.targetDir = if ($m.PSObject.Properties['targetDir']) { [string]$m.targetDir } else { '' }
    $preview.oldBias = $oldBiasText
    $preview.newBias = $newBiasText
    $lastEditInfo = Get-ClayPotatoManifestLastEdit -Manifest $m
    $preview.lastEdit = [string]$lastEditInfo.summary
    $preview.lastEditAt = [string]$lastEditInfo.atDisplay
    $preview.biasHistoryCount = [int]$lastEditInfo.historyCount
    $proxyNames = @()
    if ($m.PSObject.Properties['proxies']) {
        $proxyNames = @($m.proxies | Where-Object { $_ } | ForEach-Object {
            if ($_.PSObject.Properties['api'] -and $_.api) { "$([string]$_.name) ($([string]$_.api))" } else { [string]$_.name }
        })
    }
    if ($proxyNames.Count -eq 0 -and $m.PSObject.Properties['files']) {
        $proxyNames = @($m.files | Where-Object { $_ -and $_.PSObject.Properties['kind'] -and [string]$_.kind -eq 'proxy' -and $_.name } | ForEach-Object { [string]$_.name })
    }
    $preview.proxies = @($proxyNames)
    $lines.Add('RIGKIT Clay Potato Lab - Change Bias Preview (read-only)')
    $lines.Add("Game: $($preview.gameName)")
    $lines.Add("Target: $($preview.targetDir)")
    $lines.Add("Last edit: $($preview.lastEdit)")
    if ($proxyNames.Count -gt 0) { $lines.Add("Proxies: $($proxyNames -join ', ')") }
    if ($m.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$m.dynamicD3D11OptInUsed) {
        $lines.Add('D3D11 detection: dynamic opt-in (experimental d3d11.dll proxy; heuristic only)')
    }
    $lines.Add("Texture bias: +$oldBiasText -> +$newBiasText")
    $lines.Add("File to update: $iniFileName only. Proxy DLLs and Engine.ini stay untouched.")

    $issues = New-Object System.Collections.Generic.List[object]
    $integrity = Get-ClayPotatoManifestIntegrity -Manifest $m
    $preview.filesChecked = [int]$integrity.filesChecked
    foreach ($issue in @($integrity.issues)) { if ($issue) { $issues.Add($issue) } }
    if ($integrity.ok) {
        $lines.Add("Integrity check: OK ($($integrity.filesChecked) installed file(s) match manifest hashes)")
    } else {
        $lines.Add('Integrity check: BLOCKED')
        foreach ($issue in @($integrity.issues)) {
            if ($issue) { $lines.Add("  [BLOCKED] $($issue.name) - $($issue.reason)") }
        }
    }
    $iniEntries = @()
    if ($m.PSObject.Properties['files']) {
        $iniEntries = @($m.files | Where-Object { $_ -and [string]$_.name -ieq $iniFileName -and $_.PSObject.Properties['kind'] -and [string]$_.kind -eq 'ini' })
    }
    if ($iniEntries.Count -ne 1) {
        $reason = "Manifest must contain exactly one $iniFileName entry (found $($iniEntries.Count))."
        $issues.Add([pscustomobject][ordered]@{ name = $iniFileName; kind = 'ini'; status = 'blocked'; reason = $reason })
        $lines.Add("  [BLOCKED] $iniFileName - $reason")
    } else {
        $iniEntry = $iniEntries[0]
        $targetDirForIni = [string]$preview.targetDir
        if (-not (Test-ClayPotatoSafeGameDir -Directory $targetDirForIni)) {
            $reason = 'Target folder is not a safe game folder for claypotato.ini.'
            $issues.Add([pscustomobject][ordered]@{ name = $iniFileName; kind = 'ini'; status = 'blocked'; reason = $reason })
            $lines.Add("  [BLOCKED] $iniFileName - $reason")
        } else {
            $candidateIni = Join-Path $targetDirForIni $iniFileName
            if (-not (Test-ClayPotatoPathWithin -Path $candidateIni -Parent $targetDirForIni)) {
                $reason = 'claypotato.ini path escaped the game folder.'
                $issues.Add([pscustomobject][ordered]@{ name = $iniFileName; kind = 'ini'; status = 'blocked'; reason = $reason })
                $lines.Add("  [BLOCKED] $iniFileName - $reason")
            } else {
                $preview.iniPath = $candidateIni
            }
        }
    }
    if ($oldBiasText -eq $newBiasText) {
        $reason = "New bias +$newBiasText is the same as the current installed bias."
        $issues.Add([pscustomobject][ordered]@{ name = 'bias'; kind = 'bias'; status = 'blocked'; reason = $reason })
        $lines.Add("  [BLOCKED] $reason")
    }
    if ($preview.targetExe -and (Test-ClayPotatoGameRunning -TargetExe $preview.targetExe)) {
        $reason = 'The game executable is currently running. Close the game before changing bias.'
        $issues.Add([pscustomobject][ordered]@{ name = 'game'; kind = 'game'; status = 'blocked'; reason = $reason })
        $lines.Add("  [BLOCKED] $reason")
    }
    $newContent = Get-ClayPotatoProxyIniContent -Config $cfg -Bias $newBiasValue
    $preview.newIniSha256 = Get-ClayPotatoTextSha256 -Text $newContent
    $utf8Probe = New-Object System.Text.UTF8Encoding($false)
    $preview.newIniSizeBytes = [int64]$utf8Probe.GetByteCount($newContent)
    $preview.issues = @($issues.ToArray())
    $preview.canApply = [bool]($issues.Count -eq 0)
    $preview.ok = $true
    $lines.Add('')
    $biasToken = if ($cfg.safety.PSObject.Properties['biasToken'] -and $cfg.safety.biasToken) { [string]$cfg.safety.biasToken } else { 'BIAS' }
    if ($preview.canApply) {
        $lines.Add("Status: READY - only claypotato.ini and its manifest entry will be updated. Typed $biasToken confirmation is required.")
    } else {
        $lines.Add('Status: BLOCKED - resolve the blockers above before changing bias.')
        if (-not $integrity.ok) {
            $lines.Add('Restore or inspect this install manifest before trying again. Nothing has been modified.')
        }
    }
    $lines.Add('Preview only: nothing has been written yet.')
    $preview.lines = @($lines.ToArray())
    return [pscustomobject]$preview
}

function Invoke-ClayPotatoBiasChange {
    param(
        [string]$ManifestPath,
        [object]$Bias = 0,
        [switch]$Approved,
        [string]$ConfirmToken = ''
    )
    $report = [ordered]@{
        ok = $false
        error = ''
        manifestPath = $ManifestPath
        gameName = ''
        targetExe = ''
        targetDir = ''
        oldBias = ''
        newBias = ''
        iniPath = ''
        oldIniSha256 = ''
        newIniSha256 = ''
        updatedAt = ''
        biasHistoryCount = 0
        bytesWritten = 0
        results = @()
    }
    try {
        if (-not $Approved) { throw 'Bias change refused: the explicit -Approved switch is required.' }
        $cfg = Get-ClayPotatoConfig
        $expectedToken = if ($cfg.safety.PSObject.Properties['biasToken'] -and $cfg.safety.biasToken) { [string]$cfg.safety.biasToken } else { 'BIAS' }
        if (([string]$ConfirmToken).Trim().ToUpperInvariant() -ne $expectedToken.ToUpperInvariant()) {
            throw "Bias change refused: typed $expectedToken confirmation is required."
        }
        $preview = Get-ClayPotatoBiasChangePreview -ManifestPath $ManifestPath -Bias $Bias
        if (-not $preview.ok) { throw "Bias change refused: $($preview.error)" }
        $report.gameName = [string]$preview.gameName
        $report.targetExe = [string]$preview.targetExe
        $report.targetDir = [string]$preview.targetDir
        $report.oldBias = [string]$preview.oldBias
        $report.newBias = [string]$preview.newBias
        $report.iniPath = [string]$preview.iniPath
        if (-not $preview.canApply) {
            $reasons = @($preview.issues | Where-Object { $_ -and $_.reason } | ForEach-Object { "$($_.name): $($_.reason)" })
            if ($reasons.Count -eq 0) { $reasons = @('The manifest is not in a safe state to change bias.') }
            throw "Bias change refused: $($reasons -join '; ')"
        }
        $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $iniFileName = if ($cfg.proxy.iniFileName) { [string]$cfg.proxy.iniFileName } else { 'claypotato.ini' }
        $iniEntries = @($m.files | Where-Object { $_ -and [string]$_.name -ieq $iniFileName -and $_.PSObject.Properties['kind'] -and [string]$_.kind -eq 'ini' })
        if ($iniEntries.Count -ne 1) { throw "Bias change refused: manifest must contain exactly one $iniFileName entry." }
        $iniEntry = $iniEntries[0]
        $targetDir = [string]$m.targetDir
        if (-not (Test-ClayPotatoSafeGameDir -Directory $targetDir)) { throw 'Bias change refused: target folder is not a safe game folder.' }
        $iniPath = Join-Path $targetDir $iniFileName
        if (-not (Test-ClayPotatoPathWithin -Path $iniPath -Parent $targetDir)) { throw 'Bias change refused: claypotato.ini escaped the game folder.' }
        if (-not (Test-Path -LiteralPath $iniPath -PathType Leaf)) { throw 'Bias change refused: installed claypotato.ini is missing.' }
        if ([string]$m.targetExe -and (Test-ClayPotatoGameRunning -TargetExe ([string]$m.targetExe))) {
            throw 'Bias change refused: the game is currently running. Close it first.'
        }
        $oldIniSha = if ($iniEntry.PSObject.Properties['installedSha256']) { [string]$iniEntry.installedSha256 } else { '' }
        $currentIniHash = Get-ClayPotatoSha256 -Path $iniPath
        if (-not $oldIniSha -or $currentIniHash -ine $oldIniSha) {
            throw 'Bias change refused: claypotato.ini changed after install (hash mismatch). Restore or inspect the manifest first.'
        }
        $freshIntegrity = Get-ClayPotatoManifestIntegrity -Manifest $m
        if (-not $freshIntegrity.ok) {
            $reasons = @($freshIntegrity.issues | Where-Object { $_ } | ForEach-Object { "$($_.name): $($_.reason)" })
            throw "Bias change refused: $($reasons -join '; ')"
        }
        $biasValue = ConvertTo-ClayPotatoBiasValue -Value $Bias
        $newBiasText = Format-ClayPotatoBiasValue -Value $biasValue
        $newContent = Get-ClayPotatoProxyIniContent -Config $cfg -Bias $biasValue
        $newHash = Get-ClayPotatoTextSha256 -Text $newContent
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        $newSize = [int64]$utf8.GetByteCount($newContent)
        $oldIniBytes = [System.IO.File]::ReadAllBytes($iniPath)
        $oldManifestText = [System.IO.File]::ReadAllText($ManifestPath)
        $now = (Get-Date).ToString('o')
        $history = New-Object System.Collections.Generic.List[object]
        if ($m.PSObject.Properties['biasHistory']) {
            foreach ($h in @($m.biasHistory)) { if ($h) { $history.Add($h) } }
        }
        $history.Add([pscustomobject][ordered]@{
            from = [string]$preview.oldBias
            to = $newBiasText
            at = $now
            by = 'RIGKIT v4.1.0'
        })
        $m | Add-Member -NotePropertyName bias -NotePropertyValue $newBiasText -Force
        $m | Add-Member -NotePropertyName updatedAt -NotePropertyValue $now -Force
        $m | Add-Member -NotePropertyName updatedBy -NotePropertyValue 'RIGKIT v4.1.0' -Force
        $m | Add-Member -NotePropertyName biasHistory -NotePropertyValue @($history.ToArray()) -Force
        $iniEntry | Add-Member -NotePropertyName installedSha256 -NotePropertyValue $newHash -Force
        $iniEntry | Add-Member -NotePropertyName installedSizeBytes -NotePropertyValue $newSize -Force
        $newManifestJson = ($m | ConvertTo-Json -Depth 8)
        try {
            [System.IO.File]::WriteAllText($iniPath, $newContent, $utf8)
            if ((Get-ClayPotatoSha256 -Path $iniPath) -ine $newHash) {
                throw 'Written claypotato.ini hash verification failed.'
            }
            [System.IO.File]::WriteAllText($ManifestPath, $newManifestJson, $utf8)
        } catch {
            try { [System.IO.File]::WriteAllBytes($iniPath, $oldIniBytes) } catch { }
            try { [System.IO.File]::WriteAllText($ManifestPath, $oldManifestText, $utf8) } catch { }
            throw
        }
        $report.ok = $true
        $report.gameName = if ($m.PSObject.Properties['gameName']) { [string]$m.gameName } else { [string]$report.gameName }
        $report.oldIniSha256 = $oldIniSha
        $report.newIniSha256 = $newHash
        $report.updatedAt = $now
        $report.biasHistoryCount = [int]$history.Count
        $report.bytesWritten = [int]$newSize
        $report.results = @([pscustomobject][ordered]@{
            name = $iniFileName
            kind = 'ini'
            status = 'updated'
            ok = $true
            oldSha256 = $oldIniSha
            newSha256 = $newHash
            sizeBytes = $newSize
        })
        Write-ClayPotatoLog "Changed Clay Potato bias for $($m.gameName): +$($preview.oldBias) -> +$newBiasText; only $iniFileName rewritten; manifest $ManifestPath; history=$($history.Count)"
        return [pscustomobject]$report
    } catch {
        $report.ok = $false
        $report.error = $_.Exception.Message
        Write-ClayPotatoLog "Bias change failed: $($_.Exception.Message)"
        return [pscustomobject]$report
    }
}

# ==============================================================================
# Interactive menu (GPU Tweaks -> Clay Potato Lab)
# ==============================================================================
function Show-ClayPotatoBanner {
    Show-GpuTweaksBanner
    Write-Host "  ${pur}:: CLAY POTATO LAB (EXPERIMENTAL / EDUCATIONAL) ::$rst"
    Write-Host ''
}

function Get-ClayPotatoShortText {
    param([string]$Text, [int]$MaxLength = 62)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $t = ([string]$Text -replace '\s+', ' ').Trim()
    if ($t.Length -le $MaxLength) { return $t }
    if ($MaxLength -le 3) { return $t.Substring(0, $MaxLength) }
    return $t.Substring(0, $MaxLength - 3) + '...'
}

function Write-ClayPotatoLines {
    param([object[]]$Lines)
    foreach ($line in @($Lines)) { Write-Host "  $line" }
}

function Get-ClayPotatoDynamicOptInToken {
    param($Config = $null)
    if (-not $Config) {
        try { $Config = Get-ClayPotatoConfig } catch { $Config = $null }
    }
    if ($Config -and $Config.PSObject.Properties['safety'] -and $Config.safety -and
        $Config.safety.PSObject.Properties['dynamicOptInToken'] -and $Config.safety.dynamicOptInToken) {
        return [string]$Config.safety.dynamicOptInToken
    }
    return 'D3D11'
}

function Test-ClayPotatoInteractiveColor {
    if (-not [string]::IsNullOrEmpty([string]$env:NO_COLOR)) { return $false }
    if ([string]$env:TERM -ieq 'dumb') { return $false }
    try { if ([Console]::IsOutputRedirected) { return $false } } catch { }
    try {
        if ($Host -and $Host.Name -and ([string]$Host.Name -eq 'ServerRemoteHost')) { return $false }
    } catch { }
    return $true
}

function Get-ClayPotatoUiPalette {
    param([switch]$Color)
    $pal = [ordered]@{
        Reset = ''; Red = ''; Yellow = ''; Cyan = ''; Green = ''
        Purple = ''; White = ''; Gray = ''; Silver = ''; Bold = ''
    }
    if ($Color) {
        $esc = [char]27
        $map = [ordered]@{
            Reset = @('rst', "$esc[0m")
            Red = @('red', "$esc[38;2;255;69;58m")
            Yellow = @('yel', "$esc[38;2;255;214;10m")
            Cyan = @('cyn', "$esc[38;2;90;200;250m")
            Green = @('grn', "$esc[38;2;52;199;89m")
            Purple = @('pur', "$esc[38;2;191;90;242m")
            White = @('wht', "$esc[38;2;242;244;248m")
            Gray = @('gry', "$esc[38;2;130;138;150m")
            Silver = @('slv', "$esc[38;2;185;192;204m")
        }
        foreach ($key in @($map.Keys)) {
            $varName = [string]$map[$key][0]
            $fallback = [string]$map[$key][1]
            $found = Get-Variable -Name $varName -Scope Script -ErrorAction SilentlyContinue
            if (-not $found) { $found = Get-Variable -Name $varName -ErrorAction SilentlyContinue }
            if ($found -and $null -ne $found.Value -and [string]$found.Value) {
                $pal[$key] = [string]$found.Value
            } else {
                $pal[$key] = $fallback
            }
        }
        $pal.Bold = "$esc[1m"
    }
    return [pscustomobject]$pal
}

function Add-ClayPotatoCardTop {
    param($Lines, $P, [string]$Title, [string]$Badge, [string]$BadgeColor)
    if (-not $BadgeColor) { $BadgeColor = $P.White }
    $Lines.Add("  $($P.Gray)+------------------------------------------------------------$($P.Reset)")
    $Lines.Add("  $($P.Gray)|$($P.Reset) $BadgeColor$($P.Bold)$Badge$($P.Reset) $($P.White)$Title$($P.Reset)")
}

function Add-ClayPotatoCardRow {
    param($Lines, $P, [string]$Label, [string]$Value, [string]$ValueColor = '')
    if (-not $ValueColor) { $ValueColor = $P.White }
    if ($null -eq $Value) { $Value = '' }
    $Lines.Add("  $($P.Gray)|$($P.Reset) $($P.Gray)$($Label.PadRight(11))$($P.Reset) $ValueColor$Value$($P.Reset)")
}

function Add-ClayPotatoCardBottom {
    param($Lines, $P, [string]$Note = '')
    $Lines.Add("  $($P.Gray)+------------------------------------------------------------$($P.Reset)")
    if ($Note) { $Lines.Add("  $($P.Silver)$Note$($P.Reset)") }
}

function Split-ClayPotatoCardText {
    param([string]$Text, [int]$MaxLength = 78)
    $out = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    if ($MaxLength -lt 8) { $MaxLength = 8 }
    $t = ([string]$Text -replace '\s+', ' ').Trim()
    while ($t.Length -gt $MaxLength) {
        $cut = $t.LastIndexOf(' ', $MaxLength)
        if ($cut -lt 1) { $cut = $MaxLength }
        $part = $t.Substring(0, $cut).TrimEnd()
        if ($part) { $out.Add($part) }
        $t = $t.Substring($cut).TrimStart()
    }
    if ($t.Length -gt 0) { $out.Add($t) }
    return @($out.ToArray())
}

function Add-ClayPotatoCardWrappedRow {
    param($Lines, $P, [string]$Label, [string]$Value, [string]$ValueColor = '')
    if (-not $ValueColor) { $ValueColor = $P.White }
    $chunks = @(Split-ClayPotatoCardText -Text ([string]$Value) -MaxLength 78)
    if ($chunks.Count -eq 0) { $chunks = @('') }
    Add-ClayPotatoCardRow -Lines $Lines -P $P -Label $Label -Value $chunks[0] -ValueColor $ValueColor
    for ($i = 1; $i -lt $chunks.Count; $i++) {
        $Lines.Add("  $($P.Gray)|$($P.Reset) $($P.Gray)$(' ' * 11)$($P.Reset) $ValueColor$($chunks[$i])$($P.Reset)")
    }
}

function Format-ClayPotatoTestedGamesCard {
    param([switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    $games = @(Get-ClayPotatoTestedGames | Where-Object { $_ })
    if ($games.Count -eq 0) { return @('No tested games are configured yet.') }
    for ($i = 0; $i -lt $games.Count; $i++) {
        $g = $games[$i]
        if ($i -gt 0) { $lines.Add('') }
        $status = if ($g.PSObject.Properties['status'] -and $g.status) { ([string]$g.status).Trim() } else { 'Tested' }
        $badge = '[' + $status.ToUpperInvariant() + ']'
        $badgeColor = if ($status -ieq 'Tested') { $p.Green } else { $p.Yellow }
        $exe = if ($g.PSObject.Properties['executable']) { [string]$g.executable } else { '' }
        $title = if ($exe) { "$($g.name) [$exe]" } else { [string]$g.name }
        Add-ClayPotatoCardTop -Lines $lines -P $p -Title $title -Badge $badge -BadgeColor $badgeColor
        if ($g.PSObject.Properties['api'] -and $g.api) {
            Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'API' -Value ([string]$g.api) -ValueColor $p.Cyan
        }
        $proxyText = ''
        if ($g.PSObject.Properties['proxyText'] -and $g.proxyText) { $proxyText = [string]$g.proxyText }
        elseif ($g.PSObject.Properties['proxies'] -and $g.proxies) { $proxyText = @($g.proxies | Where-Object { $_ }) -join ', ' }
        if ($proxyText) {
            Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'Proxies' -Value $proxyText -ValueColor $p.White
        }
        if ($g.PSObject.Properties['biasTested'] -and $g.biasTested) {
            Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'Bias' -Value ([string]$g.biasTested) -ValueColor $p.Cyan
        }
        if ($g.PSObject.Properties['noGrass'] -and $g.noGrass) {
            Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'No Grass' -Value ([string]$g.noGrass) -ValueColor $p.Yellow
        }
        if ($g.PSObject.Properties['notes'] -and $g.notes) {
            Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'Note' -Value ([string]$g.notes) -ValueColor $p.Silver
        }
        Add-ClayPotatoCardBottom -Lines $lines -P $p
    }
    $footerText = 'Experimental: user-tested setups on this PC only. Results vary by game version; unsigned proxies may be rejected by anti-cheat or online services.'
    foreach ($chunk in @(Split-ClayPotatoCardText -Text $footerText -MaxLength 92)) {
        $lines.Add("  $($p.Silver)$chunk$($p.Reset)")
    }
    return @($lines.ToArray())
}

function Format-ClayPotatoInstallPreviewCard {
    param($Plan, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Plan) { return @('No Clay Potato install plan available.') }
    $dynUsed = [bool]($Plan.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$Plan.dynamicD3D11OptInUsed)
    $dynAvail = [bool]($Plan.PSObject.Properties['dynamicD3D11OptInAvailable'] -and [bool]$Plan.dynamicD3D11OptInAvailable)
    $blockers = @($Plan.blockers | Where-Object { $_ })
    $warnings = @($Plan.warnings | Where-Object { $_ })
    $proxies = @($Plan.proxies | Where-Object { $_ })
    $proxyNames = @($proxies | ForEach-Object {
        $nameText = [string]$_.fileName
        if ($_.PSObject.Properties['dynamicOptIn'] -and [bool]$_.dynamicOptIn) { $nameText += ' (opt-in)' }
        $nameText
    }) -join ', '
    if (-not $proxyNames) { $proxyNames = 'none' }
    $fileNames = @($Plan.requiredFiles | ForEach-Object { [string]$_.name })
    if ($Plan.configEdit) { $fileNames += [string]$Plan.configEdit.name }
    $fileText = if ($fileNames.Count -gt 0) { $fileNames -join ', ' } else { 'none' }
    $ngText = if ($Plan.includeNoGrass) { 'ON (plaintext Engine.ini)' } elseif ($Plan.PSObject.Properties['noGrassSkipped'] -and $Plan.noGrassSkipped) { 'SKIPPED (requested ON, clay-only)' } else { 'OFF' }
    $conflicts = @($Plan.conflicts | Where-Object { $_ })
    $badge = '[BLOCKED]'; $badgeColor = $p.Red
    if ($Plan.canInstall) {
        $badge = '[READY]'; $badgeColor = $p.Green
    } elseif ($dynAvail -and -not $dynUsed) {
        $badge = '[OPT-IN REQUIRED]'; $badgeColor = $p.Yellow
    }
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "INSTALL PREVIEW - $($Plan.gameName) [$($Plan.architecture)]" -Badge $badge -BadgeColor $badgeColor
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Target' -Value ([string]$Plan.targetDir) -ValueColor $p.Silver
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Bias' -Value ("+$($Plan.bias)    No Grass: $ngText") -ValueColor $p.Cyan
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Proxies' -Value $proxyNames -ValueColor $(if ($proxies.Count -gt 0) { $p.White } else { $p.Yellow })
    if ($dynUsed) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'D3D11' -Value '[OPT-IN] Dynamic hint accepted; experimental d3d11.dll proxy included (may still fail / anti-cheat risk)' -ValueColor $p.Yellow
    } elseif ($dynAvail) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'D3D11' -Value '[HINT] Dynamic load hint detected; d3d11.dll proxy OFF until explicit opt-in' -ValueColor $p.Yellow
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Files' -Value $fileText -ValueColor $p.White
    if ($conflicts.Count -gt 0) {
        $conflictNames = @($conflicts | ForEach-Object { [string]$_.name }) -join ', '
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Conflicts' -Value "[OVERWRITE] $($conflicts.Count) existing file(s): $conflictNames" -ValueColor $p.Yellow
    } else {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Conflicts' -Value '[NONE]' -ValueColor $p.Green
    }
    foreach ($b in @($blockers | Select-Object -First 3)) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$b$($p.Reset)")
    }
    if ($blockers.Count -gt 3) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.Silver)+$($blockers.Count - 3) more blocker(s)$($p.Reset)")
    }
    $shownWarnings = New-Object System.Collections.Generic.List[string]
    foreach ($w in $warnings) {
        if ($shownWarnings.Count -ge 2) { break }
        $shownWarnings.Add([string]$w)
    }
    if ($Plan.PSObject.Properties['noGrassSkipped'] -and $Plan.noGrassSkipped) {
        $skipReasons = if ($Plan.PSObject.Properties['noGrassSkipReasons']) { @($Plan.noGrassSkipReasons | Where-Object { $_ }) } else { @() }
        $skipReason = if ($skipReasons.Count -gt 0) { Get-ClayPotatoShortText -Text ([string]$skipReasons[0]) -MaxLength 110 } else { 'clay-only fallback, no config edit' }
        $shownWarnings.Add("No Grass skipped: $skipReason")
    }
    foreach ($w in $shownWarnings) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Yellow)[WARN]$($p.Reset) $($p.Silver)$w$($p.Reset)")
    }
    if ($warnings.Count -gt 2) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Gray)[INFO]$($p.Reset) $($p.Gray)$($warnings.Count) warning(s) total; key notes shown above$($p.Reset)")
    }
    $footer = 'Preview only - nothing written. '
    if ($Plan.canInstall) {
        if ($Plan.requiresOverwrite) { $footer += 'Install needs typed OVERWRITE then CLAY.' }
        elseif ($dynAvail -and -not $dynUsed) { $footer += 'D3D11 proxy needs typed D3D11 opt-in; install needs typed CLAY.' }
        else { $footer += 'Install needs typed CLAY.' }
    } elseif ($dynAvail -and -not $dynUsed) {
        $footer += 'Resolve blockers or opt in with typed D3D11.'
    } else {
        $footer += 'Resolve the blockers before installing.'
    }
    Add-ClayPotatoCardBottom -Lines $lines -P $p -Note $footer
    return @($lines.ToArray())
}

function Format-ClayPotatoInstallResultCard {
    param($Result, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Result) { return @('No Clay Potato install result available.') }
    $ok = [bool]$Result.ok
    $nameText = ''
    if ($Result.PSObject.Properties['gameName'] -and $Result.gameName) { $nameText = [string]$Result.gameName }
    elseif ($Result.PSObject.Properties['targetDir'] -and $Result.targetDir) { $nameText = Split-Path -Leaf ([string]$Result.targetDir) }
    if (-not $nameText) { $nameText = 'Clay Potato' }
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "INSTALL RESULT - $nameText" -Badge $(if ($ok) { '[INSTALLED]' } else { '[FAILED]' }) -BadgeColor $(if ($ok) { $p.Green } else { $p.Red })
    if (-not $ok) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($Result.error)$($p.Reset)")
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Nothing was installed or changed.'
        return @($lines.ToArray())
    }
    $ngText = if ($Result.includeNoGrass) { 'ON' } elseif ($Result.PSObject.Properties['noGrassSkipped'] -and $Result.noGrassSkipped) { 'SKIPPED (requested ON, clay-only)' } else { 'OFF' }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Target' -Value ([string]$Result.targetDir) -ValueColor $p.Silver
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Bias' -Value ("+$($Result.bias)    No Grass: $ngText") -ValueColor $p.Cyan
    if ($Result.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$Result.dynamicD3D11OptInUsed) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'D3D11' -Value '[OPT-IN] experimental d3d11.dll proxy installed' -ValueColor $p.Yellow
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Written' -Value "$($Result.filesWritten) file(s), $($Result.backedUp) backup(s)" -ValueColor $p.White
    if ($Result.noGrassSkipped) {
        $skipReasons = @($Result.noGrassSkipReasons | Where-Object { $_ })
        $skipText = if ($skipReasons.Count -gt 0) { Get-ClayPotatoShortText -Text ([string]$skipReasons[0]) -MaxLength 120 } else { 'clay-only fallback, no config edit' }
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Note' -Value "[SKIPPED] No Grass: $skipText" -ValueColor $p.Yellow
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Manifest' -Value ([string]$Result.manifestPath) -ValueColor $p.Silver
    Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Next: close the game fully, then relaunch normally. Restore via [8] if anti-cheat or the game rejects the DLL.'
    return @($lines.ToArray())
}

function Format-ClayPotatoRestorePreviewCard {
    param($Preview, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Preview) { return @('No Clay Potato restore preview available.') }
    if (-not $Preview.ok) {
        Add-ClayPotatoCardTop -Lines $lines -P $p -Title 'RESTORE PREVIEW' -Badge '[BLOCKED]' -BadgeColor $p.Red
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($Preview.error)$($p.Reset)")
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Nothing was removed or restored.'
        return @($lines.ToArray())
    }
    $m = $Preview.manifest
    $gameName = if ($m -and $m.PSObject.Properties['gameName']) { [string]$m.gameName } else { '' }
    $actions = @($Preview.actions | Where-Object { $_ })
    $blockedActions = @($actions | Where-Object { $_.status -eq 'blocked' })
    $isUninstalled = [bool]($m -and $m.PSObject.Properties['uninstalled'] -and [bool]$m.uninstalled)
    $removeCount = @($actions | Where-Object { $_.status -eq 'remove' }).Count
    $restoreCount = @($actions | Where-Object { $_.status -eq 'restore' }).Count
    $skipCount = @($actions | Where-Object { $_.status -eq 'missing' -or $_.status -eq 'skip' }).Count
    $badge = '[READY]'; $badgeColor = $p.Green
    if ($isUninstalled) { $badge = '[ALREADY UNINSTALLED]'; $badgeColor = $p.Yellow }
    elseif ($blockedActions.Count -gt 0) { $badge = '[BLOCKED]'; $badgeColor = $p.Red }
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "RESTORE PREVIEW - $gameName" -Badge $badge -BadgeColor $badgeColor
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Target' -Value ([string]$m.targetDir) -ValueColor $p.Silver
    $ngText = if ($m.includeNoGrass) { 'ON' } elseif ($m.PSObject.Properties['requestedNoGrass'] -and [bool]$m.requestedNoGrass) { 'OFF (requested ON, skipped)' } else { 'OFF' }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Bias' -Value ("+$([string]$m.bias)    No Grass: $ngText") -ValueColor $p.Cyan
    $restoreLastEdit = Get-ClayPotatoManifestLastEdit -Manifest $m
    if ($restoreLastEdit.summary) {
        Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'Last edit' -Value ([string]$restoreLastEdit.summary) -ValueColor $p.Silver
    }
    $proxyNames = @()
    if ($m.PSObject.Properties['proxies'] -and @($m.proxies).Count -gt 0) {
        $proxyNames = @($m.proxies | ForEach-Object { "$([string]$_.name) ($([string]$_.api))" })
    }
    if ($proxyNames.Count -gt 0) { Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Proxies' -Value ($proxyNames -join ', ') -ValueColor $p.White }
    if ($m.PSObject.Properties['dynamicD3D11OptInUsed'] -and [bool]$m.dynamicD3D11OptInUsed) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'D3D11' -Value '[OPT-IN] dynamic d3d11.dll proxy was installed' -ValueColor $p.Yellow
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Actions' -Value "[REMOVE $removeCount] [RESTORE $restoreCount] [SKIP $skipCount] [BLOCKED $($blockedActions.Count)]" -ValueColor $p.White
    foreach ($a in $actions) {
        switch ($a.status) {
            'remove' { $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Yellow)[REMOVE]$($p.Reset) $($p.White)$($a.name)$($p.Reset) $($p.Gray)- RIGKIT-added file$($p.Reset)") }
            'restore' { $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Cyan)[RESTORE]$($p.Reset) $($p.White)$($a.name)$($p.Reset) $($p.Gray)- original from backup$($p.Reset)") }
            'missing' { $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Gray)[SKIP]$($p.Reset) $($p.Silver)$($a.name) - already absent$($p.Reset)") }
            'blocked' { $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($a.name)$($p.Reset) $($p.Red)- $($a.reason)$($p.Reset)") }
            default { $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Gray)[SKIP]$($p.Reset) $($p.Silver)$($a.name) - $($a.reason)$($p.Reset)") }
        }
    }
    if ($isUninstalled) {
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'This manifest is already marked as uninstalled.'
    } elseif ($blockedActions.Count -gt 0) {
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Preview only - resolve blocked items before restoring. Nothing was changed.'
    } else {
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Preview only - nothing changed. Restore needs typed RESTORE. Only manifest files are touched.'
    }
    return @($lines.ToArray())
}

function Format-ClayPotatoRestoreResultCard {
    param($Result, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Result) { return @('No Clay Potato restore result available.') }
    $ok = [bool]$Result.ok
    $nameText = ''
    if ($Result.PSObject.Properties['gameName'] -and $Result.gameName) { $nameText = [string]$Result.gameName }
    elseif ($Result.PSObject.Properties['targetDir'] -and $Result.targetDir) { $nameText = Split-Path -Leaf ([string]$Result.targetDir) }
    if (-not $nameText) { $nameText = 'Clay Potato' }
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "RESTORE RESULT - $nameText" -Badge $(if ($ok) { '[RESTORED]' } else { '[RESTORE FAILED]' }) -BadgeColor $(if ($ok) { $p.Green } else { $p.Red })
    if ($ok) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Target' -Value ([string]$Result.targetDir) -ValueColor $p.Silver
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Results' -Value "removed $($Result.removed), restored $($Result.restored), missing $($Result.missing)" -ValueColor $p.White
        if ($Result.PSObject.Properties['uninstalledAt'] -and $Result.uninstalledAt) {
            $restoredAt = Format-ClayPotatoLocalTimeText -Timestamp ([string]$Result.uninstalledAt)
            Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Last edit' -Value "Restored / uninstalled at $restoredAt" -ValueColor $p.Cyan
        }
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Manifest' -Value ("$($Result.manifestPath) [uninstalled]") -ValueColor $p.Silver
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'All recorded changes were undone. Other DLLs, mods, or files were left alone.'
    } else {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($Result.error)$($p.Reset)")
        if (@($Result.results).Count -gt 0) {
            foreach ($r in @($Result.results | Where-Object { $_ -and -not $_.ok } | Select-Object -First 5)) {
                $tag = if ($r.status -eq 'blocked') { '[BLOCKED]' } else { '[FAILED]' }
                $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)$tag$($p.Reset) $($p.White)$($r.name)$($p.Reset) $($p.Red)- $($r.message)$($p.Reset)")
            }
        }
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Manifest was left active. Inspect blocked items before trying again.'
    }
    return @($lines.ToArray())
}

function Format-ClayPotatoBiasChangePreviewCard {
    param($Preview, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Preview) { return @('No Change Bias preview available.') }
    if (-not $Preview.ok) {
        Add-ClayPotatoCardTop -Lines $lines -P $p -Title 'CHANGE BIAS PREVIEW' -Badge '[BLOCKED]' -BadgeColor $p.Red
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($Preview.error)$($p.Reset)")
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Nothing was written.'
        return @($lines.ToArray())
    }
    $canApply = [bool]$Preview.canApply
    $issues = @($Preview.issues | Where-Object { $_ })
    $integrityOk = [bool](@($issues | Where-Object { $_.status -eq 'changed' -or $_.status -eq 'missing' -or $_.kind -eq 'manifest' -or $_.kind -eq 'target' }).Count -eq 0)
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "CHANGE BIAS PREVIEW - $($Preview.gameName)" -Badge $(if ($canApply) { '[READY]' } else { '[BLOCKED]' }) -BadgeColor $(if ($canApply) { $p.Green } else { $p.Red })
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Target' -Value ([string]$Preview.targetDir) -ValueColor $p.Silver
    if (@($Preview.proxies).Count -gt 0) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Proxies' -Value (@($Preview.proxies) -join ', ') -ValueColor $p.White
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Bias' -Value ("+$($Preview.oldBias) -> +$($Preview.newBias)") -ValueColor $p.Cyan
    if ($Preview.PSObject.Properties['lastEdit'] -and $Preview.lastEdit) {
        Add-ClayPotatoCardWrappedRow -Lines $lines -P $p -Label 'Last edit' -Value ([string]$Preview.lastEdit) -ValueColor $p.Silver
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'File' -Value 'claypotato.ini only (proxy DLLs and Engine.ini stay untouched)' -ValueColor $p.White
    if ($integrityOk) {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Integrity' -Value "[OK] $($Preview.filesChecked) installed file(s) match manifest hashes" -ValueColor $p.Green
    } else {
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Integrity' -Value '[BLOCKED] installed files do not match manifest hashes' -ValueColor $p.Red
    }
    foreach ($issue in @($issues | Select-Object -First 4)) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($issue.name)$($p.Reset) $($p.Red)- $($issue.reason)$($p.Reset)")
    }
    if ($issues.Count -gt 4) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.Silver)+$($issues.Count - 4) more issue(s)$($p.Reset)")
    }
    $biasToken = 'BIAS'
    try {
        $cfg = Get-ClayPotatoConfig
        if ($cfg.safety.PSObject.Properties['biasToken'] -and $cfg.safety.biasToken) { $biasToken = [string]$cfg.safety.biasToken }
    } catch { }
    $footer = if ($canApply) { "Preview only - nothing written. Type $biasToken to update claypotato.ini only." } else { 'Preview only - nothing written. Resolve the blockers before changing bias.' }
    Add-ClayPotatoCardBottom -Lines $lines -P $p -Note $footer
    return @($lines.ToArray())
}

function Format-ClayPotatoBiasChangeResultCard {
    param($Result, [switch]$Color)
    $p = Get-ClayPotatoUiPalette -Color:$Color
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Result) { return @('No Change Bias result available.') }
    $ok = [bool]$Result.ok
    $nameText = if ($Result.PSObject.Properties['gameName'] -and $Result.gameName) { [string]$Result.gameName } else { '' }
    Add-ClayPotatoCardTop -Lines $lines -P $p -Title "CHANGE BIAS RESULT - $nameText" -Badge $(if ($ok) { '[BIAS UPDATED]' } else { '[FAILED]' }) -BadgeColor $(if ($ok) { $p.Green } else { $p.Red })
    if (-not $ok) {
        $lines.Add("  $($p.Gray)|$($p.Reset) $($p.Red)[BLOCKED]$($p.Reset) $($p.White)$($Result.error)$($p.Reset)")
        Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Nothing was changed.'
        return @($lines.ToArray())
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Bias' -Value ("+$($Result.oldBias) -> +$($Result.newBias)") -ValueColor $p.Cyan
    if ($Result.PSObject.Properties['updatedAt'] -and $Result.updatedAt) {
        $biasEditAt = Format-ClayPotatoLocalTimeText -Timestamp ([string]$Result.updatedAt)
        Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Last edit' -Value "Bias +$($Result.oldBias) -> +$($Result.newBias) at $biasEditAt" -ValueColor $p.Cyan
    }
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Scope' -Value 'claypotato.ini only; proxy DLLs and Engine.ini untouched' -ValueColor $p.White
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'History' -Value "$($Result.biasHistoryCount) change(s) recorded in manifest" -ValueColor $p.Silver
    Add-ClayPotatoCardRow -Lines $lines -P $p -Label 'Manifest' -Value ([string]$Result.manifestPath) -ValueColor $p.Silver
    Add-ClayPotatoCardBottom -Lines $lines -P $p -Note 'Next: close the game completely and relaunch it so the proxy reloads the new bias.'
    return @($lines.ToArray())
}

function Read-ClayPotatoManualPathInteractive {
    Clear-Host
    Show-ClayPotatoBanner
    Write-Host "  ${cyn}:: MANUAL GAME TARGET ::$rst"
    Write-Host "  ${gry}Enter a game .exe path or a game folder path. Drag and drop works in many consoles.$rst"
    Write-Host "  ${gry}Type C to cancel.$rst"
    Write-Host ''
    $val = (Read-Host "  Path / C").Trim().Trim('"').Trim("'")
    if (-not $val -or $val -match '^(?i)c$') { return '' }
    return $val
}

function Select-ClayPotatoGameFromReport {
    param($Report)
    $games = @($Report.games | Where-Object { $_ })
    if ($games.Count -eq 0) { return $null }
    $shown = @($games | Select-Object -First 24)
    $items = @()
    for ($i = 0; $i -lt $shown.Count; $i++) {
        $g = $shown[$i]
        $clay = $g.features.clayPotato
        $ng = $g.features.noGrass
        $clayTag = if ($clay.available) { 'CLAY OK' } else { 'CLAY BLOCKED' }
        $ngTag = if ($ng.available) { 'NOGRASS OK' } elseif ($ng.status -eq 'blocked') { 'NOGRASS BLOCKED' } else { 'NOGRASS N/A' }
        $color = if ($clay.available) { $grn } else { $yel }
        $arch = if ($g.architecture) { [string]$g.architecture } else { '?' }
        $desc = Get-ClayPotatoShortText -Text "$arch | $clayTag | $ngTag | $($g.exeName)" -MaxLength 62
        $items += @{ Key = [string]($i + 1); Label = [string]$g.name; Color = $color; Desc = $desc }
    }
    $items += @{ Key = 'B'; Label = 'Cancel'; Color = $gry; Desc = 'Return without changing the selected target' }
    $warnCount = @($Report.warnings).Count
    $firstWarning = if ($warnCount -gt 0) { [string]@($Report.warnings)[0] } else { '' }
    $header = {
        Show-ClayPotatoBanner
        Write-Host "  ${cyn}:: SELECT GAME TARGET ::$rst   ${gry}Read-only static PE and config scan$rst"
        Write-Host "  ${slv}Games:$rst ${wht}$($shown.Count)$rst   ${gry}No live memory is read or patched.$rst"
        if ($warnCount -gt 0) {
            Write-Host "  ${yel}Scan notes: $warnCount$rst ${gry}$(Get-ClayPotatoShortText -Text $firstWarning -MaxLength 82)$rst"
        }
        Write-Host ''
    }
    $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'claypotatopick'
    if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return $null }
    $idx = 0
    if ([int]::TryParse([string]$pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $shown.Count) {
        return $shown[$idx - 1]
    }
    return $null
}

function Select-ClayPotatoBiasInteractive {
    param(
        [object]$CurrentValue = 0,
        [string]$Title = 'FULL CLAY POTATO TEXTURE BIAS',
        [string]$Subtitle = 'Local D3D9/D3D11 proxy (not DXVK)',
        [string]$MenuKey = 'claypotatobias'
    )
    try { $currentVal = ConvertTo-ClayPotatoBiasValue -Value $CurrentValue } catch { $currentVal = [decimal]0 }
    $cfg = Get-ClayPotatoConfig
    $minText = Format-ClayPotatoBiasValue -Value ([decimal]$cfg.proxy.biasMin)
    $maxText = Format-ClayPotatoBiasValue -Value ([decimal]$cfg.proxy.biasMax)
    $presets = @(Get-ClayPotatoBiasPresets)
    while ($true) {
        $currentText = Format-ClayPotatoBiasValue -Value $currentVal
        $items = @()
        $keyMap = @{}
        for ($i = 0; $i -lt $presets.Count; $i++) {
            $p = $presets[$i]
            $key = [string]($i + 1)
            $keyMap[$key] = $p.value
            $color = if ($p.value -eq 0) { $grn } elseif ($p.value -le 3) { $cyn } elseif ($p.value -le 10) { $yel } else { $red }
            $desc = Get-ClayPotatoShortText -Text ([string]$p.description) -MaxLength 78
            $items += @{ Key = $key; Label = "$($p.name) (+$($p.valueText))"; Color = $color; Desc = $desc }
        }
        $items += @{ Key = 'C'; Label = 'Custom number (0.00 to +15.99)'; Color = $cyn; Desc = "Enter an exact value manually; current +$currentText" }
        $items += @{ Key = 'B'; Label = 'Back'; Color = $gry; Desc = "Current +$currentText" }
        $header = {
            Show-ClayPotatoBanner
            Write-Host "  ${cyn}:: $Title ::$rst   ${gry}$Subtitle$rst"
            Write-Host "  ${slv}Current bias:$rst ${wht}+$currentText$rst   ${gry}Range $minText to +$maxText; DLL clamps to -16.0 to +15.99.$rst"
            Write-Host "  ${gry}Sampler MipLODBias only. Native resolution and texture colors are kept; no scaling.$rst"
            Write-Host ''
        }
        $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey $MenuKey
        if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return $null }
        if ($pick -eq 'C') {
            $raw = Read-Host "  Enter texture bias from $minText to +$maxText, or Enter to cancel"
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            try {
                return (ConvertTo-ClayPotatoBiasValue -Value $raw)
            } catch {
                Write-Host "  ${red}[ERROR]$rst $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
        }
        if ($keyMap.ContainsKey([string]$pick)) { return $keyMap[[string]$pick] }
    }
}

function Show-ClayPotatoBiasMenu {
    while ($true) {
        $picked = Select-ClayPotatoBiasInteractive -CurrentValue $script:ClayPotatoBias -MenuKey 'claypotatobias'
        if ($null -eq $picked) { return }
        $script:ClayPotatoBias = [decimal]$picked
    }
}

function Show-ClayPotatoChangeBiasMenu {
    $manifests = @(Get-ClayPotatoManifestList)
    if ($manifests.Count -eq 0) {
        Write-Host "  ${gry}No active RIGKIT Clay Potato manifests found in Backups\\ClayPotato.$rst"
        Read-Host "  Press Enter to continue"
        return
    }
    $shown = @($manifests | Select-Object -First 24)
    $items = @()
    for ($i = 0; $i -lt $shown.Count; $i++) {
        $m = $shown[$i]
        $proxyTxt = if (@($m.proxies).Count -gt 0) { @($m.proxies) -join ', ' } else { 'proxy' }
        $ngMenuLabel = if ($m.noGrass) { 'ON' } elseif ($m.noGrassSkipped) { 'SKIPPED' } else { 'OFF' }
        $desc = Get-ClayPotatoShortText -Text "bias +$($m.bias) | last: $($m.lastEdit) | $proxyTxt | NoGrass=$ngMenuLabel" -MaxLength 78
        $items += @{ Key = [string]($i + 1); Label = "Change Bias: $($m.gameName)"; Color = $yel; Desc = $desc }
    }
    $items += @{ Key = 'B'; Label = 'Cancel'; Color = $gry; Desc = 'Return without changing bias' }
    $header = {
        Show-ClayPotatoBanner
        Write-Host "  ${cyn}:: CHANGE BIAS (INSTALLED) ::$rst"
        Write-Host "  ${gry}Only claypotato.ini and its manifest entry are updated; installed hashes are verified first.$rst"
        Write-Host ''
    }
    $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'claypotatochangepick'
    if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return }
    $idx = 0
    if (-not ([int]::TryParse([string]$pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $shown.Count)) { return }
    $selected = $shown[$idx - 1]
    $currentVal = [decimal]0
    try { $currentVal = ConvertTo-ClayPotatoBiasValue -Value $selected.bias } catch { $currentVal = [decimal]0 }
    $newBias = Select-ClayPotatoBiasInteractive -CurrentValue $currentVal -Title "CHANGE BIAS: $($selected.gameName)" -Subtitle 'Only claypotato.ini is rewritten; proxy DLLs and Engine.ini stay untouched' -MenuKey 'claypotatobiaschange'
    if ($null -eq $newBias) { return }
    $preview = Get-ClayPotatoBiasChangePreview -ManifestPath ([string]$selected.manifestPath) -Bias $newBias
    $clayColor = Test-ClayPotatoInteractiveColor
    Clear-Host
    Show-ClayPotatoBanner
    Write-ClayPotatoLines (Format-ClayPotatoBiasChangePreviewCard -Preview $preview -Color:$clayColor)
    if (-not $preview.ok -or -not $preview.canApply) {
        Read-Host "  Press Enter to continue"
        return
    }
    $tokenExpected = 'BIAS'
    try {
        $cfg = Get-ClayPotatoConfig
        if ($cfg.safety.PSObject.Properties['biasToken'] -and $cfg.safety.biasToken) { $tokenExpected = [string]$cfg.safety.biasToken }
    } catch { }
    Write-Host ''
    $token = (Read-Host "  Type $tokenExpected to apply, Enter cancels").Trim().ToUpperInvariant()
    if ($token -ne $tokenExpected.ToUpperInvariant()) {
        Write-Host "  ${gry}Bias change cancelled.$rst"
        Read-Host "  Press Enter to continue"
        return
    }
    $res = Invoke-ClayPotatoBiasChange -ManifestPath ([string]$selected.manifestPath) -Bias $newBias -Approved -ConfirmToken $token
    Clear-Host
    Show-ClayPotatoBanner
    Write-ClayPotatoLines (Format-ClayPotatoBiasChangeResultCard -Result $res -Color:$clayColor)
    Read-Host "  Press Enter to continue"
}

function Get-ClayPotatoScopeLines {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('RIGKIT Clay Potato Lab - Scope, Safety & Risks')
    $lines.Add('')
    $lines.Add('Educational and experimental only. Not a cheat, no anti-cheat bypass, no live memory patch.')
    $lines.Add('Game offset detection is read-only: static PE import RVA/file offsets and string offsets.')
    $lines.Add('RIGKIT never attaches to a game process, never reads live game memory, and never decrypts .ini.Encrypt.')
    $lines.Add('')
    $lines.Add('Full Clay Potato: local x64 d3d9.dll and/or d3d11.dll proxy forwarded to System32.')
    $lines.Add('  D3D9 patches IDirect3DDevice9 vtable index 69 (SetSamplerState), Reset, and state blocks.')
    $lines.Add('  D3D11 patches ID3D11Device vtable index 23 (CreateSamplerState) and adjusts MipLODBias.')
    $lines.Add('  Needs x64. Static d3d9.dll/d3d11.dll imports are preferred; a heuristic dynamic D3D11 hint can be opted in.')
    $lines.Add('  Dynamic D3D11 hint: d3d11.dll + D3D11CreateDevice strings with LoadLibrary/GetProcAddress imports.')
    $lines.Add('  Dynamic hint is heuristic, never automatic, and requires explicit typed D3D11 opt-in.')
    $lines.Add('  Dynamic opt-in may still fail at runtime; unsigned proxies may trigger anti-cheat or online rejection.')
    $lines.Add('  User bias range 0.00 to +15.99 (wider than DXVK +1.0); DLL clamp -16.0 to +15.99.')
    $lines.Add('  The local DLLs are unsigned; some overlays, anti-cheat, or online policies may reject them.')
    $lines.Add('  Texture sampling only; native resolution is preserved and no FPS gain is promised.')
    $lines.Add('')
    $lines.Add('No Grass / Vegetation: edits plaintext UE4 Engine.ini [SystemSettings] only.')
    $lines.Add('  RIGKIT does not support encrypted Engine.ini.Encrypt profiles and never bypasses them.')
    $lines.Add('  If blocked or unavailable, preview warns and the install falls back to clay-only with no config edit.')
    $lines.Add('  Results vary by game; some titles may ignore the cvars or regenerate configs.')
    $lines.Add('')
    $biasTokenLabel = 'BIAS'
    try {
        $scopeCfg = Get-ClayPotatoConfig
        if ($scopeCfg.safety.PSObject.Properties['biasToken'] -and $scopeCfg.safety.biasToken) { $biasTokenLabel = [string]$scopeCfg.safety.biasToken }
    } catch { }
    $lines.Add('Tested games list is experimental and user-tested only; results vary by game version and system.')
    $lines.Add('Every install is preview-first with typed OVERWRITE (if needed), typed CLAY, per-game manifest in Backups\\ClayPotato.')
    $lines.Add("Changing bias verifies installed file hashes first, rewrites only claypotato.ini, and needs typed $biasTokenLabel.")
    $lines.Add('Dynamic D3D11 opt-in is recorded in the manifest and removed by normal typed RESTORE.')
    $lines.Add('Restore is typed RESTORE and touches only files recorded in that manifest.')
    $lines.Add('RIGKIT never writes to System32, SysWOW64, or the Windows folder.')
    return @($lines.ToArray())
}

function Show-ClayPotatoRestoreMenu {
    $manifests = @(Get-ClayPotatoManifestList)
    if ($manifests.Count -eq 0) {
        Write-Host "  ${gry}No active RIGKIT Clay Potato manifests found in Backups\\ClayPotato.$rst"
        Read-Host "  Press Enter to continue"
        return
    }
    $shown = @($manifests | Select-Object -First 24)
    $items = @()
    for ($i = 0; $i -lt $shown.Count; $i++) {
        $m = $shown[$i]
        $ngMenuLabel = if ($m.noGrass) { 'ON' } elseif ($m.noGrassSkipped) { 'SKIPPED' } else { 'OFF' }
        $desc = Get-ClayPotatoShortText -Text "bias +$($m.bias) | last: $($m.lastEdit) | NoGrass=$ngMenuLabel" -MaxLength 78
        $items += @{ Key = [string]($i + 1); Label = "Restore: $($m.gameName)"; Color = $yel; Desc = $desc }
    }
    $items += @{ Key = 'B'; Label = 'Cancel'; Color = $gry; Desc = 'Return without restoring' }
    $header = {
        Show-ClayPotatoBanner
        Write-Host "  ${cyn}:: SELECT MANIFEST TO RESTORE ::$rst"
        Write-Host "  ${gry}Only files recorded in the chosen RIGKIT manifest are removed or restored.$rst"
        Write-Host ''
    }
    $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'claypotatorestorepick'
    if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return }
    $idx = 0
    if (-not ([int]::TryParse([string]$pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $shown.Count)) { return }
    $selected = $shown[$idx - 1]
    $preview = Get-ClayPotatoRestorePreview -ManifestPath ([string]$selected.manifestPath)
    $clayColor = Test-ClayPotatoInteractiveColor
    Clear-Host
    Show-ClayPotatoBanner
    Write-ClayPotatoLines (Format-ClayPotatoRestorePreviewCard -Preview $preview -Color:$clayColor)
    if (-not $preview.ok) { Read-Host "  Press Enter to continue"; return }
    Write-Host ''
    $token = (Read-Host "  Type $($script:ClayPotatoRestoreToken) to restore, Enter cancels").Trim().ToUpperInvariant()
    if ($token -ne ([string]$script:ClayPotatoRestoreToken).ToUpperInvariant()) {
        Write-Host "  ${gry}Restore cancelled.$rst"
        Read-Host "  Press Enter to continue"
        return
    }
    $res = Invoke-ClayPotatoRestore -ManifestPath ([string]$selected.manifestPath) -Approved -ConfirmToken $token
    Clear-Host
    Show-ClayPotatoBanner
    Write-ClayPotatoLines (Format-ClayPotatoRestoreResultCard -Result $res -Color:$clayColor)
    Read-Host "  Press Enter to continue"
}

function Show-ClayPotatoMenu {
    while ($true) {
        $script:ClayPotatoRestoreToken = 'RESTORE'
        try { $script:ClayPotatoRestoreToken = [string](Get-ClayPotatoConfig).safety.restoreToken } catch { }
        $activeManifests = @(Get-ClayPotatoManifestList)
        $activeCount = $activeManifests.Count
        $targetText = if ($script:ClayPotatoSelectedGame) { "$($script:ClayPotatoSelectedGame.name) [$($script:ClayPotatoSelectedGame.exeName)]" } else { 'none selected' }
        $biasText = Format-ClayPotatoBiasValue -Value ([decimal]$script:ClayPotatoBias)
        $noGrassText = if ($script:ClayPotatoIncludeNoGrass) { 'ON' } else { 'OFF' }
        $testedText = 'none'
        try {
            $testedAll = @(Get-ClayPotatoTestedGames)
            $testedNames = @($testedAll | Where-Object { $_.status -ieq 'Tested' } | ForEach-Object { [string]$_.name })
            $otherCount = $testedAll.Count - $testedNames.Count
            if ($otherCount -gt 0) { $testedNames += "$otherCount blocked" }
            $testedText = $testedNames -join ', '
            if (-not $testedText) { $testedText = 'none' }
            $testedText = Get-ClayPotatoShortText -Text $testedText -MaxLength 58
        } catch { }
        $header = {
            Show-ClayPotatoBanner
            Write-Host "  ${cyn}:: CLAY POTATO LAB ::$rst   ${gry}Experimental texture-only clay + no grass/vegetation$rst"
            Write-Host "  ${slv}Target:$rst ${wht}$targetText$rst   ${slv}Active manifests:$rst ${yel}$activeCount$rst"
            Write-Host "  ${slv}Bias:$rst ${wht}+$biasText$rst   ${slv}No Grass:$rst ${wht}$noGrassText$rst   ${gry}Local D3D9/D3D11 proxy (not DXVK)$rst"
            Write-Host "  ${slv}Tested:$rst ${wht}$testedText$rst ${gry}(experimental; [T] for details)$rst"
            Write-Host "  ${gry}Read-only PE/config offset scan first. Preview, typed CLAY, per-game manifest, typed BIAS/RESTORE.$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Scan Games (Automatic)'; Color = $cyn; Desc = 'Read-only running + Steam scan with PE import offsets' },
            @{ Key = '2'; Label = 'Manual Target (.exe or folder)'; Color = $cyn; Desc = 'Type or drag a game exe/folder; full offset report' },
            @{ Key = '3'; Label = "Texture Bias (+$biasText)"; Color = $cyn; Desc = 'Presets with descriptions plus custom 0.00 to +15.99' },
            @{ Key = '4'; Label = "No Grass / Vegetation ($noGrassText)"; Color = $cyn; Desc = 'Plaintext Engine.ini block; falls back to clay-only if blocked' },
            @{ Key = '5'; Label = 'Preview Install (Selected Game)'; Color = $grn; Desc = 'Read-only: files, config edit, conflicts, blockers' },
            @{ Key = '6'; Label = 'Install Selected Game...'; Color = $yel; Desc = 'Preview, typed OVERWRITE if needed, typed CLAY' },
            @{ Key = '7'; Label = 'Change Bias (Installed...)'; Color = $yel; Desc = 'Hash-check manifest, rewrite claypotato.ini only, typed BIAS' },
            @{ Key = '8'; Label = 'Installed Manifests & Restore...'; Color = $yel; Desc = 'Preview and type RESTORE; manifest-only undo' },
            @{ Key = 'T'; Label = 'Tested Games (Experimental)'; Color = $cyn; Desc = 'User-tested setups and blocked-target notes' },
            @{ Key = '9'; Label = 'Scope, Safety & Risks'; Color = $cyn; Desc = 'Educational scope, no anti-cheat bypass, limits' },
            @{ Key = 'L'; Label = 'View Clay Potato Log'; Color = $gry; Desc = 'Last 30 lines from Logs\\claypotato.log' },
            @{ Key = 'B'; Label = 'Back to GPU Tweaks'; Color = $gry; Desc = 'Return to the GPU Tweaks hub' }
        )
        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'claypotato'

        if ($opt -eq 'BACK' -or $opt -eq 'B') { return }

        if ($opt -eq '1') {
            Clear-Host
            Show-ClayPotatoBanner
            Write-Host "  ${gry}Scanning running processes and Steam libraries read-only...$rst"
            try {
                $report = Get-ClayPotatoGameScan
            } catch {
                Clear-Host
                Show-ClayPotatoBanner
                Write-Host "  ${red}[ERROR]$rst Scan failed: $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            if (@($report.games).Count -eq 0) {
                Clear-Host
                Show-ClayPotatoBanner
                Write-ClayPotatoLines (Format-ClayPotatoGameScanReport -Report $report)
                Read-Host "  Press Enter to continue"
                continue
            }
            $pick = Select-ClayPotatoGameFromReport -Report $report
            if ($pick) {
                $script:ClayPotatoSelectedGame = $pick
                Write-ClayPotatoLog "Selected game target $($pick.exePath) from scan ($(@($pick.sources) -join ', '))"
            }
            continue
        }

        if ($opt -eq '2') {
            $manualPath = Read-ClayPotatoManualPathInteractive
            if (-not $manualPath) { continue }
            Clear-Host
            Show-ClayPotatoBanner
            Write-Host "  ${gry}Inspecting manual target read-only...$rst"
            try {
                $report = Get-ClayPotatoManualScan -Path $manualPath
            } catch {
                Clear-Host
                Show-ClayPotatoBanner
                Write-Host "  ${red}[ERROR]$rst $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            Clear-Host
            Show-ClayPotatoBanner
            Write-ClayPotatoLines (Format-ClayPotatoGameScanReport -Report $report)
            if (@($report.games).Count -gt 0) {
                $script:ClayPotatoSelectedGame = @($report.games)[0]
                Write-Host ''
                Write-Host "  ${grn}:: TARGET SELECTED ::$rst $($script:ClayPotatoSelectedGame.name)"
                Write-ClayPotatoLog "Selected manual game target $($script:ClayPotatoSelectedGame.exePath)"
            }
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '3') { Show-ClayPotatoBiasMenu; continue }

        if ($opt -eq '4') {
            $script:ClayPotatoIncludeNoGrass = -not [bool]$script:ClayPotatoIncludeNoGrass
            continue
        }

        if ($opt -eq '5' -or $opt -eq '6') {
            if (-not $script:ClayPotatoSelectedGame) {
                Clear-Host
                Show-ClayPotatoBanner
                Write-Host "  ${yel}[NO TARGET]$rst Select a game with [1] Scan Games or [2] Manual Target first."
                Read-Host "  Press Enter to continue"
                continue
            }
            try {
                $plan = New-ClayPotatoInstallPlan -Game $script:ClayPotatoSelectedGame -Bias ([decimal]$script:ClayPotatoBias) -IncludeNoGrass:([bool]$script:ClayPotatoIncludeNoGrass)
            } catch {
                Clear-Host
                Show-ClayPotatoBanner
                Write-Host "  ${red}[ERROR]$rst Could not build preview: $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            $clayColor = Test-ClayPotatoInteractiveColor
            Clear-Host
            Show-ClayPotatoBanner
            Write-ClayPotatoLines (Format-ClayPotatoInstallPreviewCard -Plan $plan -Color:$clayColor)
            if ($plan.dynamicD3D11OptInAvailable -and -not $plan.dynamicD3D11OptInUsed) {
                $dynTokenExpected = Get-ClayPotatoDynamicOptInToken
                Write-Host ''
                Write-Host "  ${yel}[D3D11 HINT]$rst Heuristic dynamic D3D11 load hint detected. Opt-in is never automatic; the unsigned proxy may still fail or be rejected by anti-cheat/online services."
                $dynAnswer = (Read-Host "  Type $dynTokenExpected to add experimental d3d11.dll, or Enter to skip").Trim().ToUpperInvariant()
                if ($dynAnswer -eq $dynTokenExpected.ToUpperInvariant()) {
                    try {
                        $plan = New-ClayPotatoInstallPlan -Game $script:ClayPotatoSelectedGame -Bias ([decimal]$script:ClayPotatoBias) -IncludeNoGrass:([bool]$script:ClayPotatoIncludeNoGrass) -AllowDynamicD3D11
                    } catch {
                        Clear-Host
                        Show-ClayPotatoBanner
                        Write-Host "  ${red}[ERROR]$rst Could not rebuild plan with D3D11 opt-in: $($_.Exception.Message)"
                        Read-Host "  Press Enter to continue"
                        continue
                    }
                    Clear-Host
                    Show-ClayPotatoBanner
                    Write-ClayPotatoLines (Format-ClayPotatoInstallPreviewCard -Plan $plan -Color:$clayColor)
                }
            }
            if ($opt -eq '5') { Read-Host "  Press Enter to continue"; continue }
            if (-not $plan.canInstall) {
                Read-Host "  Press Enter to continue"
                continue
            }
            Write-Host ''
            $allowOverwrite = $false
            if ($plan.requiresOverwrite) {
                $ow = (Read-Host "  Type OVERWRITE to replace existing wrapper file(s), Enter cancels").Trim().ToUpperInvariant()
                if ($ow -ne 'OVERWRITE') {
                    Write-Host "  ${gry}Install cancelled.$rst"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                $allowOverwrite = $true
            }
            $token = (Read-Host "  Type CLAY to install, Enter cancels").Trim().ToUpperInvariant()
            if ($token -ne 'CLAY') {
                Write-Host "  ${gry}Install cancelled.$rst"
                Read-Host "  Press Enter to continue"
                continue
            }
            $res = Invoke-ClayPotatoInstall -Plan $plan -Approved -ConfirmToken $token -AllowOverwrite:$allowOverwrite
            Clear-Host
            Show-ClayPotatoBanner
            Write-ClayPotatoLines (Format-ClayPotatoInstallResultCard -Result $res -Color:$clayColor)
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '7') { Show-ClayPotatoChangeBiasMenu; continue }

        if ($opt -eq '8') { Show-ClayPotatoRestoreMenu; continue }

        if ($opt -eq 'T') {
            Clear-Host
            Show-ClayPotatoBanner
            Write-ClayPotatoLines (Format-ClayPotatoTestedGamesCard -Color:(Test-ClayPotatoInteractiveColor))
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '9') {
            Clear-Host
            Show-ClayPotatoBanner
            Write-ClayPotatoLines (Get-ClayPotatoScopeLines)
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq 'L') {
            Clear-Host
            Show-ClayPotatoBanner
            Write-Host "  ${cyn}:: CLAY POTATO LOG (last 30) ::$rst"
            if (Test-Path -LiteralPath $script:ClayPotatoLogPath -PathType Leaf) {
                foreach ($line in @(Get-Content -LiteralPath $script:ClayPotatoLogPath -Tail 30 -ErrorAction SilentlyContinue)) { Write-Host "  $line" }
            } else {
                Write-Host "  ${gry}No Clay Potato log entries yet.$rst"
            }
            Read-Host "  Press Enter to continue"
            continue
        }
    }
}


