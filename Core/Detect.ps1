# Core/Detect.ps1 - RIGKIT v4.1.0 hardware detection + capability map (vendor-neutral)
#
# This is the ONLY place that decides "what hardware is in this PC" and
# "what is this toolkit allowed to say about it". Everything else (menus,
# cleaner, backup vault, diagnostics) reads the object returned by
# Get-RigKitHardware instead of matching vendor strings itself.
#
# Shape of the returned object ($script:RigKitHw):
#   CpuName, GpuName, GpuDriver, GpuVendor, HwMode, Adapters[]
#   Slots[]        - every display-class registry slot found, with Vendor
#   ActiveSlot     - slot of the primary GPU (any vendor)            (or $null)
#   ActiveSlotCmd  - "HKLM\..." form of that slot for reg.exe
#   ActiveSlotVendor, ActiveSlotDesc
#   UmdSlot        - AMD slot that actually has a \UMD tuning key    (or $null)
#   UmdSlotDesc, HasUmd, UmdBackupPath
#   CacheTargets[] - shader-cache folders for the vendors present
#   Capabilities   - ordered map of capability -> bool
#
# Adding a new vendor later = add a classifier branch + cache paths here and
# a provider function; no menu code needs to change.

$script:RigKitVersion           = '4.1.0'
$script:RigKitDisplayRegBase    = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$script:RigKitDisplayRegBaseCmd = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'

function Get-VendorFromText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 'UNKNOWN' }
    if ($Text -match 'Advanced Micro Devices|\bAMD\b|Radeon|\bATI\b') { return 'AMD' }
    if ($Text -match 'NVIDIA|GeForce|Quadro|\bTesla\b')       { return 'NVIDIA' }
    if ($Text -match 'Intel')                                   { return 'Intel' }
    if ($Text -match 'Microsoft Basic|Basic Display|Basic Render') { return 'GENERIC' }
    return 'OTHER'
}

function Test-VirtualDisplayAdapter {
    # Virtual / remote / mirror display drivers (Parsec, StarDesk, IddSampleDriver,
    # Hyper-V, VMware, RDP mirror...) are display adapters too, but they are not
    # the GPU the user is tuning. They must never win "primary GPU".
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    return [bool]($Name -match 'Virtual|Remote Display|Mirror Driver|Indirect Display|IddSample|IddCx|Parsec|StarDesk|LuminonCore|Citrix|VMware|Hyper-V|Basic Display|Basic Render|DameWare|TeamViewer|AnyDesk|Splashtop|RustDesk')
}

function Get-GpuRegistryMemoryInfo {
    # Reads real adapter memory from the display-class driver keys.
    # Win32_VideoController.AdapterRAM is a 32-bit field: cards above 4 GB wrap
    # around, and some drivers report 0. HardwareInformation.qwMemorySize is
    # what Windows itself uses for the adapter's dedicated memory.
    $out = New-Object System.Collections.Generic.List[object]
    $base = $script:RigKitDisplayRegBase
    if (-not (Test-Path -LiteralPath $base)) { return @() }
    foreach ($i in 0..15) {
        $id = "{0:D4}" -f $i
        $path = Join-Path $base $id
        if (-not (Test-Path -LiteralPath $path)) { continue }
        try {
            $key = Get-Item -LiteralPath $path -ErrorAction Stop
            $desc = [string]$key.GetValue('DriverDesc', '')
            if ([string]::IsNullOrWhiteSpace($desc)) { continue }
            $bytes = [int64]0
            $qw = $key.GetValue('HardwareInformation.qwMemorySize', $null)
            if ($null -ne $qw) {
                if ($qw -is [byte[]]) {
                    if ($qw.Length -ge 8) { $bytes = [BitConverter]::ToInt64($qw, 0) }
                } else {
                    try { $bytes = [int64]$qw } catch {}
                }
            }
            if ($bytes -le 0) {
                $ms = $key.GetValue('HardwareInformation.MemorySize', $null)
                if ($ms -is [byte[]] -and $ms.Length -gt 0) {
                    $buf = New-Object byte[] 8
                    [Array]::Copy($ms, 0, $buf, 0, [Math]::Min(8, $ms.Length))
                    $bytes = [BitConverter]::ToInt64($buf, 0)
                } elseif ($null -ne $ms) {
                    try { $bytes = [int64]$ms } catch {}
                }
            }
            if ($bytes -lt 0) { $bytes = 0 }
            $out.Add([pscustomobject]@{
                Key    = $id
                Desc   = $desc
                VramMB = [int][math]::Round([double]$bytes / 1MB, 0)
            })
        } catch {}
    }
    return @($out.ToArray())
}

function Get-GpuKind {
    # Classifies an adapter as Integrated / Discrete / Virtual / Generic / Unknown.
    # Uses the vendor's own naming scheme (works for any model, no whitelist)
    # plus Virtual/Basic checks. VRAM is only used by the Low-Spec score, not
    # to guess the kind, because iGPUs can reserve large shared memory.
    param([string]$Name, [string]$Vendor = '', [int]$VramMB = 0)
    if ([string]::IsNullOrWhiteSpace($Name)) { return 'Unknown' }
    if ($Name -match 'Microsoft Basic|Basic Display|Basic Render') { return 'Generic' }
    if (Test-VirtualDisplayAdapter $Name) { return 'Virtual' }
    if (-not $Vendor) { $Vendor = Get-VendorFromText $Name }
    # Normalize "(TM)", "(R)", "(C)" and extra spaces so names like
    # "Radeon(TM) 780M" and "Intel(R) Arc(TM) Graphics" classify cleanly.
    $n = (($Name.ToUpperInvariant() -replace '\((?:TM|R|C)\)', '') -replace '\s+', ' ').Trim()

    if ($Vendor -eq 'NVIDIA') {
        if ($n -match 'GEFORCE|QUADRO|TITAN|RTX|GTX|\bTESLA\b') { return 'Discrete' }
        return 'Unknown'
    }
    if ($Vendor -eq 'AMD') {
        # Dedicated Radeon names first: RX / Pro / FirePro / VII / R9 / old HD 5xxx+.
        if ($n -match '\bRX\b|\bPRO\b|FIREPRO|\bVII\b|RADEON\s+R[579]\b(?!\s+GRAPHICS)|RADEON\s+HD\s+[5-8]\d{3}') { return 'Discrete' }
        # Integrated Radeon names: Radeon(TM) Graphics, Vega, R5 Graphics,
        # mobile 610M/680M/780M/890M, Strix Halo 8060S, old HD 2xxx-4xxx.
        if ($n -match 'RADEON.*GRAPHICS|VEGA|RADEON\s+R\d\s+GRAPHICS|\bRADEON\s+\d{3,4}[MUS]\b|RADEON\s+HD\s+[2-4]\d{3}') { return 'Integrated' }
        return 'Unknown'
    }
    if ($Vendor -eq 'Intel') {
        # Dedicated Arc A/B/Pro and old DG1/DG2; everything else with
        # Graphics / HD / UHD / Iris is an integrated Intel GPU.
        if ($n -match 'ARC.*\b(A|B)\d{3}\b|ARC.*\bPRO\b|\bDG[12]\b') { return 'Discrete' }
        if ($n -match 'GRAPHICS|IRIS|\bHD\b|\bUHD\b') { return 'Integrated' }
        return 'Unknown'
    }
    return 'Unknown'
}

function Get-VendorAccentRgb {
    param([string]$Vendor)
    switch ($Vendor) {
        'AMD'     { return '255;92;78' }
        'NVIDIA'  { return '118;205;80' }
        'Intel'   { return '72;152;255' }
        'GENERIC' { return '150;158;172' }
        default   { return '185;192;204' }
    }
}

function Get-GpuCacheTargets {
    param([string[]]$Vendors)

    # Only folders that belong to a vendor that is actually present on this PC.
    # Labels are kept short because they are printed inline in the diagnostics
    # and cleaner headers. Paths are checked for existence by the caller.
    $out = New-Object System.Collections.Generic.List[object]
    $wanted = @($Vendors | Where-Object { $_ } | Select-Object -Unique)

    if ($wanted -contains 'AMD') {
        $out.Add(@{ Label = 'AMD DxCache'; Path = (Join-Path $env:LOCALAPPDATA 'AMD\DxCache') })
        $out.Add(@{ Label = 'AMD GLCache'; Path = (Join-Path $env:LOCALAPPDATA 'AMD\GLCache') })
    }
    if ($wanted -contains 'NVIDIA') {
        $out.Add(@{ Label = 'NVIDIA DXCache'; Path = (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache') })
        $out.Add(@{ Label = 'NVIDIA GLCache'; Path = (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache') })
        $out.Add(@{ Label = 'NVIDIA NV_Cache'; Path = (Join-Path $env:LOCALAPPDATA 'NVIDIA Corporation\NV_Cache') })
    }
    if ($wanted -contains 'Intel') {
        $out.Add(@{ Label = 'Intel ShaderCache'; Path = (Join-Path $env:LOCALAPPDATA 'Intel\ShaderCache') })
    }
    return @($out.ToArray())
}

function Get-DisplayRegistrySlots {
    # Enumerates every 0000..0015 slot under the display adapter class key,
    # whatever the vendor is. Read-only.
    $slots = New-Object System.Collections.Generic.List[object]
    $base = $script:RigKitDisplayRegBase
    if (-not (Test-Path -LiteralPath $base)) { return @() }

    foreach ($i in 0..15) {
        $id = "{0:D4}" -f $i
        $path = Join-Path $base $id
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $props = Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        $prov = [string]$props.ProviderName
        $desc = [string]$props.DriverDesc
        if ([string]::IsNullOrWhiteSpace($desc) -and [string]::IsNullOrWhiteSpace($prov)) { continue }

        $vendor = Get-VendorFromText "$prov $desc"
        $slots.Add([pscustomobject]@{
            Slot    = $id
            Path    = $path
            CmdPath = "$($script:RigKitDisplayRegBaseCmd)\$id"
            Vendor  = $vendor
            Desc    = if ($desc) { $desc } else { $prov }
            HasUmd  = [bool](Test-Path -LiteralPath (Join-Path $path 'UMD'))
        })
    }
    return @($slots.ToArray())
}

function Get-RigKitHardware {
    param([string]$VaultDir = '')

    $adapters = @()
    try {
        $adapters = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
            Select-Object Name, DriverVersion, DriverDate, AdapterRAM, Status, VideoProcessor)
    } catch { $adapters = @() }

    # Per-adapter facts (kind + real VRAM). Kept in one list so every other
    # section (primary GPU, scoring, report, JSON) reads the same truth.
    $regGpuMem = @(Get-GpuRegistryMemoryInfo)
    $adapterInfo = @()
    foreach ($a in $adapters) {
        $aName = [string]$a.Name
        $aVendor = Get-VendorFromText $aName
        $vramMB = 0
        if ($a.AdapterRAM) { $vramMB = [math]::Round([double]$a.AdapterRAM / 1MB, 0) }
        foreach ($rg in $regGpuMem) {
            if ($rg.VramMB -le 0 -or -not $rg.Desc) { continue }
            if ($rg.Desc -ieq $aName -or $aName -like "*$($rg.Desc)*" -or $rg.Desc -like "*$aName*") {
                if ($rg.VramMB -gt $vramMB) { $vramMB = $rg.VramMB }
                break
            }
        }
        $aKind = Get-GpuKind -Name $aName -Vendor $aVendor -VramMB ([int]$vramMB)
        $adapterInfo += [pscustomobject]@{
            Name       = $aName
            Vendor     = $aVendor
            Driver     = [string]$a.DriverVersion
            DriverDate = if ($a.DriverDate) { ([datetime]$a.DriverDate).ToString('yyyy-MM-dd') } else { '' }
            VramMB     = [int]$vramMB
            Kind       = $aKind
            Status     = [string]$a.Status
        }
    }

    # Primary adapter selection (order matters):
    #   1. a real hardware GPU from a known vendor (AMD / NVIDIA / Intel)
    #   2. any non-virtual, non-Microsoft-basic adapter
    #   3. whatever is left
    # This keeps virtual display drivers (StarDesk, Parsec, RDP mirrors) from
    # being reported as "the GPU", while still listing them under Adapters.
    $known = @($adapters | Where-Object {
        $_.Name -and (-not (Test-VirtualDisplayAdapter ([string]$_.Name))) -and
        ((Get-VendorFromText ([string]$_.Name)) -in @('AMD','NVIDIA','Intel'))
    })
    $nonVirtual = @($adapters | Where-Object {
        $_.Name -and (-not (Test-VirtualDisplayAdapter ([string]$_.Name))) -and
        ($_.Name -notmatch 'Microsoft Basic|Basic Display|Basic Render')
    })
    $primary = if ($known.Count -gt 0)      { $known[0] }
               elseif ($nonVirtual.Count -gt 0) { $nonVirtual[0] }
               elseif ($adapters.Count -gt 0)   { $adapters[0] }
               else { $null }

    $gpuName   = if ($primary) { [string]$primary.Name } else { 'Unknown GPU' }
    $gpuDriver = if ($primary -and $primary.DriverVersion) { [string]$primary.DriverVersion } else { 'Unknown' }
    $gpuVendor = if ($primary) { Get-VendorFromText $gpuName } else { 'UNKNOWN' }

    $primaryInfo = $null
    if ($primary) {
        $pName = [string]$primary.Name
        foreach ($ai in $adapterInfo) { if ($ai.Name -eq $pName) { $primaryInfo = $ai; break } }
    }
    $gpuKind   = if ($primaryInfo) { [string]$primaryInfo.Kind } else { 'Unknown' }
    $gpuVramMB = if ($primaryInfo) { [int]$primaryInfo.VramMB } else { 0 }

    # Hybrid-graphics laptops often report the iGPU as primary. For scoring the
    # strongest adapter wins: any discrete GPU beats an integrated one.
    $discreteAdapters = @($adapterInfo | Where-Object { $_.Kind -eq 'Discrete' })
    $hasDiscreteGpu = ($discreteAdapters.Count -gt 0)
    $bestGpu = $primaryInfo
    if ($hasDiscreteGpu) {
        $bestGpu = $discreteAdapters | Sort-Object VramMB -Descending | Select-Object -First 1
    }
    $bestGpuName   = if ($bestGpu) { [string]$bestGpu.Name } else { $gpuName }
    $bestGpuKind   = if ($bestGpu) { [string]$bestGpu.Kind } else { 'Unknown' }
    $bestGpuVramMB = if ($bestGpu) { [int]$bestGpu.VramMB } else { 0 }

    $cpuName = 'Unknown CPU'
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu -and $cpu.Name) { $cpuName = ([string]$cpu.Name).Trim() }
    } catch {}

    # System facts used by Low-Spec Mode (vendor-neutral, read-only).
    $ramGB = 0; $osBuild = 0; $isLaptop = $false; $diskType = 'Unknown'; $cpuCores = 0; $cpuThreads = 0
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        if ($cs.TotalPhysicalMemory) { $ramGB = [math]::Round([double]$cs.TotalPhysicalMemory / 1GB, 1) }
        if ($cs.PCSystemType -eq 2) { $isLaptop = $true }
    } catch {}
    try {
        if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) { $isLaptop = $true }
    } catch {}
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($os -and $os.BuildNumber) { $osBuild = [int]$os.BuildNumber }
    } catch {}
    try {
        foreach ($c in @(Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue)) {
            $cpuCores += [int]$c.NumberOfCores
            $cpuThreads += [int]$c.NumberOfLogicalProcessors
        }
    } catch {}
    try {
        $sysLetter = ($env:SystemDrive -replace ':', '')
        $part = Get-Partition -DriveLetter $sysLetter -ErrorAction Stop | Select-Object -First 1
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq $part.DiskNumber } | Select-Object -First 1
        if ($pd) {
            # Check BusType first: an NVMe drive usually reports MediaType = SSD.
            if ([string]$pd.BusType -eq 'NVMe') { $diskType = 'NVMe' }
            elseif ($pd.MediaType -eq 'SSD') { $diskType = 'SSD' }
            elseif ($pd.MediaType -eq 'HDD') { $diskType = 'HDD' }
        }
    } catch {}

    # Low-end / efficiency profile flag (informational only, vendor-neutral).
    $hwMode = 'FULL'
    if ("$cpuName $gpuName" -match 'Athlon|Celeron|Pentium|Atom|\bA4-|\bA6-|\bA8-|\bA10-|Vega 3|HD Graphics|UHD Graphics [56]') {
        $hwMode = 'LOW_END_SAFE'
    }

    $slots = @(Get-DisplayRegistrySlots)

    # Active slot = the registry slot that belongs to the primary GPU.
    $activeSlot = $null
    $wantVendor = $gpuVendor
    if ($primary) {
        foreach ($s in $slots) {
            if ($s.Desc -and ($s.Desc -ieq $gpuName)) { $activeSlot = $s; break }
        }
    }
    if (-not $activeSlot) {
        foreach ($s in $slots) { if ($s.Vendor -eq $wantVendor -and $wantVendor -notin @('UNKNOWN','GENERIC')) { $activeSlot = $s; break } }
    }
    if (-not $activeSlot -and $slots.Count -gt 0) { $activeSlot = $slots[0] }

    # UMD tuning slot = an AMD slot that really carries the \UMD tuning key.
    # This is what the AMD tweak profiles write to; without it, tuning is off.
    $umdSlot = $null
    # Prefer the AMD UMD slot that belongs to the primary GPU (multi-GPU safe),
    # otherwise fall back to the first AMD slot that carries a \UMD key.
    if ($activeSlot -and $activeSlot.Vendor -eq 'AMD' -and $activeSlot.HasUmd) { $umdSlot = $activeSlot }
    if (-not $umdSlot) {
        foreach ($s in $slots) {
            if ($s.Vendor -eq 'AMD' -and $s.HasUmd) { $umdSlot = $s; break }
        }
    }

    $umdBackup = $null
    if ($umdSlot -and $VaultDir) {
        $umdBackup = Join-Path $VaultDir "AMD_Default_UMD_$($umdSlot.Slot).reg"
    }

    $vendors = @()
    foreach ($a in $adapters) { $vendors += (Get-VendorFromText ([string]$a.Name)) }
    foreach ($s in $slots)    { $vendors += $s.Vendor }
    $vendors = @($vendors | Where-Object { $_ -and $_ -notin @('UNKNOWN','GENERIC','OTHER') } | Select-Object -Unique)

    $cacheTargets = @(Get-GpuCacheTargets -Vendors $vendors)

    $caps = [ordered]@{
        'cpu.info'                 = $true
        'ram.info'                 = $true
        'gpu.enumerate'            = ($adapters.Count -gt 0)
        'display.registry.slots'   = ($slots.Count -gt 0)
        'display.registry.backup'  = [bool]($activeSlot -or $umdSlot)
        'gpu.cache.clean'          = ($cacheTargets.Count -gt 0)
        'gpu.tuning.umd'           = [bool]$umdSlot
        'gpu.tuning.nvidia'        = $false
        'gpu.tuning.intel'         = $false
        'lowspec.mode'             = $true
    }

    return [pscustomobject]@{
        Version           = $script:RigKitVersion
        CpuName           = $cpuName
        CpuCores          = $cpuCores
        CpuThreads        = $cpuThreads
        RamGB             = $ramGB
        DiskType          = $diskType
        IsLaptop          = $isLaptop
        OsBuild           = $osBuild
        GpuName           = $gpuName
        GpuDriver         = $gpuDriver
        GpuVendor         = $gpuVendor
        GpuKind           = $gpuKind
        GpuVramMB         = $gpuVramMB
        HasDiscreteGpu    = $hasDiscreteGpu
        BestGpuName       = $bestGpuName
        BestGpuKind       = $bestGpuKind
        BestGpuVramMB     = $bestGpuVramMB
        HwMode            = $hwMode
        Adapters          = $adapterInfo
        Slots             = $slots
        ActiveSlot        = if ($activeSlot) { $activeSlot.Slot } else { $null }
        ActiveSlotCmd     = if ($activeSlot) { $activeSlot.CmdPath } else { $null }
        ActiveSlotVendor  = if ($activeSlot) { $activeSlot.Vendor } else { $null }
        ActiveSlotDesc    = if ($activeSlot) { $activeSlot.Desc } else { $null }
        UmdSlot           = if ($umdSlot) { $umdSlot.Slot } else { $null }
        UmdSlotDesc       = if ($umdSlot) { $umdSlot.Desc } else { $null }
        HasUmd            = [bool]$umdSlot
        UmdBackupPath     = $umdBackup
        RegBase           = $script:RigKitDisplayRegBase
        RegBaseCmd        = $script:RigKitDisplayRegBaseCmd
        CacheTargets      = $cacheTargets
        Capabilities      = $caps
    }
}

function Get-GpuCacheSummaryLine {
    # One-line "DxCache: 12 MB | GLCache: 3 MB" style summary for the headers.
    $hw = $script:RigKitHw
    if (-not $hw -or -not $hw.CacheTargets -or $hw.CacheTargets.Count -eq 0) {
        return 'no vendor shader cache folder found'
    }
    $bits = New-Object System.Collections.Generic.List[string]
    foreach ($t in $hw.CacheTargets) {
        $mb = 0
        if (Test-Path -LiteralPath $t.Path) { $mb = Get-FolderSizeMB -Path $t.Path }
        $bits.Add("$($t.Label): $mb MB")
    }
    return ($bits -join '  |  ')
}

function Get-TuningUnavailableMessage {
    param([string]$HwVendor = '')

    $hw = $script:RigKitHw
    if (-not $HwVendor -and $hw) { $HwVendor = $hw.GpuVendor }
    $gpuTxt = if ($hw) { $hw.GpuName } else { 'this GPU' }

    switch ($HwVendor) {
        'AMD' {
            return "AMD GPU detected ($gpuTxt) but no UMD tuning slot was found. Install/repair the AMD display driver, reboot, then reopen RIGKIT."
        }
        'NVIDIA' {
            return "NVIDIA GPU detected ($gpuTxt). Profiling/tweak profiles are AMD-UMD only in v4.1.0 - NVIDIA read-only info works. Planned: NVIDIA provider (driver profile path)."
        }
        'Intel' {
            return "Intel GPU detected ($gpuTxt). Profiling/tweak profiles are AMD-UMD only in v4.1.0 - Intel read-only info works. Planned: Intel provider."
        }
        'GENERIC' {
            return "No vendor display driver is active ($gpuTxt is the Microsoft Basic Display adapter). Install the GPU driver first."
        }
        default {
            return "GPU ($gpuTxt) is not a tunable vendor adapter yet. Tweak profiles need an AMD UMD slot; read-only diagnostics still work on this machine."
        }
    }
}

function Format-RigKitHardwareReport {
    param($Hw)
    if (-not $Hw) { return 'No hardware data.' }

    $L = New-Object System.Collections.Generic.List[string]
    $L.Add(":: RIGKIT v$($Hw.Version) HARDWARE REPORT ::")
    $L.Add("CPU          : $($Hw.CpuName) [$($Hw.CpuCores) cores / $($Hw.CpuThreads) threads]")
    $L.Add("Primary GPU  : $($Hw.GpuName) [$($Hw.GpuVendor), $($Hw.GpuKind)] | VRAM $($Hw.GpuVramMB) MB | driver $($Hw.GpuDriver)")
    if ($Hw.HasDiscreteGpu -and $Hw.BestGpuName -and $Hw.BestGpuName -ne $Hw.GpuName) {
        $L.Add("Best GPU     : $($Hw.BestGpuName) [Discrete] | VRAM $($Hw.BestGpuVramMB) MB (used for Low-Spec scoring)")
    }
    $L.Add("Memory / OS  : $($Hw.RamGB) GB RAM | system disk $($Hw.DiskType) | Windows build $($Hw.OsBuild) | $(if ($Hw.IsLaptop) { 'Laptop' } else { 'Desktop' })")
    $L.Add("Profile mode : $($Hw.HwMode)")
    $L.Add('')
    $L.Add('Adapters:')
    foreach ($a in @($Hw.Adapters)) {
        $L.Add(("  - [{0,-7}] {1,-10} {2} | driver {3} ({4}) | VRAM {5} MB | {6}" -f $a.Vendor, $a.Kind, $a.Name, $a.Driver, $a.DriverDate, $a.VramMB, $a.Status))
    }
    $L.Add('')
    $L.Add('Display class registry slots:')
    if (@($Hw.Slots).Count -eq 0) { $L.Add('  (none found)') }
    foreach ($s in @($Hw.Slots)) {
        $tag = ''
        if ($Hw.ActiveSlot -eq $s.Slot) { $tag += ' <- primary' }
        if ($Hw.UmdSlot -eq $s.Slot)    { $tag += ' <- UMD tuning slot' }
        $L.Add(("  Slot {0} [{1,-7}] {2} | UMD key: {3}{4}" -f $s.Slot, $s.Vendor, $s.Desc, $s.HasUmd, $tag))
    }
    $L.Add('')
    $L.Add('GPU shader caches for the vendors on this rig:')
    if (@($Hw.CacheTargets).Count -eq 0) { $L.Add('  (none)') }
    foreach ($c in @($Hw.CacheTargets)) {
        $ex = if (Test-Path -LiteralPath $c.Path) { 'present' } else { 'not present' }
        $L.Add(("  - {0,-20} {1} ({2})" -f $c.Label, $c.Path, $ex))
    }
    $L.Add('')
    $L.Add('Capabilities:')
    foreach ($k in $Hw.Capabilities.Keys) {
        $state = if ($Hw.Capabilities[$k]) { 'yes' } else { 'no ' }
        $L.Add("  [$state] $k")
    }
    $L.Add('')
    $L.Add('Paste this report in a GitHub issue when asking for support on new hardware.')
    return ($L -join [Environment]::NewLine)
}

function ConvertTo-RigKitHardwareJson {
    param($Hw)
    if (-not $Hw) { return '{}' }
    $obj = [ordered]@{
        version    = $Hw.Version
        cpu        = $Hw.CpuName
        cpuCores   = $Hw.CpuCores
        cpuThreads = $Hw.CpuThreads
        ramGB      = $Hw.RamGB
        diskType   = $Hw.DiskType
        isLaptop   = $Hw.IsLaptop
        osBuild    = $Hw.OsBuild
        gpu        = [ordered]@{ name = $Hw.GpuName; vendor = $Hw.GpuVendor; driver = $Hw.GpuDriver; kind = $Hw.GpuKind; vramMB = $Hw.GpuVramMB; hasDiscrete = $Hw.HasDiscreteGpu; bestName = $Hw.BestGpuName; bestKind = $Hw.BestGpuKind; bestVramMB = $Hw.BestGpuVramMB }
        mode       = $Hw.HwMode
        adapters   = @($Hw.Adapters)
        slots      = @($Hw.Slots | ForEach-Object { [ordered]@{ slot = $_.Slot; vendor = $_.Vendor; desc = $_.Desc; hasUmd = $_.HasUmd } })
        activeSlot = $Hw.ActiveSlot
        umdSlot    = $Hw.UmdSlot
        cacheTargets = @($Hw.CacheTargets | ForEach-Object { [ordered]@{ label = $_.Label; path = $_.Path; present = (Test-Path -LiteralPath $_.Path) } })
        capabilities = $Hw.Capabilities
    }
    return ($obj | ConvertTo-Json -Depth 6)
}
