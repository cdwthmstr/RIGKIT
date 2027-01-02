# RIGKIT v4.1.0 bootstrap - vendor-neutral modular Windows toolkit
param(
    [switch]$Health,   # Print full health check and exit
    [switch]$NetTest,  # Print network PASS/FAIL card and exit
    [switch]$Export,   # Save redacted health report to Logs\ and exit
    [switch]$History,  # Print last 20 activity log lines and exit
    [switch]$Detect,   # Print hardware detection + capability map and exit
    [switch]$GameScan, # Print read-only Clay Potato game scan and exit
    [switch]$CheckUpdate, # Read-only GitHub latest release check and exit
    [Parameter(Position=0)][string]$ScanPath = '', # Optional path for -GameScan
    [switch]$Json,     # With -Detect, -GameScan, or -CheckUpdate: emit machine-readable JSON
    [switch]$Help      # Show CLI usage
)

$ToolkitRoot = $PSScriptRoot
foreach ($mod in @('Core\Detect.ps1', 'Core\Privacy.ps1', 'Core\Updates.ps1', 'Modules\NetworkHealth.ps1', 'Modules\NetworkTools.ps1', 'Modules\RepairRunner.ps1', 'Modules\DiskAndSystem.ps1', 'Modules\GpuDiag.ps1', 'Modules\SystemHealth.ps1', 'Modules\PrivacyToggles.ps1', 'Modules\ExtraTools.ps1', 'Modules\Debloat\Debloat.ps1', 'Modules\ClayPotato\ClayPotato.ps1', 'Modules\LowSpec\Actions\Power.ps1', 'Modules\LowSpec\Actions\Gaming.ps1', 'Modules\LowSpec\Actions\Visuals.ps1', 'Modules\LowSpec\Actions\Background.ps1', 'Modules\LowSpec\Actions\Storage.ps1', 'Modules\LowSpec\LowSpec.ps1', 'Modules\LowSpec\GpuTweaks.ps1')) {
    $modPath = Join-Path $ToolkitRoot $mod
    if (Test-Path -LiteralPath $modPath) { . $modPath }
}

# ==============================================================================
# RIGKIT v4.1.0 - Universal PC Toolkit Hub (vendor-neutral, provider based)
#   core      : CLI flags, menu engine, logging, config, redaction
#   detect    : Core\Detect.ps1 - vendor detection, registry slots, capabilities
#   providers : AMD UMD tweaks today; NVIDIA / Intel / generic read-only paths
# ==============================================================================

$script:CliMode = [bool]($Health -or $NetTest -or $Export -or $History -or $Detect -or $GameScan -or $CheckUpdate -or $Help)

# Self-elevate to Administrator (CLI flags never elevate)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $script:CliMode) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

# UTF-8 output (CLI flags leave the terminal window untouched)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if (-not $script:CliMode) {
# Window Title & Sizing
$Host.UI.RawUI.WindowTitle = "RIGKIT v4.1.0 [Borderless]"

# Borderless window (no title bar, still resizable by dragging edges, centered,
# NOT fullscreen) via Windows API. Console grid 124 x 42, title bar stripped,
# resize frame kept, centered on the work area.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Win32 {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, out RECT pvParam, uint fWinIni);

    public const int GWL_STYLE = -16;
    public const int WS_CAPTION = 0x00C00000;
    public const int WS_THICKFRAME = 0x00040000;
    public const int SW_SHOWNORMAL = 1;
    public const uint SPI_GETWORKAREA = 0x0030;
    public const uint SWP_FRAMECHANGED = 0x0020;
    public const uint SWP_NOMOVE = 0x0002;
    public const uint SWP_NOSIZE = 0x0001;
    public const uint SWP_NOZORDER = 0x0004;
    public const uint SWP_SHOWWINDOW = 0x0040;
}
"@

try {
    # Prefer our own console window; fall back to foreground (Windows Terminal)
    $hwnd = [Win32]::GetConsoleWindow()
    if ($hwnd -eq [IntPtr]::Zero -or -not [Win32]::IsWindowVisible($hwnd)) {
        $hwnd = [Win32]::GetForegroundWindow()
    }

    # Size the console grid first (classic console window; ignored by Windows Terminal)
    $gridOk = $false
    try {
        $raw = $Host.UI.RawUI
        $buf = $raw.BufferSize
        if ($buf.Width -lt 140) { $buf.Width = 140 }
        if ($buf.Height -lt 60) { $buf.Height = 60 }
        $raw.BufferSize = $buf
        $win = $raw.WindowSize
        $win.Width  = [Math]::Min(124, $raw.MaxWindowSize.Width)
        $win.Height = [Math]::Min(42, $raw.MaxWindowSize.Height)
        $raw.WindowSize = $win
        $gridOk = $true
    } catch {}

    # Remove only the title bar. Keep WS_THICKFRAME so edges and corners still
    # resize the borderless window when display scaling makes the grid cramped.
    $style = [Win32]::GetWindowLong($hwnd, [Win32]::GWL_STYLE)
    $newStyle = $style -band (-bnot [Win32]::WS_CAPTION)
    [Win32]::SetWindowLong($hwnd, [Win32]::GWL_STYLE, $newStyle)
    [Win32]::ShowWindow($hwnd, [Win32]::SW_SHOWNORMAL)

    $work = New-Object 'Win32+RECT'
    [void][Win32]::SystemParametersInfo([Win32]::SPI_GETWORKAREA, 0, [ref]$work, 0)
    $areaW = [Math]::Max(400, $work.Right - $work.Left)
    $areaH = [Math]::Max(300, $work.Bottom - $work.Top)

    if (-not $gridOk) {
        # Windows Terminal / unknown host: use a comfortable window size
        $w = [Math]::Min($areaW - 120, 1220)
        $h = [Math]::Min($areaH - 100, 760)
        $x = $work.Left + [int](($areaW - $w) / 2)
        $y = $work.Top + [int](($areaH - $h) / 2)
        [void][Win32]::SetWindowPos($hwnd, [IntPtr]::Zero, $x, $y, $w, $h,
            [Win32]::SWP_FRAMECHANGED -bor [Win32]::SWP_NOZORDER -bor [Win32]::SWP_SHOWWINDOW)
    } else {
        [void][Win32]::SetWindowPos($hwnd, [IntPtr]::Zero, 0, 0, 0, 0,
            [Win32]::SWP_FRAMECHANGED -bor [Win32]::SWP_NOMOVE -bor [Win32]::SWP_NOSIZE -bor [Win32]::SWP_NOZORDER -bor [Win32]::SWP_SHOWWINDOW)
        $rect = New-Object 'Win32+RECT'
        if ([Win32]::GetWindowRect($hwnd, [ref]$rect)) {
            $w = $rect.Right - $rect.Left
            $h = $rect.Bottom - $rect.Top
            $x = $work.Left + [int](($areaW - $w) / 2)
            $y = $work.Top + [int](($areaH - $h) / 2)
            [void][Win32]::SetWindowPos($hwnd, [IntPtr]::Zero, $x, $y, 0, 0,
                [Win32]::SWP_NOSIZE -bor [Win32]::SWP_NOZORDER)
        }
    }
} catch {
    try { $Host.UI.RawUI.WindowStyle = 'Normal' } catch {}
}
}

# ANSI TrueColor Palette
$e     = [char]27
$rst   = "$e[0m"
$red   = "$e[38;2;255;69;58m"
$yel   = "$e[38;2;255;214;10m"
$cyn   = "$e[38;2;90;200;250m"
$grn   = "$e[38;2;52;199;89m"
$pur   = "$e[38;2;191;90;242m"
$wht   = "$e[38;2;242;244;248m"
$gry   = "$e[38;2;130;138;150m"
$slv   = "$e[38;2;185;192;204m"
$selBg = "$e[48;2;35;65;110m"
$blk   = [char]0x2588

# ==============================================================================
# UI THEME & FINISH SOUND PREFERENCES (saved in Config\RigKit.config.json)
# ==============================================================================
$script:ActiveTheme = 'default'
$script:FinishSoundEnabled = $false

function Set-ToolkitConfigValue {
    param([string]$Name, $Value)
    try {
        $cfgPath = Join-Path $ToolkitRoot 'Config\RigKit.config.json'
        if (Test-Path -LiteralPath $cfgPath) {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        } else {
            $cfg = [pscustomobject]@{ version = '4.1.0'; defaults = [pscustomobject]@{} }
        }
        if (-not $cfg.defaults) { $cfg | Add-Member -NotePropertyName defaults -NotePropertyValue ([pscustomobject]@{}) -Force }
        $cfg.defaults | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
        $cfg | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
        return $true
    } catch { return $false }
}

function Apply-ToolkitTheme {
    param([string]$Name = 'default')
    $palettes = @{
        default = @{ red='255;69;58'; yel='255;214;10'; cyn='90;200;250'; grn='52;199;89'; pur='191;90;242'; wht='242;244;248'; gry='130;138;150'; slv='185;192;204'; selBg='35;65;110' }
        amber   = @{ red='255;110;50'; yel='255;200;80'; cyn='255;180;70'; grn='200;220;90'; pur='255;150;60'; wht='255;236;196'; gry='176;140;92'; slv='236;206;146'; selBg='84;46;12' }
    }
    if (-not $palettes.ContainsKey($Name)) { $Name = 'default' }
    $p = $palettes[$Name]
    $esc = [char]27
    $script:red   = "$esc[38;2;$($p.red)m"
    $script:yel   = "$esc[38;2;$($p.yel)m"
    $script:cyn   = "$esc[38;2;$($p.cyn)m"
    $script:grn   = "$esc[38;2;$($p.grn)m"
    $script:pur   = "$esc[38;2;$($p.pur)m"
    $script:wht   = "$esc[38;2;$($p.wht)m"
    $script:gry   = "$esc[38;2;$($p.gry)m"
    $script:slv   = "$esc[38;2;$($p.slv)m"
    $script:selBg = "$esc[48;2;$($p.selBg)m"
    $script:ActiveTheme = $Name
}

# Load saved UI preferences (safe if config is missing or broken)
try {
    $prefPath = Join-Path $ToolkitRoot 'Config\RigKit.config.json'
    if (Test-Path -LiteralPath $prefPath) {
        $prefCfg = Get-Content -LiteralPath $prefPath -Raw | ConvertFrom-Json
        if ($prefCfg.defaults.uiTheme) { $script:ActiveTheme = [string]$prefCfg.defaults.uiTheme }
        if ($null -ne $prefCfg.defaults.finishSound) { $script:FinishSoundEnabled = [bool]$prefCfg.defaults.finishSound }
    }
} catch {}
Apply-ToolkitTheme -Name $script:ActiveTheme

function Switch-ToolkitTheme {
    $next = if ($script:ActiveTheme -eq 'amber') { 'default' } else { 'amber' }
    Apply-ToolkitTheme -Name $next
    $null = Set-ToolkitConfigValue -Name 'uiTheme' -Value $next
    Write-Log "UI theme switched to $next"
    return "[OK] Theme switched to: $next (saved)"
}

function Switch-FinishSound {
    $script:FinishSoundEnabled = -not $script:FinishSoundEnabled
    $null = Set-ToolkitConfigValue -Name 'finishSound' -Value $script:FinishSoundEnabled
    $state = if ($script:FinishSoundEnabled) { 'ON' } else { 'OFF' }
    Write-Log "Finish sound switched to $state"
    return "[OK] Finish sound: $state (saved)"
}

# Global Paths
$LogDir   = Join-Path $PSScriptRoot "Logs"
$VaultDir = Join-Path $PSScriptRoot "Backups"
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
New-Item -ItemType Directory -Path $VaultDir -Force | Out-Null
$LogFile  = Join-Path $LogDir "rigkit_history.log"

# ==============================================================================
# HARDWARE & STRICT REGISTRY AUTO-DETECT (vendor-neutral)
# Detection lives in Core\Detect.ps1. This block only maps the detected object
# onto the variables the rest of the toolkit (and the menu functions) expect,
# so nothing below has to care whether the GPU is AMD, NVIDIA, Intel or unknown.
# ==============================================================================
$rigkitHw        = Get-RigKitHardware -VaultDir $VaultDir
$script:RigKitHw = $rigkitHw

$gpuName    = $rigkitHw.GpuName
$gpuDrv     = $rigkitHw.GpuDriver
$gpuVendor  = $rigkitHw.GpuVendor
$cpuName    = $rigkitHw.CpuName
$hwMode     = $rigkitHw.HwMode
$vendorTag  = "$e[38;2;$(Get-VendorAccentRgb -Vendor $gpuVendor)m$gpuVendor$rst"

$regBase    = $rigkitHw.RegBase
$regBaseCmd = $rigkitHw.RegBaseCmd
$gpuMatched = [bool]$rigkitHw.HasUmd
$gpuKey     = if ($gpuMatched) { $rigkitHw.UmdSlot } else { 'NONE' }
$slotLabel  = if ($gpuMatched) { "Slot $gpuKey" } elseif ($rigkitHw.ActiveSlot) { "Slot $($rigkitHw.ActiveSlot)" } else { 'no display slot' }
$tuneGpu    = if ($gpuMatched) { $rigkitHw.UmdSlotDesc } else { $gpuName }

if ($gpuMatched) {
    $rootCmd    = "$regBaseCmd\$gpuKey"
    $umdCmd     = "$rootCmd\UMD"
    $umdPs      = "$regBase\$gpuKey\UMD"
    $rootPs     = "$regBase\$gpuKey"
    $defaultBkp = $rigkitHw.UmdBackupPath
    if (-not (Test-Path -LiteralPath $defaultBkp)) {
        reg export "$umdCmd" "$defaultBkp" /y 2>&1 | Out-Null
    }
} else {
    $gpuKey     = 'NONE'
    $rootCmd    = $null
    $umdCmd     = $null
    $umdPs      = $null
    $rootPs     = $null
    $defaultBkp = $null
}

# ==============================================================================
# UTILITY HELPERS & SAFETY GUARDRAILS
# ==============================================================================
function Write-Log {
    param([string]$Message)
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Add-Content -Path $LogFile -Value "[$ts] $Message"
}

# Clean 7-row block font (1-cell strokes) used by all header banners
$script:BlockGlyphs = @{
    'A' = @('.###.','#...#','#...#','#####','#...#','#...#','#...#')
    'B' = @('###.','#..#','#..#','###.','#..#','#..#','###.')
    'C' = @('.###','#...','#...','#...','#...','#...','.###')
    'D' = @('###.','#..#','#..#','#..#','#..#','#..#','###.')
    'E' = @('####','#...','#...','###.','#...','#...','####')
    'F' = @('####','#...','#...','###.','#...','#...','#...')
    'G' = @('.###.','#...#','#....','#.###','#...#','#...#','.###.')
    'H' = @('#..#','#..#','#..#','####','#..#','#..#','#..#')
    'I' = @('###','.#.','.#.','.#.','.#.','.#.','###')
    'J' = @('...#','...#','...#','...#','...#','#..#','.##.')
    'K' = @('#...#','#..#.','#.#..','##...','#.#..','#..#.','#...#')
    'L' = @('#...','#...','#...','#...','#...','#...','####')
    'M' = @('#...#','##.##','#.#.#','#...#','#...#','#...#','#...#')
    'N' = @('#...#','##..#','#.#.#','#.#.#','#..##','#...#','#...#')
    'O' = @('.###.','#...#','#...#','#...#','#...#','#...#','.###.')
    'P' = @('###.','#..#','#..#','###.','#...','#...','#...')
    'Q' = @('.###.','#...#','#...#','#...#','#.#.#','#..#.','.##.#')
    'R' = @('###.','#..#','#..#','###.','#.#.','#..#','#..#')
    'S' = @('.###','#...','#...','.##.','...#','...#','###.')
    'T' = @('#####','..#..','..#..','..#..','..#..','..#..','..#..')
    'U' = @('#..#','#..#','#..#','#..#','#..#','#..#','.##.')
    'V' = @('#...#','#...#','#...#','#...#','.#.#.','.#.#.','..#..')
    'W' = @('#...#','#...#','#...#','#.#.#','#.#.#','#.#.#','.#.#.')
    'X' = @('#...#','#...#','.#.#.','..#..','.#.#.','#...#','#...#')
    'Y' = @('#...#','#...#','.#.#.','..#..','..#..','..#..','..#..')
    'Z' = @('####','...#','..#.','.#..','#...','#...','####')
    '0' = @('.###.','#...#','#..##','#.#.#','##..#','#...#','.###.')
    '1' = @('.#.','##.','.#.','.#.','.#.','.#.','###')
    '2' = @('.###.','#...#','....#','...#.','..#..','.#...','#####')
    '3' = @('####.','....#','....#','.###.','....#','....#','####.')
    '4' = @('...#.','..##.','.#.#.','#..#.','#####','...#.','...#.')
    '5' = @('#####','#....','#....','####.','....#','#...#','.###.')
    '6' = @('.###.','#....','#....','####.','#...#','#...#','.###.')
    '7' = @('#####','....#','...#.','..#..','..#..','..#..','..#..')
    '8' = @('.###.','#...#','#...#','.###.','#...#','#...#','.###.')
    '9' = @('.###.','#...#','#...#','.####','....#','....#','.###.')
    '-' = @('...','...','...','###','...','...','...')
    ' ' = @('..','..','..','..','..','..','..')
    '?' = @('.##.','#..#','...#','..#.','.#..','....','.#..')
}
$script:MenuCursor = @{}
$script:NetDash = $null

function Get-BlockArt {
    param([string]$Text)
    $rows = @('', '', '', '', '', '', '')
    foreach ($ch in $Text.ToUpperInvariant().ToCharArray()) {
        $key = "$ch"
        $glyph = if ($script:BlockGlyphs.ContainsKey($key)) { $script:BlockGlyphs[$key] } else { $script:BlockGlyphs['?'] }
        for ($r = 0; $r -lt 7; $r++) {
            $rows[$r] += $glyph[$r].Replace('.', ' ') + ' '
        }
    }
    return $rows
}

function Clear-PendingKeys {
    try { $Host.UI.RawUI.FlushInputBuffer() } catch {}
    try { while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) } } catch {}
}

function Show-BlockBanner {
    param(
        [string[]]$Left,
        [string[]]$Right,
        [string[]]$LeftColors,
        [string[]]$RightColors
    )
    $leftW = ($Left | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum
    Write-Host ''
    for ($r = 0; $r -lt $Left.Count; $r++) {
        $l = $Left[$r].Replace('#', "$blk")
        if ($Right -and $r -lt $Right.Count) {
            $l  = $l.PadRight($leftW)
            $rt = $Right[$r].Replace('#', "$blk").TrimEnd()
            $rc = if ($RightColors -and $r -lt $RightColors.Count -and $RightColors[$r]) { "$e[38;2;$($RightColors[$r])m" } else { '' }
            Write-Host ("  $e[38;2;$($LeftColors[$r])m$l$rst    $rc$rt$rst")
        } else {
            Write-Host ("  $e[38;2;$($LeftColors[$r])m$($l.TrimEnd())$rst")
        }
    }
    Write-Host ''
}

function Show-DebloatBanner {
    $lc = @('255;140;120','252;120;110','248;100;104','240;82;96','220;65;90','196;50;80','170;38;70')
    $rc = @('150;255;200','125;248;180','100;240;160','72;227;138','52;215;120','32;185;90','18;150;68')
    Show-BlockBanner -Left (Get-BlockArt 'DEBLOAT') -Right (Get-BlockArt 'APPS') -LeftColors $lc -RightColors $rc
}

function Show-HubBanner {
    # Brand banner is vendor-neutral: RIG (steel) + KIT (blue).
    # The installed GPU vendor is a tinted badge on the header line instead.
    $lc = @('242;244;248','214;222;235','184;196;214','152;168;192','124;142;170','98;116;146','76;92;120')
    $rc = @('120;225;255','95;210;255','70;192;255','45;172;255','25;152;250','10;128;240','0;100;220')
    Show-BlockBanner -Left (Get-BlockArt 'RIG') -Right (Get-BlockArt 'KIT') -LeftColors $lc -RightColors $rc
}

function Show-DiagBanner {
    $lc = @('120;225;255','95;210;255','70;192;255','45;172;255','25;152;250','10;128;240','0;100;220')
    $rc = @('120;255;170','95;242;152','72;228;135','52;212;118','38;193;100','26;172;82','16;148;66')
    Show-BlockBanner -Left (Get-BlockArt 'PC') -Right (Get-BlockArt 'DIAG') -LeftColors $lc -RightColors $rc
}

function Show-GpuTweaksBanner {
    $lc = @('255;178;96','255;162;78','248;144;60','238;124;42','220;104;28','198;86;18','176;72;12')
    $rc = @('255;245;130','255;235;100','255;222;70','255;208;35','245;185;10','228;160;0','210;135;0')
    Show-BlockBanner -Left (Get-BlockArt 'GPU') -Right (Get-BlockArt 'TWEAKS') -LeftColors $lc -RightColors $rc
}

function Show-LowSpecBanner {
    $lc = @('120;225;255','95;210;255','70;192;255','45;172;255','25;152;250','10;128;240','0;100;220')
    $rc = @('120;255;170','95;242;152','72;228;135','52;212;118','38;193;100','26;172;82','16;148;66')
    Show-BlockBanner -Left (Get-BlockArt 'LOW') -Right (Get-BlockArt 'SPEC') -LeftColors $lc -RightColors $rc
}

function Show-CleanerBanner {
    $lc = @('150;255;200','125;248;180','100;240;160','72;227;138','52;215;120','32;185;90','18;150;68')
    Show-BlockBanner -Left (Get-BlockArt 'CLEANER') -LeftColors $lc
}

function Show-VaultBanner {
    $lc = @('255;245;130','255;235;100','255;222;70','255;208;35','245;185;10','228;160;0','210;135;0')
    Show-BlockBanner -Left (Get-BlockArt 'VAULT') -LeftColors $lc
}

function Get-NetBannerSnapshot {
    $now = Get-Date
    if ($script:NetDash -and (($now - $script:NetDash.At).TotalSeconds -lt 10)) { return $script:NetDash }
    $d = @{
        Net = 'Offline'; NetColor = $red
        Ping = 'timeout'; PingColor = $red
        Dns = 'n/a'; DnsColor = $gry
        Proxy = 'n/a'; ProxyColor = $gry
        Speed = 'n/a'; SpeedColor = $gry
        At = $now
    }
    try {
        $adapter = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.Virtual -eq $false } | Select-Object -First 1
        if (-not $adapter) { $adapter = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1 }
        if ($adapter) {
            $nm = [string]$adapter.Name
            if ($nm.Length -gt 14) { $nm = $nm.Substring(0, 12) + '..' }
            $d.Net = "Online - $nm"
            $d.NetColor = $grn
            $ls = [string]$adapter.LinkSpeed
            if ($ls -match '([\d\.]+)\s*Tbps') {
                $d.Speed = "$($Matches[1]) Tbps"; $d.SpeedColor = $grn
            } elseif ($ls -match '([\d\.]+)\s*Gbps') {
                $d.Speed = "$($Matches[1]) Gbps"; $d.SpeedColor = $grn
            } elseif ($ls -match '([\d\.]+)\s*Mbps') {
                $mb = [double]$Matches[1]
                $d.Speed = "$mb Mbps"
                $d.SpeedColor = if ($mb -ge 300) { $grn } elseif ($mb -ge 100) { $yel } else { $red }
            }
            $dns = (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses | Where-Object { $_ } | Select-Object -First 1
            if ($dns) {
                $d.Dns = [string]$dns
                $d.DnsColor = if ($dns -in @('1.1.1.1','1.0.0.1','8.8.8.8','8.8.4.4')) { $grn } else { $cyn }
            } else {
                $d.Dns = 'DHCP auto'
                $d.DnsColor = $cyn
            }
        }
    } catch {}
    try {
        $png = New-Object System.Net.NetworkInformation.Ping
        $rep = $png.Send('1.1.1.1', 800)
        if ($rep.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
            $ms = [int]$rep.RoundtripTime
            $d.Ping = "$ms ms"
            $d.PingColor = if ($ms -le 35) { $grn } elseif ($ms -le 80) { $yel } else { $red }
        } else {
            $d.Ping = 'timeout'
            $d.PingColor = $red
        }
        $png.Dispose()
    } catch { $d.Ping = 'n/a'; $d.PingColor = $gry }
    try {
        $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        if ($ie.ProxyEnable -eq 1 -and $ie.ProxyServer) {
            $d.Proxy = "On $($ie.ProxyServer)"; $d.ProxyColor = $yel
        } elseif ($ie.AutoConfigURL) {
            $d.Proxy = 'PAC script'; $d.ProxyColor = $yel
        } else {
            $d.Proxy = 'Off'; $d.ProxyColor = $grn
        }
    } catch { $d.Proxy = 'n/a'; $d.ProxyColor = $gry }
    if ($d.Proxy.Length -gt 22) { $d.Proxy = $d.Proxy.Substring(0, 20) + '..' }
    $script:NetDash = $d
    return $d
}

function Show-NetBanner {
    $lc = @('225;155;255','212;135;252','200;118;250','185;95;240','165;75;232','140;52;212','115;35;190')
    $d = Get-NetBannerSnapshot
    $rt = @(
        ("$e[38;2;$($lc[0])mNETWORK $rst $($d.NetColor)$($d.Net)$rst"),
        ("$e[38;2;$($lc[1])mPING    $rst $($d.PingColor)$($d.Ping)$rst"),
        ("$e[38;2;$($lc[2])mDNS     $rst $($d.DnsColor)$($d.Dns)$rst"),
        ("$e[38;2;$($lc[3])mPROXY   $rst $($d.ProxyColor)$($d.Proxy)$rst"),
        ("$e[38;2;$($lc[4])mSPEED   $rst $($d.SpeedColor)$($d.Speed)$rst"),
        ("${gry}SNAP    ${rst} ${gry}$($d.At.ToString('HH:mm:ss'))$rst"),
        ''
    )
    Show-BlockBanner -Left (Get-BlockArt 'NETWORK') -Right $rt -LeftColors $lc
}

function Show-ToolsBanner {
    $lc = @('120;225;255','95;210;255','70;192;255','45;172;255','25;152;250','10;128;240','0;100;220')
    $rc = @('120;255;170','95;242;152','72;228;135','52;212;118','38;193;100','26;172;82','16;148;66')
    Show-BlockBanner -Left (Get-BlockArt 'HEALTH') -Right (Get-BlockArt 'TOOLS') -LeftColors $lc -RightColors $rc
}

# Reusable Arrow-Key Interactive Menu Engine
function Read-MenuKey {
    $k = [Console]::ReadKey($true)
    if ($k.Key -eq 'UpArrow') { return 'UP' }
    if ($k.Key -eq 'DownArrow') { return 'DOWN' }
    if ($k.Key -eq 'Enter') { return 'ENTER' }
    if ($k.Key -eq 'Escape') {
        # Terminals that send VT arrow sequences (ESC [ A/B/C/D) must not trigger Back
        if ([Console]::KeyAvailable) {
            $n1 = [Console]::ReadKey($true)
            $c1 = [string]$n1.KeyChar
            if ($c1 -eq '[' -or $c1 -eq 'O') {
                if ([Console]::KeyAvailable) {
                    $n2 = [Console]::ReadKey($true)
                    switch (([string]$n2.KeyChar).ToUpperInvariant()) {
                        'A' { return 'UP' }
                        'B' { return 'DOWN' }
                        'C' { return 'RIGHT' }
                        'D' { return 'LEFT' }
                        'H' { return 'HOME' }
                        'F' { return 'END' }
                    }
                }
            }
        }
        return 'BACK'
    }
    $ch = ([string]$k.KeyChar).ToUpperInvariant()
    if ($ch -and $ch -ne [string][char]0) { return "CHAR:$ch" }
    return ''
}

function Invoke-ArrowMenu {
    param(
        [array]$Items,
        [scriptblock]$DrawHeader,
        [string]$MenuKey = ''
    )
    $view = @($Items)
    $idx = 0
    if ($MenuKey -and $script:MenuCursor.ContainsKey($MenuKey)) {
        $saved = [int]$script:MenuCursor[$MenuKey]
        if ($saved -ge 0 -and $saved -lt $view.Count) { $idx = $saved }
    }
    $origCursor = [Console]::CursorVisible
    try { [Console]::CursorVisible = $false } catch {}
    Clear-PendingKeys

    try {
        while ($true) {
            Clear-Host
            & $DrawHeader
            Write-Host "  ${gry}Use Up/Down Arrows + Enter  |  Hotkeys work too  |  / = Search  |  Esc = Back$rst"
            Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

            for ($i = 0; $i -lt $view.Count; $i++) {
                $it = $view[$i]
                $keyTag = "[$($it.Key)]"
                if ($i -eq $idx) {
                    Write-Host ("  $selBg$wht{0,-41}$rst  $cyn$($it.Desc)$rst" -f " > $keyTag $($it.Label)")
                } else {
                    Write-Host ("     $($it.Color)$keyTag$rst $wht{0,-34}$rst  $gry$($it.Desc)$rst" -f $it.Label)
                }
            }

            Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
            if ($view.Count -gt 0) {
                Write-Host "  ${slv}Selected:${rst} $yel$($view[$idx].Label)$rst"
            } else {
                Write-Host "  ${slv}Selected:${rst} ${gry}No match. Press / to search again.$rst"
            }

            $key = Read-MenuKey
            if ($key -eq 'UP') {
                if ($view.Count -gt 0) { $idx = ($idx - 1 + $view.Count) % $view.Count }
            } elseif ($key -eq 'DOWN') {
                if ($view.Count -gt 0) { $idx = ($idx + 1) % $view.Count }
            } elseif ($key -eq 'ENTER') {
                if ($view.Count -gt 0) {
                    $picked = $view[$idx]
                    if ($MenuKey) {
                        $origIdx = [array]::IndexOf($Items, $picked)
                        if ($origIdx -ge 0) { $script:MenuCursor[$MenuKey] = $origIdx }
                    }
                    return $picked.Key
                }
            } elseif ($key -eq 'BACK') {
                return 'BACK'
            } elseif ($key -eq 'CHAR:/') {
                $filter = (Read-Host "  Search menu (blank = show all)").Trim()
                if ($filter -eq '') {
                    $view = @($Items)
                } else {
                    $view = @($Items | Where-Object { $_.Label -match [regex]::Escape($filter) -or $_.Desc -match [regex]::Escape($filter) -or $_.Key -eq $filter.ToUpperInvariant() })
                }
                $idx = 0
            } elseif ($key.StartsWith('CHAR:')) {
                $ch = $key.Substring(5)
                foreach ($it in $view) {
                    if ($it.Key.ToUpperInvariant() -eq $ch) {
                        if ($MenuKey) {
                            $origIdx = [array]::IndexOf($Items, $it)
                            if ($origIdx -ge 0) { $script:MenuCursor[$MenuKey] = $origIdx }
                        }
                        return $it.Key
                    }
                }
            }
        }
    } finally {
        try { [Console]::CursorVisible = $origCursor } catch {}
    }
}

function Get-ProgressBar {
    param([double]$Percent, [int]$Width = 20)
    $filled = [Math]::Round(($Percent / 100) * $Width)
    $filled = [Math]::Max(0, [Math]::Min($Width, $filled))
    $empty = $Width - $filled
    $barColor = if ($Percent -ge 85) { $red } elseif ($Percent -ge 65) { $yel } else { $grn }
    $bar = ($blk.ToString() * $filled) + ("-" * $empty)
    return "$barColor[$bar]$rst"
}

function Show-StorageDrives {
    $drives = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3"
    foreach ($d in $drives) {
        $tot = [Math]::Round($d.Size / 1GB, 1)
        $fre = [Math]::Round($d.FreeSpace / 1GB, 1)
        $usd = [Math]::Round($tot - $fre, 1)
        $pct = if ($tot -gt 0) { [Math]::Round(($usd / $tot) * 100, 1) } else { 0 }
        $lbl = if ($d.VolumeName) { $d.VolumeName } else { "Local Disk" }
        Write-Host ("  {0,-14} {1} {2} {3}" -f "$($d.DeviceID) ($lbl):", "$wht$fre GB free / $tot GB$rst", (Get-ProgressBar -Percent $pct -Width 14), "$gry($pct%)$rst")
    }
}

function Test-SafeCleanPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $allowedPrefixes = @($env:TEMP, $env:LOCALAPPDATA, $env:SystemRoot) | Where-Object { $_ }
    $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 3) { return $false }
    foreach ($prefix in $allowedPrefixes) {
        $pFull = [System.IO.Path]::GetFullPath($prefix).TrimEnd('\')
        if ($full.StartsWith($pFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Get-FolderSizeMB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $bytes = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if (-not $bytes) { return 0 }
    return [Math]::Round($bytes / 1MB, 1)
}

function Get-RecycleBinSizeMB {
    try {
        $shell = New-Object -ComObject Shell.Application
        $bin = $shell.NameSpace(0xA)
        $totalBytes = 0
        foreach ($item in $bin.Items()) {
            $totalBytes += [int64]$item.Size
        }
        return [Math]::Round($totalBytes / 1MB, 1)
    } catch {
        return 0
    }
}

function Clear-FolderSafe {
    param([string]$Path, [string]$Label)
    if (-not (Test-SafeCleanPath -Path $Path)) {
        Write-Host ("  {0,-32} {1}" -f $Label, "${red}BLOCKED (Unsafe path)$rst")
        Write-Log "SAFETY BLOCK: Refused to clean unsafe path: $Path"
        return 0
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Host ("  {0,-32} {1}" -f $Label, "${gry}Not found / skipped$rst")
        return 0
    }
    $before = Get-FolderSizeMB -Path $Path
    Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    $after = Get-FolderSizeMB -Path $Path
    $freed = [Math]::Max(0, [Math]::Round($before - $after, 1))
    $status = if ($freed -gt 0) { "${grn}Freed $freed MB$rst" } else { "${gry}Already clean / in use$rst" }
    Write-Host ("  {0,-32} {1} ${gry}(Left: $after MB)$rst" -f $Label, $status)
    return $freed
}

function Invoke-RegSafe {
    param([string[]]$RegArgs, [string]$Desc)
    $out = & reg.exe @RegArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Log "REG FAILED ($LASTEXITCODE): $Desc -> $out"
        return $false
    }
    return $true
}

# ==============================================================================
# DOWNLOADS FOLDER AUTO-ORGANIZER
# ==============================================================================
function Invoke-DownloadsOrganizer {
    Clear-Host
    Show-CleanerBanner
    $dlPath = Join-Path $env:USERPROFILE "Downloads"
    Write-Host "  ${cyn}:: DOWNLOADS FOLDER AUTO-ORGANIZER ::$rst"
    Write-Host "  ${gry}Target: $dlPath$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

    if (-not (Test-Path -LiteralPath $dlPath)) {
        Write-Host "  ${red}[ERROR]$rst Downloads folder not found."
        Read-Host "  Press Enter to continue"
        return
    }

    $categories = @{
        'Images'     = @('.jpg','.jpeg','.png','.gif','.webp','.bmp','.svg','.ico')
        'Videos'     = @('.mp4','.mkv','.avi','.mov','.wmv','.webm')
        'Audio'      = @('.mp3','.wav','.flac','.m4a','.ogg')
        'Documents'  = @('.pdf','.doc','.docx','.xls','.xlsx','.ppt','.pptx','.txt','.csv','.md')
        'Archives'   = @('.zip','.rar','.7z','.tar','.gz','.iso')
        'Installers' = @('.exe','.msi','.bat','.cmd','.ps1','.apk')
    }

    $files = Get-ChildItem -LiteralPath $dlPath -File -ErrorAction SilentlyContinue
    if (-not $files -or $files.Count -eq 0) {
        Write-Host "  ${grn}[CLEAN]$rst No loose files to organize in Downloads."
        Read-Host "  Press Enter to continue"
        return
    }

    Write-Host "  ${wht}Found $($files.Count) loose file(s) in Downloads.$rst"
    Write-Host "  ${gry}Files will be sorted into: Images, Videos, Audio, Documents, Archives, Installers, Others$rst"
    Write-Host ''
    $confirm = (Read-Host "  Organize these files now? [Y/N]").Trim().ToUpper()
    if ($confirm -ne 'Y') {
        Write-Host "  ${gry}Cancelled. Nothing was moved.$rst"
        Start-Sleep -Seconds 1
        return
    }

    $movedCount = 0
    $summary = @{}
    foreach ($f in $files) {
        $ext = $f.Extension.ToLower()
        $destCat = 'Others'
        foreach ($cat in $categories.Keys) {
            if ($categories[$cat] -contains $ext) {
                $destCat = $cat
                break
            }
        }
        $destDir = Join-Path $dlPath $destCat
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        $destFile = Join-Path $destDir $f.Name

        if (Test-Path -LiteralPath $destFile) {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
            $ts = Get-Date -Format "yyyyMMdd_HHmmss"
            $destFile = Join-Path $destDir "${base}_$ts$ext"
        }

        try {
            Move-Item -LiteralPath $f.FullName -Destination $destFile -ErrorAction Stop
            $movedCount++
            $summary[$destCat] = ($summary[$destCat] + 1)
        } catch {
            Write-Host "  ${yel}[SKIP]$rst Could not move $($f.Name) (in use)."
        }
    }

    Write-Host ''
    foreach ($k in $summary.Keys | Sort-Object) {
        Write-Host ("  {0,-14} -> {1} file(s)" -f $k, "${grn}$($summary[$k])$rst")
    }
    Write-Log "Downloads Organizer moved $movedCount file(s)."
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Host "  ${grn}[DONE]$rst Organized ${yel}$movedCount$rst file(s) inside Downloads."
    Read-Host "  Press Enter to continue"
}

# ==============================================================================
# DRIVER & REGISTRY SANITY CHECK
# ==============================================================================
function Test-RegFileValid {
    param([string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath)) { return @{ Ok = $false; Reason = "File not found" } }
    $item = Get-Item -LiteralPath $FilePath
    if ($item.Length -lt 60) { return @{ Ok = $false; Reason = "File too small / empty ($($item.Length) bytes)" } }
    $head = Get-Content -LiteralPath $FilePath -TotalCount 3 -ErrorAction SilentlyContinue | Out-String
    if ($head -notmatch 'Windows Registry Editor Version|REGEDIT4') {
        return @{ Ok = $false; Reason = "Missing valid .reg header" }
    }
    return @{ Ok = $true; Reason = "Valid ($($item.Length) bytes)" }
}

function Invoke-RegistrySanityCheck {
    Clear-Host
    Show-VaultBanner
    Write-Host "  ${cyn}:: DRIVER & REGISTRY SANITY CHECK ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

    $displaySlots = @($rigkitHw.Slots)

    Write-Host "  ${slv}[1] Display Registry Slots Found (every vendor):$rst"
    if ($displaySlots.Count -eq 0) {
        Write-Host "      ${red}[ERROR]$rst No display class registry slots detected."
    } else {
        foreach ($s in $displaySlots) {
            $st  = if ($s.HasUmd) { "${grn}UMD OK$rst" } else { "${gry}no UMD key$rst" }
            $act = if ($gpuMatched -and $s.Slot -eq $gpuKey) { "${cyn}<- ACTIVE TUNING SLOT$rst" }
                   elseif ($rigkitHw.ActiveSlot -eq $s.Slot) { "${cyn}<- PRIMARY GPU$rst" }
                   else { "" }
            Write-Host ("      Slot {0} [{1,-6}] {2,-30} {3} {4}" -f $s.Slot, $s.Vendor, "$($s.Desc)", $st, $act)
        }
        if (@($displaySlots | Where-Object { $_.Vendor -eq 'AMD' }).Count -gt 1) {
            Write-Host "      ${yel}[NOTE]$rst Multiple AMD slots detected. Confirm Slot $gpuKey is your active driver."
        }
        if (-not $gpuMatched) {
            Write-Host "      ${gry}[INFO]$rst No AMD UMD tuning slot on this rig ($gpuVendor GPU) - profiles are read-only here.$rst"
        }
    }

    Write-Host ''
    Write-Host "  ${slv}[2] Backup Vault Integrity Check:$rst"
    $backups = Get-ChildItem -Path $VaultDir -Filter "*.reg" | Sort-Object LastWriteTime -Descending
    if ($backups.Count -eq 0) {
        Write-Host "      ${yel}[WARN]$rst No .reg backups found in $VaultDir."
    } else {
        foreach ($b in $backups) {
            $chk = Test-RegFileValid -FilePath $b.FullName
            $badge = if ($chk.Ok) { "${grn}[VALID]$rst" } else { "${red}[CORRUPT]$rst" }
            Write-Host ("      {0} {1,-36} {2}" -f $badge, $b.Name, "${gry}$($chk.Reason)$rst")
        }
    }

    Write-Host ''
    Write-Host "  ${slv}[3] Active Tuning Slot Key Health:$rst"
    if ($gpuMatched) {
        $lodVal = (Get-ItemProperty -Path $umdPs -Name LodAdj -ErrorAction SilentlyContinue).LodAdj
        if ($null -eq $lodVal -or "$lodVal" -eq "") {
            Write-Host "      ${grn}[OK]$rst UMD\LodAdj is absent (clean stock default)."
        } elseif ("$lodVal" -match '^[0-6]$') {
            Write-Host "      ${grn}[OK]$rst UMD\LodAdj = $lodVal (valid level)."
        } else {
            Write-Host "      ${yel}[WARN]$rst Unexpected UMD\LodAdj value: '$lodVal'."
        }
    } else {
        Write-Host "      ${gry}[SKIP]$rst No AMD UMD tuning keys on this machine ($gpuVendor GPU).$rst"
    }

    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Log "Ran Driver & Registry Sanity Check (Slots found: $($displaySlots.Count), Backups: $($backups.Count))"
    Read-Host "  Press Enter to return"
}

# ==============================================================================
# MODULE 1: SYSTEM & DIAGNOSTICS (+ 1s ANTI-FLICKER LIVE MONITOR)
# ==============================================================================
function Start-LiveMonitor {
    Clear-Host
    Show-DiagBanner
    Write-Host "  ${cyn}:: 1s LIVE MONITOR (ANTI-FLICKER) ::$rst   ${gry}Press any key to stop...$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

    $ramSpd = (Get-CimInstance Win32_PhysicalMemory | Select-Object -First 1 -ExpandProperty ConfiguredClockSpeed)
    $staticTop = [Console]::CursorTop
    Start-Sleep -Milliseconds 250
    Clear-PendingKeys

    while ($true) {
        if ([Console]::KeyAvailable) {
            $null = [Console]::ReadKey($true)
            return
        }

        $os = Get-CimInstance Win32_OperatingSystem
        $cpuLoad = [int](Get-CimInstance Win32_Processor | Select-Object -First 1 -ExpandProperty LoadPercentage)
        $totRam = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $freRam = [Math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $usdRam = [Math]::Round($totRam - $freRam, 1)
        $ramPct = [Math]::Round(($usdRam / $totRam) * 100, 1)
        $uptime = (Get-Date) - $os.LastBootUpTime
        $upStr  = "{0}d {1}h {2}m {3}s" -f $uptime.Days, $uptime.Hours, $uptime.Minutes, $uptime.Seconds
        $timeNow = (Get-Date).ToString("HH:mm:ss")

        try { [Console]::SetCursorPosition(0, $staticTop) } catch {}
        Write-Host ("  {0,-12} {1} {2}        " -f "Time:", "$wht$timeNow$rst", "${gry}(1s refresh)$rst")
        Write-Host ("  {0,-12} {1} {2}        " -f "CPU Load:", (Get-ProgressBar -Percent $cpuLoad -Width 20), "$wht$cpuLoad%$rst")
        Write-Host ("  {0,-12} {1} {2}        " -f "RAM Used:", (Get-ProgressBar -Percent $ramPct -Width 20), "$wht$usdRam / $totRam GB ($ramPct%) @ $ramSpd MHz$rst")
        Write-Host ("  {0,-12} {1}        " -f "Uptime:", "$wht$upStr$rst")
        Write-Host ''
        Write-Host "  ${gry}GPU: $gpuName ($gpuVendor, $slotLabel)   //   Press any key to return to Diagnostics...$rst          "

        Start-Sleep -Milliseconds 1000
    }
}

function Show-DiagnosticsMenu {
    while ($true) {
        $os = Get-CimInstance Win32_OperatingSystem
        $cpuLoad = [int](Get-CimInstance Win32_Processor | Select-Object -First 1 -ExpandProperty LoadPercentage)
        $totRam = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $freRam = [Math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $usdRam = [Math]::Round($totRam - $freRam, 1)
        $ramPct = [Math]::Round(($usdRam / $totRam) * 100, 1)
        $ramSpd = (Get-CimInstance Win32_PhysicalMemory | Select-Object -First 1 -ExpandProperty ConfiguredClockSpeed)
        $uptime = (Get-Date) - $os.LastBootUpTime
        $upStr  = "{0}d {1}h {2}m" -f $uptime.Days, $uptime.Hours, $uptime.Minutes
        $pwr    = (powercfg /getactivescheme) -replace '.*\((.*)\).*', '$1'

        $lodVal = $null
        if ($gpuMatched) {
            $lodVal  = (Get-ItemProperty -Path $umdPs -Name LodAdj -ErrorAction SilentlyContinue).LodAdj
            $lodStr  = if ($null -ne $lodVal -and "$lodVal" -ne "") { "${yel}ACTIVE (LodAdj = $lodVal)$rst" } else { "${grn}STOCK DEFAULT$rst" }
            $ulpsVal = (Get-ItemProperty -Path $rootPs -Name EnableUlps -ErrorAction SilentlyContinue).EnableUlps
            $ulpsStr = if ($null -ne $ulpsVal) { if ($ulpsVal -eq 0) { "Disabled (0)" } else { "Enabled ($ulpsVal)" } } else { "Default" }
        } elseif ($gpuVendor -eq 'AMD') {
            $lodStr  = "${red}NO AMD UMD SLOT FOUND$rst"
            $ulpsStr = "N/A"
        } else {
            $lodStr  = "${gry}N/A - UMD tuning is AMD-only$rst"
            $ulpsStr = "${gry}N/A$rst"
        }

        $cacheLine = Get-GpuCacheSummaryLine
        $tmpMB     = Get-FolderSizeMB -Path "$env:TEMP"

        $header = {
            Show-DiagBanner
            Write-Host "  ${cyn}:: SYSTEM HEALTH & SNAPSHOT ::$rst"
            Write-Host ("  {0,-12} {1}" -f "CPU:", "$wht$cpuName$rst $gry(Load: $cpuLoad%)$rst")
            Write-Host ("  {0,-12} {1} {2} {3}" -f "RAM:", "$wht$usdRam / $totRam GB$rst", (Get-ProgressBar -Percent $ramPct), "$gry($ramSpd MHz)$rst")
            Write-Host ("  {0,-12} {1}   {2} {3}" -f "Uptime:", "$wht$upStr$rst", "${slv}Power Plan:$rst", "$grn$pwr$rst")
            Write-Host ("  {0,-12} {1} {2} {3}" -f "GPU:", "$wht$gpuName$rst", $vendorTag, "$gry[$slotLabel | Driver $gpuDrv]$rst")
            Write-Host ("  {0,-12} {1}   {2} {3}" -f "LOD / ULPS:", $lodStr, "${slv}ULPS:$rst", "$wht$ulpsStr$rst")
            Write-Host ("  {0,-12} {1}" -f "Cache:", "${wht}$cacheLine  |  Temp: $tmpMB MB$rst")
            Write-Host ''
            Show-StorageDrives
            Write-Host ''
        }

        $items = @(
            @{ Key = 'M'; Label = '1s Live Monitor';       Color = $grn; Desc = 'Real-time anti-flicker CPU/RAM/Uptime view' },
            @{ Key = 'I'; Label = 'Full System Info';       Color = $cyn; Desc = 'OS build, board, BIOS, Secure Boot' },
            @{ Key = 'P'; Label = 'Top Processes';          Color = $yel; Desc = 'Highest CPU consumers right now' },
            @{ Key = 'U'; Label = 'Uptime & RAM Snapshot'; Color = $cyn; Desc = '[SAFE] Boot time, memory, top processes' },
            @{ Key = 'G'; Label = 'GPU & Driver Diagnostics'; Color = $pur; Desc = '[SAFE] Adapters, driver slots & vendor keys' },
            @{ Key = 'R'; Label = 'Refresh Snapshot';      Color = $cyn; Desc = 'Re-scan hardware, drives & cache sizes' },
            @{ Key = 'E'; Label = 'Export Report (.txt)';  Color = $yel; Desc = 'Save snapshot to .\Logs folder' },
            @{ Key = 'B'; Label = 'Back to Hub';           Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'diag'
        if ($opt -eq 'B' -or $opt -eq 'BACK') { return }
        if ($opt -eq 'M') { Start-LiveMonitor }
        if ($opt -eq 'U') { $script:LastToolkitOutput = Show-SystemUptimeSummary; Read-Host "  Press Enter to continue" }
        if ($opt -eq 'G') { $script:LastToolkitOutput = Show-GpuDiagnostics; Read-Host "  Press Enter to continue" }
        if ($opt -eq 'I') {
            Clear-Host
            Show-DiagBanner
            Write-Host "  ${cyn}:: FULL SYSTEM INFO ::$rst"
            Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
            try {
                $cs   = Get-CimInstance Win32_ComputerSystem
                $bb   = Get-CimInstance Win32_BaseBoard
                $bios = Get-CimInstance Win32_BIOS
                Write-Host ("  {0,-16} {1} {2} {3}" -f "System:", "$wht$($cs.Manufacturer)$rst", "$wht$($cs.Model)$rst", "$gry$($cs.SystemType)$rst")
                Write-Host ("  {0,-16} {1}" -f "OS:", "$wht$($os.Caption)$rst ${gry}Build $($os.BuildNumber)$rst")
                Write-Host ("  {0,-16} {1}" -f "OS Install:", "$wht$($os.InstallDate)$rst")
                Write-Host ("  {0,-16} {1}" -f "Board:", "$wht$($bb.Manufacturer) $($bb.Product)$rst")
                Write-Host ("  {0,-16} {1}" -f "BIOS:", "$wht$($bios.SMBIOSBIOSVersion)$rst $gry($($bios.ReleaseDate))$rst")
                try {
                    $sb = Confirm-SecureBootUEFI -ErrorAction Stop
                    Write-Host ("  {0,-16} {1}" -f "Secure Boot:", $(if ($sb) {"$grnEnabled$rst"} else {"$yelDisabled$rst"}))
                } catch {
                    Write-Host ("  {0,-16} {1}" -f "Secure Boot:", "${gry}N/A (legacy BIOS)$rst")
                }
            } catch {
                Write-Host "  ${red}[ERROR]$rst $($_.Exception.Message)"
            }
            Write-Host ''
            Read-Host "  Press Enter to continue"
        }
        if ($opt -eq 'P') {
            Clear-Host
            Show-DiagBanner
            Write-Host "  ${cyn}:: TOP PROCESSES BY CPU (snapshot) ::$rst"
            Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
            $topCpu = Get-Process | Sort-Object CPU -Descending | Select-Object -First 10
            foreach ($p in $topCpu) {
                $pm = [math]::Round($p.WorkingSet64 / 1MB, 0)
                $cpuT = if ($p.CPU) { [math]::Round($p.CPU, 1) } else { 0 }
                Write-Host ("  {0,-26} {1,8} MB  CPU-time: {2,8}s  PID {3}" -f $p.ProcessName, $pm, $cpuT, $p.Id)
            }
            Write-Host ''
            Read-Host "  Press Enter to continue"
        }
        if ($opt -eq 'E') {
            $outPath = Join-Path $LogDir ("Diag_Report_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".txt")
            $tuneTxt = if ($gpuMatched) { "LodAdj=$(if ($lodVal) { $lodVal } else { 'STOCK' }) | ULPS=$ulpsStr" } else { "not available (GPU tuning is AMD-UMD only; detected $gpuVendor)" }
            @(
                "RIGKIT v4.1.0 - DIAGNOSTIC REPORT ($((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')))",
                "CPU: $cpuName (Load: $cpuLoad%)",
                "RAM: $usdRam / $totRam GB ($ramPct%) @ $ramSpd MHz",
                "Uptime: $upStr | Power Plan: $pwr",
                "GPU: $gpuName [$gpuVendor | $slotLabel | Driver $gpuDrv]",
                "Tuning: $tuneTxt",
                "Cache: $cacheLine | Temp=$tmpMB MB"
            ) | Out-File -FilePath $outPath -Encoding utf8
            Write-Log "Exported diagnostic report: $outPath"
            Write-Host "  $grn[SAVED]$rst ${wht}$outPath$rst"
            Read-Host "  Press Enter to continue"
        }
    }
}

# ==============================================================================
# MODULE 2: GPU TWEAKS & LOW-SPEC PROFILES
#   Provider model: the ONLY tuning provider today is AMD's UMD registry key
#   (LodAdj / TFQ / texture + shader keys). On NVIDIA / Intel / unknown GPUs the
#   menu stays visible but explains that tuning is not available, and every
#   read-only screen keeps working. See Core\Detect.ps1 -> capability map.
# ==============================================================================
function Show-RegistryDiff {
    Clear-Host
    Show-GpuTweaksBanner
    Write-Host "  ${cyn}:: LIVE GPU REGISTRY DIFF ($slotLabel) ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"

    if (-not $gpuMatched) {
        Write-Host "  ${yel}[NOT AVAILABLE]$rst $(Get-TuningUnavailableMessage)"
        Read-Host "  Press Enter to continue"
        return
    }

    $umdKeys = @('LodAdj','TextureLod','TextureOpt','TFQ','AnistropyOptimise','TrilinearOptimise','HighQualityAF','ForceSimpleShader','Tessellation_OPTION','Tessellation','ShaderCache','FlipQueueSize')
    foreach ($k in $umdKeys) {
        $v = (Get-ItemProperty -Path $umdPs -Name $k -ErrorAction SilentlyContinue).$k
        $valStr = if ($null -ne $v -and "$v" -ne "") { "${yel}$v$rst" } else { "${gry}<ABSENT / STOCK>$rst" }
        Write-Host ("  {0,-28} {1}" -f "UMD\$k", $valStr)
    }

    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    $rootKeys = @('EnableUlps','PP_ThermalAutoThrottlingEnable','PP_SclkDeepSleepDisable')
    foreach ($k in $rootKeys) {
        $v = (Get-ItemProperty -Path $rootPs -Name $k -ErrorAction SilentlyContinue).$k
        $valStr = if ($null -ne $v) { "${yel}$v$rst" } else { "${gry}<ABSENT / STOCK>$rst" }
        Write-Host ("  {0,-28} {1}" -f "ROOT\$k", $valStr)
    }

    Write-Host ''
    Read-Host "  Press Enter to return to GPU Tweaks menu"
}

function Clear-PotatoKeys {
    if (-not $gpuMatched) { return }
    $keys = @(
        'LodAdj','TextureLod','TextureOpt','TFQ','AnistropyOptimise','TrilinearOptimise',
        'HighQualityAF','AreaAniso','AAF','SurfaceFormatReplacements','ExportCompressedTex',
        'ForceSimpleShader','Tessellation_OPTION','Tessellation','ShaderCache','FlipQueueSize'
    )
    foreach ($k in $keys) {
        reg delete "$umdCmd" /v $k /f 2>&1 | Out-Null
        reg delete "$rootCmd" /v $k /f 2>&1 | Out-Null
    }
}

function Apply-PotatoProfile {
    param([string]$Level, [string]$Lod)

    if (-not $gpuMatched) {
        Write-Host "  ${yel}[NOT AVAILABLE]$rst $(Get-TuningUnavailableMessage)"
        Read-Host "  Press Enter to continue"
        return
    }

    if (-not (Test-Path $defaultBkp)) {
        $okBkp = Invoke-RegSafe -RegArgs @('export', $umdCmd, $defaultBkp, '/y') -Desc "Auto-backup UMD"
        if (-not $okBkp) {
            Write-Host "  ${red}[ABORTED]$rst Failed to create safety backup before applying tweak."
            Read-Host "  Press Enter to continue"
            return
        }
    }

    Clear-PotatoKeys
    $ok = $true
    $ok = $ok -and (Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'LodAdj', '/t', 'REG_SZ', '/d', $Lod, '/f') -Desc "LodAdj=$Lod")
    $ok = $ok -and (Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TextureLod', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "TextureLod=1")
    $ok = $ok -and (Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TextureOpt', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "TextureOpt=1")

    if ($Level -eq '1.5') {
        $ok = $ok -and (Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TFQ', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "TFQ=1")
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'AnistropyOptimise', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "AnistropyOptimise=0"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TrilinearOptimise', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "TrilinearOptimise=0"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'HighQualityAF', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "HighQualityAF=1"
    } else {
        $ok = $ok -and (Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TFQ', '/t', 'REG_SZ', '/d', '2', '/f') -Desc "TFQ=2")
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'AnistropyOptimise', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "AnistropyOptimise=1"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'TrilinearOptimise', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "TrilinearOptimise=1"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'HighQualityAF', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "HighQualityAF=0"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'SurfaceFormatReplacements', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "SurfaceFormatReplacements=1"
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'ExportCompressedTex', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "ExportCompressedTex=1"
    }

    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'AreaAniso', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "AreaAniso=0"
    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'AAF', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "AAF=0"
    if ($Level -eq '5' -or $Level -eq '6') {
        $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'ForceSimpleShader', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "ForceSimpleShader=1"
    }

    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'Tessellation_OPTION', '/t', 'REG_SZ', '/d', '2', '/f') -Desc "Tessellation_OPTION=2"
    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'Tessellation', '/t', 'REG_SZ', '/d', '0', '/f') -Desc "Tessellation=0"
    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'ShaderCache', '/t', 'REG_SZ', '/d', '31', '/f') -Desc "ShaderCache=31"
    $null = Invoke-RegSafe -RegArgs @('add', $umdCmd, '/v', 'FlipQueueSize', '/t', 'REG_SZ', '/d', '1', '/f') -Desc "FlipQueueSize=1"
    $null = Invoke-RegSafe -RegArgs @('add', $rootCmd, '/v', 'EnableUlps', '/t', 'REG_DWORD', '/d', '0', '/f') -Desc "EnableUlps=0"

    Write-Host ''
    if ($ok) {
        Write-Log "Applied GPU tweak profile Level $Level (LodAdj=$Lod, AMD UMD) on Slot $gpuKey"
        Write-Host "  $grn[SUCCESS]$rst ${wht}Level $Level (LodAdj = $Lod) applied to $gpuName.$rst"
        Write-Host "  ${gry}Note: Thermal throttling override is NOT forced by default for OC safety.$rst"
        Write-Host "  ${gry}Restart your game for changes to take effect.$rst"
    } else {
        Write-Host "  $red[FAILED]$rst ${wht}One or more registry writes failed. Check .\Logs\rigkit_history.log$rst"
    }
    Read-Host "  Press Enter to continue"
}

function Reset-PotatoTweaks {
    if (-not $gpuMatched) {
        Write-Host ''
        Write-Host "  ${yel}[NOT AVAILABLE]$rst $(Get-TuningUnavailableMessage)"
        Read-Host "  Press Enter to continue"
        return
    }
    if (Test-Path $defaultBkp) {
        $chk = Test-RegFileValid -FilePath $defaultBkp
        if ($chk.Ok) { reg import "$defaultBkp" 2>&1 | Out-Null }
    }
    Clear-PotatoKeys
    reg delete "$rootCmd" /v EnableUlps /f 2>&1 | Out-Null
    reg delete "$rootCmd" /v PP_ThermalAutoThrottlingEnable /f 2>&1 | Out-Null
    reg delete "$rootCmd" /v PP_SclkDeepSleepDisable /f 2>&1 | Out-Null
    Write-Log "Reset GPU tweak profile to stock default (AMD UMD) on Slot $gpuKey"
    Write-Host ''
    Write-Host "  $grn[RESTORED]$rst ${wht}All potato tweaks wiped. Driver restored to stock default.$rst"
    Read-Host "  Press Enter to continue"
}

function Show-GpuTweaksMenu {
    # GPU Tweaks hub: separates the vendor-neutral Low-Spec Mode page from the
    # AMD-only UMD profile page so RigKit stays one tool with two clear pages.
    while ($true) {
        $amdState = if ($gpuMatched) {
            $curLod = (Get-ItemProperty -Path $umdPs -Name LodAdj -ErrorAction SilentlyContinue).LodAdj
            if (-not $curLod) { 'AMD UMD: STOCK' } else { "AMD UMD: LodAdj $curLod" }
        } elseif ($gpuVendor -eq 'AMD') { 'AMD UMD: NO SLOT' } else { "AMD UMD: N/A on $gpuVendor" }

        $header = {
            Show-GpuTweaksBanner
            Write-Host "  ${slv}GPU:$rst ${wht}$gpuName$rst $vendorTag ${gry}[$slotLabel]$rst   ${slv}Status:$rst ${yel}$amdState$rst"
            Write-Host "  ${gry}Low-Spec + GPU / Performance Tweaks work on every GPU; AMD UMD is Radeon-only; Clay Potato Lab is experimental.$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = 'L'; Label = 'Low-Spec Mode (All GPUs)';   Color = $grn; Desc = 'Windows-level tweaks, tiers, preview diff & undo' },
            @{ Key = 'P'; Label = 'GPU / Performance Tweaks';   Color = $cyn; Desc = 'Config-driven tweaks matched to GPU vendor + tier' },
            @{ Key = 'A'; Label = 'AMD UMD Profiles (AMD only)'; Color = $(if ($gpuMatched) { $yel } else { $gry }); Desc = $(if ($gpuMatched) { 'LodAdj levels 1-6, Hybrid, diff & reset (Radeon)' } else { "Not available on $gpuVendor - read-only / N/A" }) },
            @{ Key = 'C'; Label = 'Clay Potato Lab (Experimental)'; Color = $pur; Desc = 'Read-only game offset scan, D3D9/D3D11 clay proxy, no-grass (user risk)' },
            @{ Key = 'B'; Label = 'Back to Hub';                Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )
        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'gputweaks'
        switch ($opt) {
            'BACK' { return }
            'B'    { return }
            'L'    { Show-LowSpecMenu }
            'P'    { Show-GpuPerfTweaksMenu }
            'A'    { Show-PotatoMenu }
            'C'    { Show-ClayPotatoMenu }
        }
    }
}

function Show-PotatoMenu {
    while ($true) {
        if ($gpuMatched) {
            $curLod = (Get-ItemProperty -Path $umdPs -Name LodAdj -ErrorAction SilentlyContinue).LodAdj
            $statusTxt = if (-not $curLod) { "$grn[ STOCK DEFAULT ]$rst" } else { "$red[ ACTIVE - LodAdj: $curLod ]$rst" }
        } elseif ($gpuVendor -eq 'AMD') {
            $statusTxt = "$red[ NO AMD UMD SLOT ]$rst"
        } else {
            $statusTxt = "$gry[ TUNING N/A ON $gpuVendor ]$rst"
        }
        $modeTxt = if ($hwMode -eq 'LOW_END_SAFE') { "$yel[LOW-END SAFE PROFILE]$rst" } else { "$cyn[FULL PROFILE]$rst" }

        $header = {
            Show-GpuTweaksBanner
            Write-Host "  ${slv}GPU:$rst ${wht}$tuneGpu$rst $vendorTag ${gry}[$slotLabel]$rst   ${slv}Mode:$rst $modeTxt   ${slv}Status:$rst $statusTxt"
            if (-not $gpuMatched) {
                Write-Host "  ${gry}$(Get-TuningUnavailableMessage)$rst"
            }
            Write-Host ''
        }

        $items = @(
            @{ Key = '1'; Label = 'Level 1   - Light Potato';   Color = $red; Desc = 'LodAdj=1, mild LOD reduction' },
            @{ Key = 'H'; Label = 'Level 1.5 - Hybrid Balance'; Color = $grn; Desc = 'LodAdj=2 + HighQualityAF' },
            @{ Key = '2'; Label = 'Level 2   - Soft Clay';      Color = $yel; Desc = 'LodAdj=2, balanced FPS/clarity' },
            @{ Key = '3'; Label = 'Level 3   - Medium Clay';    Color = $yel; Desc = 'LodAdj=3, smooth clay look' },
            @{ Key = '4'; Label = 'Level 4   - Heavy Clay';     Color = $red; Desc = 'LodAdj=4, heavy LOD flatten' },
            @{ Key = '5'; Label = 'Level 5   - Full Clay';      Color = $yel; Desc = 'LodAdj=5 + ForceSimpleShader' },
            @{ Key = '6'; Label = 'Level 6   - Max Potato';     Color = $red; Desc = 'LodAdj=6 + ForceSimpleShader' },
            @{ Key = 'V'; Label = 'View Live Registry Diff';    Color = $cyn; Desc = 'Inspect exact UMD & ROOT key values' },
            @{ Key = 'R'; Label = 'Reset to Stock Default';     Color = $yel; Desc = 'Wipe tweaks & restore backup' },
            @{ Key = 'B'; Label = 'Back to GPU Tweaks';         Color = $gry; Desc = 'Return to the GPU Tweaks menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'potato'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            'V' { Show-RegistryDiff }
            'R' { Reset-PotatoTweaks }
            '1' { Apply-PotatoProfile -Level '1'   -Lod '1' }
            'H' { Apply-PotatoProfile -Level '1.5' -Lod '2' }
            '2' { Apply-PotatoProfile -Level '2'   -Lod '2' }
            '3' { Apply-PotatoProfile -Level '3'   -Lod '3' }
            '4' { Apply-PotatoProfile -Level '4'   -Lod '4' }
            '5' { Apply-PotatoProfile -Level '5'   -Lod '5' }
            '6' { Apply-PotatoProfile -Level '6'   -Lod '6' }
        }
    }
}

# ==============================================================================
# MODULE 3: CLEANER & MAINTENANCE (+ DOWNLOADS AUTO-ORGANIZER)
# ==============================================================================
function Invoke-CleanTargets {
    param([array]$Targets, [string]$GroupLabel, [bool]$IncludeRecycleBin = $false)
    Write-Host ''
    Write-Host "  ${cyn}Cleaning $GroupLabel (locked files are auto-skipped)...$rst"
    Write-Host ''
    $totalFreed = 0
    foreach ($t in $Targets) {
        if ($t.Label -like "*Thumbnail*") {
            if ((Test-SafeCleanPath -Path $t.Path) -and (Test-Path -LiteralPath $t.Path)) {
                $bBytes = (Get-ChildItem -LiteralPath $t.Path -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                $bMB = if ($bBytes) { [Math]::Round($bBytes / 1MB, 1) } else { 0 }
                Get-ChildItem -LiteralPath $t.Path -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
                $aBytes = (Get-ChildItem -LiteralPath $t.Path -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                $aMB = if ($aBytes) { [Math]::Round($aBytes / 1MB, 1) } else { 0 }
                $freed = [Math]::Max(0, [Math]::Round($bMB - $aMB, 1))
                $totalFreed += $freed
                $st = if ($freed -gt 0) { "${grn}Freed $freed MB$rst" } else { "${gry}Already clean / in use$rst" }
                Write-Host ("  {0,-32} {1} ${gry}(Left: $aMB MB)$rst" -f $t.Label, $st)
            }
        } else {
            $totalFreed += Clear-FolderSafe -Path $t.Path -Label $t.Label
        }
    }

    if ($IncludeRecycleBin) {
        $binBefore = Get-RecycleBinSizeMB
        try {
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
            $binAfter = Get-RecycleBinSizeMB
            $binFreed = [Math]::Max(0, [Math]::Round($binBefore - $binAfter, 1))
            $totalFreed += $binFreed
            $st = if ($binFreed -gt 0) { "${grn}Freed $binFreed MB$rst" } else { "${gry}Already empty$rst" }
            Write-Host ("  {0,-32} {1}" -f "Recycle Bin", $st)
        } catch {
            Write-Host ("  {0,-32} {1}" -f "Recycle Bin", "${gry}Skipped / error$rst")
        }
    }

    $totalFreed = [Math]::Round($totalFreed, 1)
    Write-Log "Cleaned [$GroupLabel] - Total freed: $totalFreed MB"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Host "  ${grn}[DONE]${rst} ${wht}Total space freed:${rst} ${yel}$totalFreed MB$rst"
    Read-Host "  Press Enter to continue"
}

function Show-CleanerMenu {
    # Vendor shader caches are discovered at runtime (AMD / NVIDIA / Intel)
    # through Core\Detect.ps1 -> Get-GpuCacheTargets, so this list is universal.
    $safeTargets = @(
        @{ Label = "User Temp (%TEMP%)";           Path = "$env:TEMP" },
        @{ Label = "Windows Temp";                 Path = "$env:SystemRoot\Temp" },
        @{ Label = "DirectX Shader Cache (D3D)";   Path = "$env:LOCALAPPDATA\D3DSCache" }
    )
    foreach ($ct in @($rigkitHw.CacheTargets)) {
        if (Test-Path -LiteralPath $ct.Path) { $safeTargets += @{ Label = $ct.Label; Path = $ct.Path } }
    }
    $safeTargets += @{ Label = "Thumbnail Cache (Explorer)"; Path = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" }
    $updateTargets = @(
        @{ Label = "Windows Update Download Cache";Path = "$env:SystemRoot\SoftwareDistribution\Download" },
        @{ Label = "Delivery Optimization Cache";  Path = "$env:SystemRoot\SoftwareDistribution\DeliveryOptimization" }
    )

    while ($true) {
        $safeSum = 0
        foreach ($t in $safeTargets) {
            $sz = if ($t.Label -like "*Thumbnail*") {
                $b = (Get-ChildItem -LiteralPath $t.Path -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                if ($b) { [Math]::Round($b / 1MB, 1) } else { 0 }
            } else { Get-FolderSizeMB -Path $t.Path }
            $safeSum += $sz
        }
        $binMB = Get-RecycleBinSizeMB
        $safeWithBin = [Math]::Round($safeSum + $binMB, 1)

        $updSum = 0
        foreach ($t in $updateTargets) { $updSum += Get-FolderSizeMB -Path $t.Path }
        $safeSumR = [Math]::Round($safeSum, 1)
        $updSumR  = [Math]::Round($updSum, 1)
        $allSumR  = [Math]::Round($safeWithBin + $updSum, 1)

        $dlPath = Join-Path $env:USERPROFILE "Downloads"
        $dlCount = (Get-ChildItem -LiteralPath $dlPath -File -ErrorAction SilentlyContinue).Count

        $header = {
            Show-CleanerBanner
            Write-Host "  ${cyn}[Storage Status]$rst"
            Show-StorageDrives
            Write-Host ''
            Write-Host "  ${cyn}[Scan]$rst  ${gry}Temp/Shader/Thumbs: $safeSumR MB  |  Recycle Bin: $binMB MB  |  Update: $updSumR MB  |  Downloads: $dlCount loose file(s)$rst"
            Write-Host ''
        }

        $items = @(
            @{ Key = '1'; Label = "Clean Safe Cache ($safeSumR MB)";            Color = $grn; Desc = 'Temp, D3D, GPU shader caches & Thumbnails' },
            @{ Key = '2'; Label = "Clean Safe + Recycle Bin ($safeWithBin MB)"; Color = $cyn; Desc = 'Safe cache plus empty Recycle Bin' },
            @{ Key = '3'; Label = "Clean Update Cache ($updSumR MB)";           Color = $yel; Desc = 'Windows Update & Delivery Opt cache' },
            @{ Key = '4'; Label = "Clean ALL Above ($allSumR MB)";              Color = $red; Desc = 'Full cleanup across all listed categories' },
            @{ Key = 'O'; Label = "Organize Downloads Folder ($dlCount)";       Color = $pur; Desc = 'Sort loose files into Images, Docs, Installers...' },
            @{ Key = 'B'; Label = 'Back to Hub';                                Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'cleaner'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' { Invoke-CleanTargets -Targets $safeTargets -GroupLabel "Safe Daily Cache" -IncludeRecycleBin $false }
            '2' { Invoke-CleanTargets -Targets $safeTargets -GroupLabel "Safe Cache + Recycle Bin" -IncludeRecycleBin $true }
            '3' { Invoke-CleanTargets -Targets $updateTargets -GroupLabel "Windows Update Cache" -IncludeRecycleBin $false }
            '4' { Invoke-CleanTargets -Targets ($safeTargets + $updateTargets) -GroupLabel "All Temp, Bin & Update Cache" -IncludeRecycleBin $true }
            'O' { Invoke-DownloadsOrganizer }
        }
    }
}

# ==============================================================================
# MODULE 4: BACKUP & SAFETY VAULT
# ==============================================================================
function Show-VaultMenu {
    while ($true) {
        $backups = Get-ChildItem -Path $VaultDir -Filter "*.reg" | Sort-Object LastWriteTime -Descending
        $bCount = $backups.Count

        $header = {
            Show-VaultBanner
            Write-Host "  ${yel}:: BACKUP & SAFETY VAULT ::$rst   ${gry}$bCount backup(s) in .\Backups$rst"
            Write-Host ''
        }

        $items = @(
            @{ Key = 'S'; Label = 'Driver & Registry Sanity Check'; Color = $cyn; Desc = 'Check display slots, UMD health & .reg validity' },
            @{ Key = 'N'; Label = 'Create New Timestamped Backup';  Color = $grn; Desc = 'Export current UMD / display slot to .\Backups' },
            @{ Key = 'P'; Label = 'Create System Restore Point';    Color = $grn; Desc = 'Windows checkpoint of C: before risky changes' },
            @{ Key = 'V'; Label = 'View System Restore Points';     Color = $cyn; Desc = 'List saved checkpoints (newest 10)' },
            @{ Key = 'R'; Label = 'Restore a Backup (.reg)';        Color = $yel; Desc = 'Verify integrity & import selected backup' },
            @{ Key = 'L'; Label = 'View Recent Activity Logs';      Color = $cyn; Desc = 'Show last 15 lines from rigkit_history.log' },
            @{ Key = 'E'; Label = 'Export Activity Log (.txt)';     Color = $cyn; Desc = 'Save last 500 log lines to .\\Logs' },
            @{ Key = 'B'; Label = 'Back to Hub';                    Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'vault'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            'S' { Invoke-RegistrySanityCheck }
            'N' {
                if ($gpuMatched) {
                    $file = Join-Path $VaultDir ("AMD_UMD_Backup_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".reg")
                    if (Invoke-RegSafe -RegArgs @('export', $umdCmd, $file, '/y') -Desc "Manual UMD backup") {
                        Write-Log "Created manual backup: $file"
                        Write-Host "  $grn[SAVED]$rst ${wht}$file$rst"
                    } else {
                        Write-Host "  $red[FAILED]$rst Could not export backup."
                    }
                } elseif ($rigkitHw.ActiveSlot) {
                    $vOwner = if ($rigkitHw.ActiveSlotVendor) { $rigkitHw.ActiveSlotVendor } else { 'GPU' }
                    $file = Join-Path $VaultDir ("${vOwner}_Display_Backup_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".reg")
                    if (Invoke-RegSafe -RegArgs @('export', $rigkitHw.ActiveSlotCmd, $file, '/y') -Desc "Manual display slot backup") {
                        Write-Log "Created manual display slot backup: $file"
                        Write-Host "  $grn[SAVED]$rst ${wht}$file$rst"
                    } else {
                        Write-Host "  $red[FAILED]$rst Could not export the display slot backup."
                    }
                } else {
                    Write-Host "  ${yel}[SKIPPED]$rst No display registry slot found to back up on this machine."
                }
                Read-Host "  Press Enter to continue"
            }
            'P' {
                Clear-Host
                Show-VaultBanner
                Write-Host "  ${cyn}:: CREATE SYSTEM RESTORE POINT ::$rst"
                Write-Host "  ${gry}Windows saves a restore point for $env:SystemDrive. Takes about 10-30 sec.$rst"
                Write-Host "  ${gry}Windows allows only one restore point per 24 hours.$rst"
                Write-Host ''
                $cf = (Read-Host "  Type YES to create restore point (anything else cancels)").Trim().ToUpper()
                if ($cf -eq 'YES') {
                    Write-Host "  ${yel}Creating restore point... please wait.$rst"
                    $rp = New-ToolkitRestorePoint
                    Write-Log "Restore point request: $rp"
                    $col = if ($rp -match '^\[OK\]') { $grn } elseif ($rp -match '^\[WARN\]') { $yel } else { $red }
                    Write-Host "  $col$rp$rst"
                } else {
                    Write-Host "  ${gry}Cancelled.$rst"
                }
                Write-Host ''
                Read-Host "  Press Enter to continue"
            }
            'V' {
                Clear-Host
                Show-VaultBanner
                Write-Host "  ${cyn}:: VIEW SYSTEM RESTORE POINTS ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $script:LastToolkitOutput = Show-RestorePoints
                Write-Host ''
                Read-Host "  Press Enter to continue"
            }
            'E' {
                Clear-Host
                Show-VaultBanner
                Write-Host "  ${cyn}:: EXPORT ACTIVITY LOG ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $res = Export-ActivityLog
                $col = if ($res -match '^\[OK\]') { $grn } else { $yel }
                Write-Host "  $col$res$rst"
                Write-Host ''
                Read-Host "  Press Enter to continue"
            }
            'R' {
                if ($bCount -eq 0) {
                    Write-Host "  ${gry}No backups found yet.$rst"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                Write-Host ''
                for ($i = 0; $i -lt $bCount; $i++) {
                    $b = $backups[$i]
                    $chk = Test-RegFileValid -FilePath $b.FullName
                    $tag = if ($chk.Ok) { "${grn}[OK]$rst" } else { "${red}[BAD]$rst" }
                    Write-Host ("  ${cyn}[$($i+1)]$rst $tag ${wht}{0,-34}$rst ${gry}{1}$rst" -f $b.Name, $b.LastWriteTime.ToString("yyyy-MM-dd HH:mm"))
                }
                Write-Host ''
                $numStr = (Read-Host "  Enter backup number to restore (blank to cancel)").Trim()
                if ($numStr -match '^\d+$') {
                    $idx = [int]$numStr - 1
                    if ($idx -ge 0 -and $idx -lt $bCount) {
                        $sel = $backups[$idx].FullName
                        $chk = Test-RegFileValid -FilePath $sel
                        if (-not $chk.Ok) {
                            Write-Host "  ${red}[ABORTED]$rst Backup file failed integrity check: $($chk.Reason)"
                            Write-Log "SAFETY BLOCK: Refused corrupt backup import: $($backups[$idx].Name)"
                        } elseif (Invoke-RegSafe -RegArgs @('import', $sel) -Desc "Restore backup") {
                            Write-Log "Restored backup: $($backups[$idx].Name)"
                            Write-Host "  $grn[RESTORED]$rst ${wht}$($backups[$idx].Name)$rst"
                        } else {
                            Write-Host "  $red[FAILED]$rst Could not import backup."
                        }
                    }
                }
                Read-Host "  Press Enter to continue"
            }
            'L' {
                Clear-Host
                Show-VaultBanner
                Write-Host "  ${cyn}:: RECENT ACTIVITY LOG ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                if (Test-Path $LogFile) {
                    Get-Content -Path $LogFile -Tail 15 | ForEach-Object { Write-Host "  ${gry}$_$rst" }
                } else {
                    Write-Host "  ${gry}No log entries yet.$rst"
                }
                Write-Host ''
                Read-Host "  Press Enter to continue"
            }
        }
    }
}

# ==============================================================================
# MODULE 5: NETWORK & PING CENTER (v2.2 - COMMAND LABELS + CHEATSHEET)
# ==============================================================================
function Show-NetworkCheatsheet {
    Clear-Host
    Show-NetBanner
    Write-Host "  ${pur}:: WINDOWS NETWORKING COMMAND CHEATSHEET ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ipconfig", "Quick IPv4, Subnet Mask & Default Gateway")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ipconfig /all", "Full IP, MAC address, DHCP & DNS details")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ipconfig /flushdns", "Clears cached website/server DNS lookups")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ipconfig /release & /renew", "Drops & requests a new IP from router (DHCP)")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ping -n 4 1.1.1.1", "Sends 4 test packets to check latency/loss")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "ping -t 1.1.1.1", "Continuous live ping (Ctrl+C to stop)")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "tracert -d 1.1.1.1", "Shows every router hop to find lag source")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "arp -d *", "Clears local IP-to-MAC cache table")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "netstat -ano", "Lists active TCP/UDP connections & PIDs")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "netsh winsock reset", "Deep reset of Windows network socket stack")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "nslookup <domain>", "Checks what IP a DNS server returns")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "Test-NetConnection -Port X", "PowerShell port ping (e.g. 5432, 3000)")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "route print", "Shows local routing table & gateways")
    Write-Host ("  ${cyn}{0,-28}$rst {1}" -f "netsh wlan show interfaces", "Wi-Fi signal %, channel & link speed")
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    Read-Host "  Press Enter to return to Network menu"
}

function Get-ActiveNetAdapter {
    return Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.Virtual -eq $false } | Select-Object -First 1
}

function Write-NetworkReportLine {
    param([string]$Line)
    $t = [string]$Line
    $col = $wht
    if ($t -match '^\[(PASS|OK|OPEN)\]') { $col = $grn }
    elseif ($t -match '^\[(WARN|PLAN)\]') { $col = $yel }
    elseif ($t -match '^\[(FAIL|ERROR)\]') { $col = $red }
    elseif ($t -match '^\[INFO\]') { $col = $cyn }
    elseif ($t -match '^\[CLOSED\]') { $col = $gry }
    elseif ($t -match '^::') { $col = $pur }
    elseif ($t -match '^---') { $col = $gry }
    Write-Host "  $col$t$rst"
}

function Write-NetworkReport {
    param($Report)
    if ($null -eq $Report) {
        Write-Host "  ${red}[FAIL]$rst No report returned."
        return
    }
    $lines = @()
    if ($Report.PSObject.Properties['Lines']) { $lines = @($Report.Lines) }
    if ($lines.Count -gt 0) {
        $script:LastToolkitOutput = ($lines -join [Environment]::NewLine)
        foreach ($line in $lines) { Write-NetworkReportLine -Line ([string]$line) }
    }
    if ($Report.PSObject.Properties['Ok'] -and -not $Report.Ok) {
        $err = if ($Report.PSObject.Properties['Error']) { [string]$Report.Error } else { '' }
        if ($err) { Write-Log "NetworkTools: $err" }
    }
}

function Set-NetworkReportOutput {
    param($Report)
    if ($null -eq $Report) { return }
    if ($Report.PSObject.Properties['Lines']) {
        $script:LastToolkitOutput = (@($Report.Lines) -join [Environment]::NewLine)
    }
    if ($Report.PSObject.Properties['Ok'] -and -not $Report.Ok -and $Report.Error) {
        Write-Log "NetworkTools: $($Report.Error)"
    }
}

function Invoke-DnsSwitcher {
    $adapter = Get-ActiveNetAdapter
    if (-not $adapter) {
        Clear-Host
        Show-NetBanner
        Write-Host "  ${red}[ERROR]$rst No active physical Wi-Fi or Ethernet adapter found."
        Read-Host "  Press Enter to return"
        return
    }

    $header = {
        Show-NetBanner
        $curDns = (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses -join ', '
        if (-not $curDns) { $curDns = "Automatic / DHCP" }
        Write-Host "  ${cyn}:: 1-CLICK DNS SWITCHER ::$rst   ${gry}Adapter: $($adapter.Name) | Current: $curDns$rst"
        Write-Host ''
    }

    $items = @(
        @{ Key = '1'; Label = 'Cloudflare DNS (1.1.1.1)'; Color = $grn; Desc = 'Fast, privacy-focused gaming/web DNS' },
        @{ Key = '2'; Label = 'Google DNS (8.8.8.8)';     Color = $cyn; Desc = 'Reliable fallback DNS (8.8.8.8 / 8.8.4.4)' },
        @{ Key = '3'; Label = 'Automatic / DHCP (Reset)'; Color = $yel; Desc = 'Use router/ISP default DNS automatically' },
        @{ Key = 'B'; Label = 'Back to DNS & DHCP';       Color = $gry; Desc = 'Cancel without changing DNS' }
    )

    $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'dns'
    if ($pick -eq 'BACK' -or $pick -eq 'B' -or -not $pick) { return }

    $mode = ''
    $newLabel = ''
    switch ($pick) {
        '1' { $mode = 'Cloudflare'; $newLabel = 'Cloudflare (1.1.1.1 / 1.0.0.1)' }
        '2' { $mode = 'Google';     $newLabel = 'Google (8.8.8.8 / 8.8.4.4)' }
        '3' { $mode = 'Automatic';  $newLabel = 'Automatic / DHCP (reset server addresses)' }
    }
    if (-not $mode) { return }

    Clear-Host
    Show-NetBanner
    Write-Host "  ${cyn}:: DNS SWITCHER - CONFIRM CHANGE ::$rst"
    Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
    $curDns = (Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses -join ', '
    if (-not $curDns) { $curDns = 'Automatic / DHCP' }
    Write-Host "  ${slv}Adapter :${rst} $($adapter.Name)"
    Write-Host "  ${slv}Current :${rst} $curDns"
    Write-Host "  ${slv}Target  :${rst} $newLabel"
    Write-Host "  ${gry}This changes DNS for the adapter and flushes the DNS cache. Internet stays on.$rst"
    Write-Host ''
    $confirm = (Read-Host "  Type YES to apply this DNS change (anything else cancels)").Trim().ToUpperInvariant()
    if ($confirm -ne 'YES') {
        Write-Host "  ${gry}Cancelled. DNS was not changed.$rst"
        Write-Log "DNS switch cancelled ($mode) on $($adapter.Name)"
        Read-Host "  Press Enter to return"
        return
    }

    try {
        switch ($mode) {
            'Cloudflare' { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses @('1.1.1.1','1.0.0.1') -ErrorAction Stop }
            'Google'     { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses @('8.8.8.8','8.8.4.4') -ErrorAction Stop }
            'Automatic'  { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop }
        }
        $flush = Invoke-NetFlushDns
        $script:NetDash = $null
        Write-Log "Switched DNS to $newLabel on $($adapter.Name)"
        Write-Host "  ${grn}[DONE]$rst DNS set to $newLabel."
        if ($flush -and $flush.Ok) { Write-Host "  ${grn}[DONE]$rst DNS resolver cache flushed." }
        else { Write-Host "  ${yel}[WARN]$rst DNS changed, but the cache flush did not report success." }
    } catch {
        Write-Host "  ${red}[FAIL]$rst DNS change failed: $($_.Exception.Message)"
        Write-Log "DNS switch failed ($mode) on $($adapter.Name): $($_.Exception.Message)"
    }
    Read-Host "  Press Enter to return"
}

# ==============================================================================
# NETWORK SUBMENU 1: PING & TRACE
# ==============================================================================
function Show-NetworkPingMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: PING & TRACE ::$rst   ${gry}Latency, batch reachability, live hops, path MTU$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Quick Ping Test';            Color = $grn; Desc = '[SAFE] (ping 1.1.1.1 & 8.8.8.8)' },
            @{ Key = '2'; Label = 'Live Continuous Ping';       Color = $cyn; Desc = '[SAFE] (ping -t 1.1.1.1) Any key stops' },
            @{ Key = '3'; Label = 'Gateway / Router Ping';      Color = $grn; Desc = '[SAFE] (ping <gateway>) LAN vs ISP' },
            @{ Key = '4'; Label = 'Ping Custom Host / Server';  Color = $yel; Desc = '[SAFE] (ping -n 4 <host>) Smart input' },
            @{ Key = '5'; Label = 'Batch Ping (CIDR / List)';   Color = $cyn; Desc = '[SAFE] CIDR, ranges, host list (max 512, bounded)' },
            @{ Key = '6'; Label = 'Live Traceroute (TTL Hops)'; Color = $yel; Desc = '[SAFE] Streams each hop live (max 30)' },
            @{ Key = '7'; Label = 'MTU Discovery (DF Ping)';    Color = $cyn; Desc = '[SAFE] Binary-search path MTU (IPv4/ICMP)' },
            @{ Key = 'B'; Label = 'Back to Network Center';     Color = $gry; Desc = 'Return to network workbenches' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net-ping'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: QUICK PING TEST (1.1.1.1 & 8.8.8.8) ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                foreach ($target in @('1.1.1.1','8.8.8.8')) {
                    Write-Host "  ${yel}Pinging $target (4 packets)...$rst"
                    $res = @(Test-Connection -ComputerName $target -Count 4 -ErrorAction SilentlyContinue)
                    if ($res.Count -gt 0) {
                        $times = @($res | ForEach-Object { $_.ResponseTime })
                        $avg = [Math]::Round(($times | Measure-Object -Average).Average, 1)
                        $max = ($times | Measure-Object -Maximum).Maximum
                        $min = ($times | Measure-Object -Minimum).Minimum
                        $loss = [Math]::Round(((4 - $res.Count) / 4) * 100, 0)
                        $col = if ($avg -le 35) { $grn } elseif ($avg -le 80) { $yel } else { $red }
                        Write-Host ("    Avg: $col$avg ms$rst  |  Min: $min ms  |  Max: $max ms  |  Loss: $loss%")
                    } else {
                        Write-Host "    ${red}[TIMEOUT / UNREACHABLE]$rst"
                    }
                    Write-Host ''
                }
                Write-Log "Ran Quick Ping Test (1.1.1.1 & 8.8.8.8)"
                Read-Host "  Press Enter to return"
            }
            '2' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: LIVE CONTINUOUS PING (1.1.1.1) ::$rst   ${gry}Press any key to stop...$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                Start-Sleep -Milliseconds 250
                Clear-PendingKeys
                while ($true) {
                    if ([Console]::KeyAvailable) {
                        $null = [Console]::ReadKey($true)
                        break
                    }
                    $ts = (Get-Date).ToString("HH:mm:ss")
                    $p = Test-Connection -ComputerName '1.1.1.1' -Count 1 -ErrorAction SilentlyContinue
                    if ($p) {
                        $ms = $p.ResponseTime
                        $col = if ($ms -le 35) { $grn } elseif ($ms -le 80) { $yel } else { $red }
                        Write-Host "  [$ts] Reply from 1.1.1.1: time=$col$ms ms$rst"
                    } else {
                        Write-Host "  [$ts] ${red}Request timed out / packet dropped$rst"
                    }
                    Start-Sleep -Milliseconds 1000
                }
                Write-Log "Ran Live Continuous Ping (1.1.1.1)"
            }
            '3' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: GATEWAY / ROUTER PING ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $gwInfo = Get-NetDefaultGatewayInfo
                $gw = if ($gwInfo) { [string]$gwInfo.NextHop } else { '' }
                if (-not $gw) {
                    Write-Host "  ${red}[ERROR]$rst Could not detect Default Gateway."
                } else {
                    Write-Host "  ${yel}Detected Router Gateway: $gw$rst"
                    Write-Host ''
                    & ping.exe -n 4 $gw
                    Write-Host ''
                    Write-Host "  ${gry}Tip: High ping/loss here = Wi-Fi/LAN/router issue. Low ping here = ISP/server issue.$rst"
                    Write-Host "  ${gry}Need the router login page? Use Network Center -> Adapters & Routing -> Open Gateway Admin Page.$rst"
                    Write-Log "Pinged default gateway $gw"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '4' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: PING CUSTOM HOST / SERVER ::$rst"
                Write-Host "  ${gry}Instruction: Type an IP or domain ONLY (no need to type 'ping'). Example: 192.168.100.1 or google.com$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $hostIn = (Read-Host "  Target host (blank cancels)").Trim()
                $hostIn = $hostIn -replace '^ping\s+', ''
                $hostIn = $hostIn -replace '^-n\s+\d+\s+', ''
                if ($hostIn -ne '') {
                    try {
                        $cleanHost = ConvertTo-NetCleanHost -Value $hostIn
                        Write-Host ''
                        Write-Host "  ${yel}Running: ping -n 4 $cleanHost$rst"
                        & ping.exe -n 4 $cleanHost
                        Write-Log "Pinged custom host $cleanHost"
                    } catch {
                        Write-Host "  ${red}[INVALID]$rst $($_.Exception.Message)"
                    }
                } else {
                    Write-Host "  ${gry}Cancelled.$rst"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '5' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: BATCH PING (CIDR / RANGE / LIST) ::$rst"
                Write-Host "  ${gry}Examples: 192.168.100.0/28 | 192.168.100.1-20 | 192.168.100.1, 1.1.1.1, google.com$rst"
                Write-Host "  ${gry}Limit: 512 targets, 1000 ms timeout, sent in bounded async batches.$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $batchIn = (Read-Host "  Targets (blank cancels)").Trim()
                Write-Host ''
                if ($batchIn -eq '') {
                    Write-Host "  ${gry}Cancelled.$rst"
                } else {
                    $report = Invoke-NetBatchPing -InputText $batchIn -TimeoutMs 1000 -MaxTargets 512
                    Write-NetworkReport -Report $report
                    if ($report.Ok) {
                        Write-Log "Ran batch ping ($($report.Total) target(s), reachable $($report.Reachable))"
                    } else {
                        Write-Log "Batch ping failed: $($report.Error)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '6' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: LIVE TRACEROUTE (TTL PROBES, STREAMS EACH HOP) ::$rst"
                Write-Host "  ${gry}Routers may drop probes silently; * lines are normal. Use a hostname or IP address.$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $traceIn = (Read-Host "  Target host [default: 1.1.1.1]").Trim()
                if ($traceIn -eq '') { $traceIn = [string](Get-NetToolConfigDefault -Name 'dnsTarget' -Default '1.1.1.1') }
                $hopsIn = (Read-Host "  Max hops 1-30 [default: 15]").Trim()
                $maxHops = 15
                if ($hopsIn -ne '') {
                    if ($hopsIn -match '^\d{1,2}$' -and [int]$hopsIn -ge 1 -and [int]$hopsIn -le 30) { $maxHops = [int]$hopsIn }
                    else { Write-Host "  ${red}[INVALID]$rst Max hops must be 1-30. Using default 15." }
                }
                Write-Host ''
                Write-Host "  ${yel}Tracing $traceIn (max $maxHops hops, 1000 ms per probe)...$rst"
                Write-Host ''
                $streamer = { param($line) Write-NetworkReportLine -Line ([string]$line) }
                $tr = Invoke-NetLiveTraceroute -Target $traceIn -MaxHops $maxHops -TimeoutMs 1000 -OnHop $streamer
                Set-NetworkReportOutput -Report $tr
                if ($tr.Ok) {
                    Write-Log "Ran live traceroute to $($tr.Target) (hops $($tr.Hops), reached=$($tr.Reached))"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '7' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: PATH MTU DISCOVERY (IPv4 DF PING) ::$rst"
                Write-Host "  ${gry}Probes with 'Do Not Fragment' to find the largest packet that crosses the path.$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $mtuTarget = (Read-Host "  Target host [default: 1.1.1.1]").Trim()
                if ($mtuTarget -eq '') { $mtuTarget = [string](Get-NetToolConfigDefault -Name 'dnsTarget' -Default '1.1.1.1') }
                $maxIn = (Read-Host "  Max MTU 576-9000 [default: 1500]").Trim()
                $minIn = (Read-Host "  Min MTU 576-9000 [default: 1200]").Trim()
                $maxMtu = 1500
                $minMtu = 1200
                $validMtu = $true
                if ($maxIn -ne '') {
                    if ($maxIn -match '^\d{3,4}$' -and [int]$maxIn -ge 576 -and [int]$maxIn -le 9000) { $maxMtu = [int]$maxIn }
                    else { $validMtu = $false; Write-Host "  ${red}[INVALID]$rst Max MTU must be 576-9000." }
                }
                if ($minIn -ne '') {
                    if ($minIn -match '^\d{3,4}$' -and [int]$minIn -ge 576 -and [int]$minIn -le 9000) { $minMtu = [int]$minIn }
                    else { $validMtu = $false; Write-Host "  ${red}[INVALID]$rst Min MTU must be 576-9000." }
                }
                Write-Host ''
                if ($validMtu) {
                    $mtuReport = Test-NetMtu -Target $mtuTarget -MaxMtu $maxMtu -MinMtu $minMtu -TimeoutMs 1200
                    Write-NetworkReport -Report $mtuReport
                    if ($mtuReport.Ok) {
                        Write-Log "Path MTU to $($mtuReport.Target): $($mtuReport.Mtu) bytes (payload $($mtuReport.Payload))"
                    } else {
                        Write-Log "Path MTU probe to $mtuTarget failed: $($mtuReport.Error)"
                    }
                } else {
                    Write-Host "  ${gry}No probe run. Fix the MTU range and try again.$rst"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
        }
    }
}

# ==============================================================================
# NETWORK SUBMENU 2: PORTS & HTTP
# ==============================================================================
function Show-NetworkPortsMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: PORTS & HTTP ::$rst   ${gry}TCP reachability, active listeners, HTTP/HTTPS response$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Active TCP Ports / Dev Check';   Color = $yel; Desc = '[SAFE] Local listening ports (3000, 5173, 5432...)' },
            @{ Key = '2'; Label = 'Test Host + Port (Dev Ping)';    Color = $cyn; Desc = '[SAFE] Single TCP port check (3s timeout)' },
            @{ Key = '3'; Label = 'Batch TCP Port Probe';           Color = $grn; Desc = '[SAFE] Ports/ranges on one host (max 64, bounded)' },
            @{ Key = '4'; Label = 'Bounded Port Scanner';           Color = $cyn; Desc = '[SAFE] Scan common ports (max 24, 0.5s each)' },
            @{ Key = '5'; Label = 'HTTP / HTTPS Probe';             Color = $grn; Desc = '[SAFE] Status, redirect, server, remote IP (no body)' },
            @{ Key = 'B'; Label = 'Back to Network Center';         Color = $gry; Desc = 'Return to network workbenches' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net-ports'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: LISTENING TCP PORTS (Dev Check: 3000, 5173, 5432, etc.) ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $ports = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Sort-Object LocalPort -Unique | Select-Object -First 25)
                if ($ports.Count -gt 0) {
                    foreach ($pt in $ports) {
                        $proc = (Get-Process -Id $pt.OwningProcess -ErrorAction SilentlyContinue).ProcessName
                        $hl = if ($pt.LocalPort -in 3000,5173,5432,8080,8000) { $yel } else { $wht }
                        Write-Host ("  Port {0,-8}  PID {1,-8}  {2}" -f "$hl$($pt.LocalPort)$rst", $pt.OwningProcess, "$gry$proc$rst")
                    }
                } else {
                    Write-Host "  ${gry}No listening TCP ports found.$rst"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '2' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: TEST HOST + PORT (TCP check, 3s timeout) ::$rst"
                Write-Host "  ${gry}Instruction: Check if a server/service port is open. Example Host: localhost  |  Port: 5432$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $tHost = (Read-Host "  Host or IP (default: localhost)").Trim()
                if ($tHost -eq '') { $tHost = 'localhost' }
                $tPort = (Read-Host "  Port number (e.g. 3000, 5173, 5432, 443)").Trim()
                Write-Host ''
                if ($tPort -match '^\d{1,5}$' -and [int]$tPort -ge 1 -and [int]$tPort -le 65535) {
                    try {
                        $tClean = ConvertTo-NetCleanHost -Value $tHost
                        Write-Host "  ${yel}Checking $tClean`:$tPort (max 3 seconds)...$rst"
                        $tIp = ''
                        try {
                            $tIp = ([System.Net.Dns]::GetHostAddresses($tClean) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1).IPAddressToString
                            if (-not $tIp) { $tIp = ([System.Net.Dns]::GetHostAddresses($tClean) | Select-Object -First 1).IPAddressToString }
                        } catch {}
                        $open = Test-TcpPortOpen -ComputerName $tClean -Port ([int]$tPort) -TimeoutMs 3000
                        $st = if ($open) { "${grn}OPEN / REACHABLE$rst" } else { "${red}CLOSED / BLOCKED / TIMEOUT$rst" }
                        Write-Host "    Result: $st  (${gry}RemoteAddress: $tIp$rst)"
                        Write-Log "TCP port check $tClean`:$tPort -> $(if ($open) { 'OPEN' } else { 'CLOSED/BLOCKED' })"
                    } catch {
                        Write-Host "  ${red}[INVALID]$rst $($_.Exception.Message)"
                    }
                } else {
                    Write-Host "  ${red}[INVALID]$rst Please enter a numeric port between 1 and 65535."
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '3' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: BATCH TCP PORT PROBE ::$rst"
                Write-Host "  ${gry}Example ports: 80,443,3000,5173,5432,8000-8010  (max 64 ports, 800 ms each)$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $bHost = (Read-Host "  Host or IP (default: localhost)").Trim()
                if ($bHost -eq '') { $bHost = 'localhost' }
                $bPorts = (Read-Host "  Ports [default: 80,443,3000,5173,5432,8000,8080,8443]").Trim()
                if ($bPorts -eq '') { $bPorts = '80,443,3000,5173,5432,8000,8080,8443' }
                Write-Host ''
                $probe = Invoke-NetBatchTcpProbe -Target $bHost -PortsText $bPorts -TimeoutMs 800 -MaxPorts 64
                Write-NetworkReport -Report $probe
                if ($probe.Ok) {
                    Write-Log "Ran batch TCP probe on $($probe.Target) ($($probe.Total) port(s), open $($probe.OpenCount))"
                } else {
                    Write-Log "Batch TCP probe on $bHost failed: $($probe.Error)"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '4' {
                Clear-Host
                Show-NetBanner
                $script:LastToolkitOutput = Show-PortScanner
                Read-Host "  Press Enter to return"
            }
            '5' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: HTTP / HTTPS PROBE ::$rst"
                Write-Host "  ${gry}Examples: https://example.com | example.com | http://192.168.100.1$rst"
                Write-Host "  ${gry}No scheme = HTTPS first, then HTTP fallback. Redirects shown, not followed. No body downloaded.$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $httpIn = (Read-Host "  URL or host (blank cancels)").Trim()
                Write-Host ''
                if ($httpIn -eq '') {
                    Write-Host "  ${gry}Cancelled.$rst"
                } else {
                    Write-Host "  ${yel}Probing $httpIn (8000 ms timeout per scheme)...$rst"
                    Write-Host ''
                    $httpReport = Invoke-NetHttpProbe -Target $httpIn -TimeoutMs 8000
                    Write-NetworkReport -Report $httpReport
                    if ($httpReport.Ok) {
                        Write-Log "Ran HTTP/HTTPS probe on $($httpReport.Target) (responses: $($httpReport.Reachable)/$($httpReport.Urls.Count))"
                    } else {
                        Write-Log "HTTP/HTTPS probe on $httpIn failed: $($httpReport.Error)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
        }
    }
}

# ==============================================================================
# NETWORK SUBMENU 3: DNS & DHCP
# ==============================================================================
function Show-NetworkDnsMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: DNS & DHCP ::$rst   ${gry}Lookups, benchmark, resolver check, switcher, DHCP lease$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'DNS Lookup (Forward / Reverse)'; Color = $cyn; Desc = '[SAFE] A/AAAA/MX/TXT/PTR + custom DNS server' },
            @{ Key = '2'; Label = 'DNS Benchmark (5 servers)';      Color = $cyn; Desc = '[SAFE] Avg reply ms: Cloudflare, Google, Quad9...' },
            @{ Key = '3'; Label = 'DNS Leak / Resolver Check';      Color = $grn; Desc = '[SAFE] Read-only: configured DNS vs resolver egress' },
            @{ Key = '4'; Label = 'Flush DNS Cache';                Color = $grn; Desc = '[SAFE] (ipconfig /flushdns)' },
            @{ Key = '5'; Label = '1-Click DNS Switcher';           Color = $pur; Desc = '[LOW RISK] Cloudflare / Google / DHCP, asks YES' },
            @{ Key = '6'; Label = 'DHCP Lease Preview';             Color = $cyn; Desc = '[SAFE] Current IPv4, gateway, DHCP state' },
            @{ Key = '7'; Label = 'DHCP Release / Renew';           Color = $red; Desc = '[BRIEFLY OFFLINE] Dry-run preview, then type YES' },
            @{ Key = 'B'; Label = 'Back to Network Center';         Color = $gry; Desc = 'Return to network workbenches' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net-dns'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: DNS LOOKUP (FORWARD / REVERSE + CUSTOM SERVER) ::$rst"
                Write-Host "  ${gry}Examples: google.com (A) | 8.8.8.8 (Auto -> PTR) | google.com MX | 1.1.1.1 server$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $dnsName = (Read-Host "  Domain or IP (blank cancels)").Trim()
                if ($dnsName -eq '') {
                    Write-Host "  ${gry}Cancelled.$rst"
                    Read-Host "  Press Enter to return"
                    break
                }
                $dnsType = (Read-Host "  Record type Auto/A/AAAA/CNAME/MX/NS/PTR/TXT/SOA [Auto]").Trim()
                if ($dnsType -eq '') { $dnsType = 'Auto' }
                $dnsServer = (Read-Host "  DNS server IP/host [blank = system resolver, e.g. 1.1.1.1]").Trim()
                Write-Host ''
                $dnsReport = Resolve-NetDnsQuery -Name $dnsName -Type $dnsType -Server $dnsServer
                Write-NetworkReport -Report $dnsReport
                if ($dnsReport.Ok) {
                    Write-Log "DNS query: $($dnsReport.Name) $($dnsReport.Type) via $($dnsReport.Server)"
                } else {
                    Write-Log "DNS query failed: $($dnsReport.Error)"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '2' {
                Clear-Host
                Show-NetBanner
                $script:LastToolkitOutput = Show-DnsBenchmarkSummary
                Read-Host "  Press Enter to return"
            }
            '3' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${gry}Querying configured DNS servers and resolver egress (read-only, may take a few seconds)...$rst"
                Write-Host ''
                $leakReport = Get-NetDnsLeakReport
                Write-NetworkReport -Report $leakReport
                if ($leakReport.Ok) {
                    Write-Log "Ran DNS leak/resolver check: $($leakReport.Summary)"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '4' {
                Clear-Host
                Show-NetBanner
                $flushReport = Invoke-NetFlushDns
                Write-NetworkReport -Report $flushReport
                if ($flushReport.Ok) { Write-Log "Flushed DNS cache" }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '5' { Invoke-DnsSwitcher }
            '6' {
                Clear-Host
                Show-NetBanner
                $dhcpPreview = Get-NetDhcpPreview
                Write-NetworkReport -Report $dhcpPreview
                Write-Log "Viewed DHCP lease preview"
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '7' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: DHCP RELEASE / RENEW ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $dhcpPreview = Get-NetDhcpPreview
                Write-NetworkReport -Report $dhcpPreview
                Write-Host ''
                Write-Host "  ${slv}Choose mode:${rst} [1] Release + Renew (recommended)  [2] Renew only  [3] Release only"
                $modePick = (Read-Host "  Mode [1/2/3, blank cancels]").Trim()
                $mode = ''
                switch ($modePick) {
                    '1' { $mode = 'Both' }
                    '2' { $mode = 'Renew' }
                    '3' { $mode = 'Release' }
                }
                Write-Host ''
                if (-not $mode) {
                    Write-Host "  ${gry}Cancelled. Nothing was changed.$rst"
                    Write-Log "DHCP release/renew cancelled before dry run"
                } else {
                    $dry = Invoke-NetDhcpLease -Mode $mode -DryRun
                    Write-NetworkReport -Report $dry
                    if ($mode -eq 'Release') {
                        Write-Host "  ${red}[WARN]$rst Release only leaves DHCP adapters without IPv4 until Renew or a reboot.$rst"
                    }
                    Write-Host ''
                    $confirm = (Read-Host "  Type YES to execute DHCP $mode (anything else cancels)").Trim().ToUpperInvariant()
                    if ($confirm -ne 'YES') {
                        Write-Host "  ${gry}Cancelled. Nothing was changed (dry run only).$rst"
                        Write-Log "DHCP $mode cancelled after dry run"
                    } else {
                        $script:NetDash = $null
                        $leaseReport = Invoke-NetDhcpLease -Mode $mode
                        Write-NetworkReport -Report $leaseReport
                        Write-Log "DHCP $mode result: $(if ($leaseReport.Ok) { 'OK' } else { 'FAILED' })"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
        }
    }
}

# ==============================================================================
# NETWORK SUBMENU 4: ADAPTERS & ROUTING
# ==============================================================================
function Show-NetworkAdaptersMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: ADAPTERS & ROUTING ::$rst   ${gry}IP info, ARP/routes, adapter restart, gateway admin, deep reset$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Quick IP Summary';               Color = $cyn; Desc = '[SAFE] (ipconfig) IPv4 & Gateway' },
            @{ Key = '2'; Label = 'Full IP & Adapter Info';         Color = $cyn; Desc = '[SAFE] (ipconfig /all) MAC & DNS' },
            @{ Key = '3'; Label = 'ARP / Routing View';             Color = $grn; Desc = '[SAFE] Neighbor cache + IPv4 routes (read-only)' },
            @{ Key = '4'; Label = 'Flush ARP Cache';                Color = $grn; Desc = '[SAFE] (arp -d *) Local IP-MAC cache' },
            @{ Key = '5'; Label = 'Restart Network Adapter';        Color = $yel; Desc = '[BRIEFLY OFFLINE] Soft reset, asks YES' },
            @{ Key = '6'; Label = 'Open Gateway Admin Page';        Color = $cyn; Desc = '[SAFE] Validated router URL, asks Y/N' },
            @{ Key = '7'; Label = 'Deep Network Reset';             Color = $red; Desc = '[DEEP RESET] Winsock + DHCP, asks YES' },
            @{ Key = 'B'; Label = 'Back to Network Center';         Color = $gry; Desc = 'Return to network workbenches' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net-adapters'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: QUICK IP SUMMARY (ipconfig) ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                & ipconfig.exe
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '2' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: FULL IP & ADAPTER INFO (ipconfig /all) ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                & ipconfig.exe /all | Select-String -Pattern "adapter|IPv4 Address|Default Gateway|DNS Servers|Physical Address|DHCP Enabled" | ForEach-Object {
                    Write-Host "  $($_.Line)"
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '3' {
                Clear-Host
                Show-NetBanner
                $arpView = Get-NetArpRouteView
                Write-NetworkReport -Report $arpView
                if ($arpView.Ok) { Write-Log "Viewed ARP/neighbor table and IPv4 routes" }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '4' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}Running: arp -d *$rst"
                Write-Host ''
                & arp.exe -d *
                Write-Host "  ${grn}[DONE]$rst Local ARP cache cleared (will rebuild automatically)."
                Write-Log "Cleared ARP cache (arp -d *)"
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '5' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: RESTART NETWORK ADAPTER ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $adapter = Get-ActiveNetAdapter
                if (-not $adapter) {
                    Write-Host "  ${red}[ERROR]$rst No active physical adapter found."
                } else {
                    Write-Host "  ${slv}Adapter :${rst} $($adapter.Name) ($($adapter.InterfaceDescription))"
                    Write-Host "  ${yel}Warning: Restarting pauses internet for a few seconds and may drop active connections.$rst"
                    Write-Host ''
                    $confirm = (Read-Host "  Type YES to restart this adapter (anything else cancels)").Trim().ToUpperInvariant()
                    if ($confirm -eq 'YES') {
                        try {
                            Restart-NetAdapter -Name $adapter.Name -ErrorAction Stop
                            $script:NetDash = $null
                            Write-Log "Restarted network adapter: $($adapter.Name)"
                            Write-Host "  ${grn}[DONE]$rst Adapter restart requested. Give it a few seconds to reconnect."
                        } catch {
                            Write-Host "  ${red}[FAIL]$rst Could not restart adapter: $($_.Exception.Message)"
                            Write-Log "Adapter restart failed ($($adapter.Name)): $($_.Exception.Message)"
                        }
                    } else {
                        Write-Host "  ${gry}Cancelled. Adapter was not restarted.$rst"
                        Write-Log "Adapter restart cancelled ($($adapter.Name))"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '6' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: OPEN GATEWAY ADMIN PAGE ::$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $gwInfo = Get-NetDefaultGatewayInfo
                $defaultGw = if ($gwInfo) { [string]$gwInfo.NextHop } else { '' }
                if ($defaultGw) {
                    Write-Host "  ${slv}Detected :${rst} $defaultGw ($($gwInfo.InterfaceAlias))"
                } else {
                    Write-Host "  ${yel}[INFO]$rst No default IPv4 gateway detected. You can still type a gateway IP."
                }
                $gwIn = (Read-Host "  Gateway IPv4 [default: $(if ($defaultGw) { $defaultGw } else { 'none' })]").Trim()
                if ($gwIn -eq '') { $gwIn = $defaultGw }
                Write-Host ''
                if (-not $gwIn) {
                    Write-Host "  ${red}[ERROR]$rst No gateway address to open."
                } else {
                    try {
                        $url = Get-NetGatewayAdminUrl -Gateway $gwIn
                        Write-Host "  ${slv}URL:${rst} $url"
                        $openAns = (Read-Host "  Open this page in your default browser? [Y/N]").Trim().ToUpperInvariant()
                        if ($openAns -eq 'Y' -or $openAns -eq 'YES') {
                            $gwReport = Open-NetGatewayAdminPage -Gateway $gwIn
                            Write-NetworkReport -Report $gwReport
                            if ($gwReport.Ok) { Write-Log "Opened gateway admin page: $($gwReport.Url)" }
                        } else {
                            Write-Host "  ${gry}Cancelled. No browser opened.$rst"
                        }
                    } catch {
                        Write-Host "  ${red}[INVALID]$rst $($_.Exception.Message)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '7' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${red}:: DEEP NETWORK RESET (Winsock + DHCP release/renew) ::$rst"
                Write-Host "  ${gry}Warning: Disconnects internet briefly. Use only when the connection is stuck or bugged.$rst"
                Write-Host "  ${gry}Steps: netsh winsock reset, then ipconfig /release + /renew. Restart PC if issues persist.$rst"
                Write-Host ''
                $confirm = (Read-Host "  Type YES to run the deep reset (anything else cancels)").Trim().ToUpperInvariant()
                if ($confirm -ne 'YES') {
                    Write-Host "  ${gry}Cancelled. Nothing was changed.$rst"
                    Write-Log "Deep network reset cancelled"
                } else {
                    try {
                        $out = (& netsh.exe winsock reset 2>&1 | Out-String).Trim()
                        $code = $LASTEXITCODE
                        if ($code -eq 0) {
                            Write-Host "  ${grn}[OK]$rst Winsock catalog reset requested."
                        } else {
                            Write-Host "  ${red}[FAIL]$rst netsh winsock reset exited with code $code."
                            if ($out) { Write-Host "  ${gry}$($out -replace '\s+', ' ')$rst" }
                        }
                        Write-Log "Deep network reset: netsh winsock reset exit=$code"
                        $leaseReport = Invoke-NetDhcpLease -Mode Both
                        Write-NetworkReport -Report $leaseReport
                        Write-Log "Deep network reset: DHCP release/renew $(if ($leaseReport.Ok) { 'OK' } else { 'FAILED' })"
                        $script:NetDash = $null
                        Write-Host ''
                        Write-Host "  ${grn}[DONE]$rst Deep reset finished. Restart your PC if network issues persist."
                    } catch {
                        Write-Host "  ${red}[FAIL]$rst Deep network reset failed: $($_.Exception.Message)"
                        Write-Log "Deep network reset failed: $($_.Exception.Message)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
        }
    }
}

# ==============================================================================
# NETWORK SUBMENU 5: DIAGNOSTICS & CALCULATORS
# ==============================================================================
function Show-NetworkDiagMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: DIAGNOSTICS & CALCULATORS ::$rst   ${gry}Health, Wi-Fi, speed, proxy, snapshot, subnet, MAC, cheatsheet$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Network Health Card';          Color = $grn; Desc = '[SAFE] PASS/FAIL gateway+DNS+TCP+link' },
            @{ Key = '2'; Label = 'Wi-Fi Link Quality';           Color = $cyn; Desc = '[SAFE] Signal %, band, channel, rates' },
            @{ Key = '3'; Label = 'Internet Speed Test';          Color = $cyn; Desc = '[SAFE] Cloudflare download Mbps' },
            @{ Key = '4'; Label = 'Proxy Configuration';          Color = $cyn; Desc = '[SAFE] WinHTTP + user proxy check' },
            @{ Key = '5'; Label = 'Network Deep Snapshot';        Color = $cyn; Desc = '[SAFE] WLAN/routes/ARP/proxy dump' },
            @{ Key = '6'; Label = 'Subnet / IP Calculator';       Color = $cyn; Desc = '[SAFE] CIDR, mask, host range, broadcast' },
            @{ Key = '7'; Label = 'MAC Vendor Lookup (Offline)';  Color = $cyn; Desc = '[SAFE] OUI prefix + vendor, no API call' },
            @{ Key = '8'; Label = 'Open Network Cheatsheet';      Color = $pur; Desc = '[SAFE] Full command reference list' },
            @{ Key = 'B'; Label = 'Back to Network Center';       Color = $gry; Desc = 'Return to network workbenches' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net-diag'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' { $script:LastToolkitOutput = Show-NetworkHealthCard; Read-Host "  Press Enter to return" }
            '2' { $script:LastToolkitOutput = Show-WifiLinkSummary; Read-Host "  Press Enter to return" }
            '3' { $script:LastToolkitOutput = Show-DownloadSpeedTest; Read-Host "  Press Enter to return" }
            '4' { $script:LastToolkitOutput = Show-ProxySummary; Read-Host "  Press Enter to return" }
            '5' { $script:LastToolkitOutput = Show-NetworkDeepSnapshot; Read-Host "  Press Enter to return" }
            '6' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: SUBNET / IP CALCULATOR (IPv4) ::$rst"
                Write-Host "  ${gry}Examples: 192.168.1.10/24 | 10.0.0.4/30 | 192.168.1.10 255.255.255.0$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $cidrIn = (Read-Host "  CIDR or IP + mask (blank cancels)").Trim()
                Write-Host ''
                if ($cidrIn -eq '') {
                    Write-Host "  ${gry}Cancelled.$rst"
                } else {
                    $subnetReport = Get-NetSubnetInfo -Cidr $cidrIn
                    Write-NetworkReport -Report $subnetReport
                    if ($subnetReport.Ok) {
                        Write-Log "Subnet calculator: $($subnetReport.Input) -> $($subnetReport.Cidr)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '7' {
                Clear-Host
                Show-NetBanner
                Write-Host "  ${cyn}:: MAC VENDOR LOOKUP (OFFLINE OUI TABLE) ::$rst"
                Write-Host "  ${gry}Examples: B8-27-EB-12-34-56 | 00:1A:2B:3C:4D:5E | 001122334455$rst"
                Write-Host "  ${gry}Uses the bundled curated OUI subset in Config\oui-vendors.json. No online API call.$rst"
                Write-Host "  ${gry}------------------------------------------------------------------------------------------$rst"
                $macIn = (Read-Host "  MAC address (blank cancels)").Trim()
                Write-Host ''
                if ($macIn -eq '') {
                    Write-Host "  ${gry}Cancelled.$rst"
                } else {
                    try {
                        $macInfo = Get-NetMacVendor -MacAddress $macIn
                        $lines = @(
                            ':: MAC VENDOR LOOKUP (OFFLINE OUI TABLE) ::',
                            "  MAC address : $($macInfo.Input)",
                            "  Normalized  : $($macInfo.Normalized)",
                            "  OUI prefix  : $($macInfo.Oui)",
                            "  Vendor      : $($macInfo.Vendor)",
                            "  Address type: $(if ($macInfo.LocallyAdministered) { 'Locally administered (randomized/private)' } else { 'Globally unique (burned-in)' })"
                        )
                        if ($macInfo.Known) {
                            $lines += '[INFO] Matched the offline OUI vendor table. No network lookup was made.'
                        } else {
                            $lines += '[INFO] Prefix is not in the curated offline subset. It may be a small vendor or a randomized MAC.'
                        }
                        $macReport = [pscustomobject]@{ Ok = $true; Lines = @($lines); Error = '' }
                        Write-NetworkReport -Report $macReport
                        Write-Log "MAC vendor lookup: $($macInfo.Oui) -> $($macInfo.Vendor)"
                    } catch {
                        Write-Host "  ${red}[INVALID]$rst $($_.Exception.Message)"
                    }
                }
                Write-Host ''
                Read-Host "  Press Enter to return"
            }
            '8' { Show-NetworkCheatsheet }
        }
    }
}

function Show-NetworkMenu {
    while ($true) {
        $header = {
            Show-NetBanner
            Write-Host "  ${cyn}:: NETWORK & PING CENTER ::$rst   ${gry}Five workbenches: ping/trace, ports/HTTP, DNS/DHCP, adapters, diagnostics$rst"
            Write-Host ''
        }

        $items = @(
            @{ Key = '1'; Label = 'Ping & Trace';                Color = $grn; Desc = '[SAFE] Quick/batch ping, live traceroute, MTU discovery' },
            @{ Key = '2'; Label = 'Ports & HTTP';                Color = $cyn; Desc = '[SAFE] TCP port probe, scanner, HTTP/HTTPS probe' },
            @{ Key = '3'; Label = 'DNS & DHCP';                  Color = $pur; Desc = '[SAFE] Lookups, leak check, benchmark, switcher, DHCP' },
            @{ Key = '4'; Label = 'Adapters & Routing';          Color = $yel; Desc = '[SAFE] IP info, ARP/routes, gateway page, adapter reset' },
            @{ Key = '5'; Label = 'Diagnostics & Calculators';   Color = $cyn; Desc = '[SAFE] Health, Wi-Fi, speed, proxy, subnet, MAC lookup' },
            @{ Key = 'B'; Label = 'Back to Hub';                 Color = $gry; Desc = 'Return to RIGKIT main menu' }
        )

        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'net'
        switch ($opt) {
            'BACK' { return }
            'B' { return }
            '1' { Show-NetworkPingMenu }
            '2' { Show-NetworkPortsMenu }
            '3' { Show-NetworkDnsMenu }
            '4' { Show-NetworkAdaptersMenu }
            '5' { Show-NetworkDiagMenu }
        }
    }
}

# ==============================================================================
# MORE TOOLS SUBMENU (arrow-key, launched from modules menu item [9])
# ==============================================================================
function Show-MoreToolsMenu {
    while ($true) {
        $themeName = $script:ActiveTheme
        $snd = if ($script:FinishSoundEnabled) { 'ON' } else { 'OFF' }
        $header = {
            Show-ToolsBanner
            Write-Host "  ${cyn}:: MORE TOOLS ::$rst   ${gry}Battery, updates and UI options$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = 'J'; Label = 'Battery Report';                   Color = $cyn; Desc = '[SAFE] Charge, status + HTML report to Logs/' },
            @{ Key = 'A'; Label = 'Windows Update Status';            Color = $cyn; Desc = '[SAFE] Update services, last patches, reboot' },
            @{ Key = '5'; Label = 'Copy Last Output to Clipboard';    Color = $pur; Desc = 'Copy the last tool result text' },
            @{ Key = '6'; Label = "Toggle Theme (Now: $themeName)";   Color = $pur; Desc = 'Switch Default / Amber palette (saved)' },
            @{ Key = '7'; Label = "Toggle Finish Sound (Now: $snd)";  Color = $pur; Desc = 'Beep after tools complete (saved)' },
            @{ Key = 'L'; Label = 'Back to Tools';                    Color = $gry; Desc = 'Return to System Health & Tools' }
        )
        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'moretools'
        switch ($opt) {
            'BACK' { return }
            'L'    { return }
            'J' { $script:LastToolkitOutput = Show-BatteryReport }
            'A' { $script:LastToolkitOutput = Show-WindowsUpdateSummary }
            '5' {
                if ([string]::IsNullOrWhiteSpace($script:LastToolkitOutput)) {
                    Write-Host "  ${yel}[INFO]$rst No output yet. Run a tool first (for example Quick Health Check K)."
                } else {
                    try {
                        Set-Clipboard -Value $script:LastToolkitOutput -ErrorAction Stop
                        Write-Host "  ${grn}[OK]$rst Last output copied to clipboard ($($script:LastToolkitOutput.Length) chars)."
                    } catch {
                        try {
                            $script:LastToolkitOutput | clip.exe
                            Write-Host "  ${grn}[OK]$rst Last output copied to clipboard (clip.exe)."
                        } catch {
                            Write-Host "  ${red}[FAIL]$rst Could not copy to clipboard."
                        }
                    }
                }
            }
            '6' {
                $msg = Switch-ToolkitTheme
                Write-Host "  $grn$msg$rst"
            }
            '7' {
                $msg = Switch-FinishSound
                Write-Host "  $grn$msg$rst"
            }
        }
        if ($script:FinishSoundEnabled -and $opt -notin @('BACK', 'L')) { Invoke-FinishSound }
        Read-Host "  Press Enter to return to More Tools"
    }
}

# ==============================================================================
# RC4 MODULES SUBMENU (arrow-key, launched from hub item [6])
# ==============================================================================
function Show-ToolkitModulesMenu {
    while ($true) {
        $header = {
            Show-ToolsBanner
            Write-Host "  ${cyn}:: SYSTEM HEALTH & TOOLS (v4.1.0 Modules) ::$rst   ${gry}Read-only checks + guarded actions$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = 'K'; Label = 'Quick Health Check (All)';        Color = $grn; Desc = '[SAFE] One summary: Network, Security, Reboot, Time, Disk, RAM' },
            @{ Key = 'E'; Label = 'Event Viewer Errors (24h)';        Color = $yel; Desc = '[SAFE] Critical/Error summary' },
            @{ Key = 'S'; Label = 'Startup Manager (Basic)';          Color = $yel; Desc = '[LOW RISK] List startup; disable HKCU with backup' },
            @{ Key = 'V'; Label = 'Auto Services Health';             Color = $cyn; Desc = '[SAFE] Automatic services not running' },
            @{ Key = 'C'; Label = 'Crash Dumps & BugChecks (30d)';    Color = $yel; Desc = '[SAFE] Minidumps, WER, Kernel-Power 41' },
            @{ Key = 'F'; Label = 'Firewall / SecureBoot / Defender'; Color = $grn; Desc = '[SAFE] Security posture card' },
            @{ Key = 'M'; Label = 'Time Sync (W32Time)';              Color = $cyn; Desc = '[SAFE] Service + source status' },
            @{ Key = 'R'; Label = 'Guided DISM -> SFC Repair';         Color = $red; Desc = '[DEEP RESET] Dry-run default, YES to run' },
            @{ Key = 'D'; Label = 'Disk Health (85% Warn)';            Color = $grn; Desc = '[SAFE] Drive usage thresholds' },
            @{ Key = 'Y'; Label = 'Privacy Quick Toggles';             Color = $pur; Desc = '[LOW RISK] Auto-backup + undo' },
            @{ Key = 'X'; Label = 'Export Redacted Report';            Color = $pur; Desc = '[SAFE] Save masked report to Logs/' },
            @{ Key = 'U'; Label = 'Check for Updates (Read-only)';      Color = $cyn; Desc = '[SAFE] Compare local version with GitHub latest release' },
            @{ Key = '9'; Label = 'More Tools (Battery, Updates...)';   Color = $cyn; Desc = 'Battery report, Windows Update, startup, UI options' },
            @{ Key = 'Q'; Label = 'Quit to Desktop'; Color = $red; Desc = 'Close RIGKIT (Alt+F4 works too)' },
            @{ Key = 'L'; Label = 'Back to Hub';   Color = $gry; Desc = 'Return to main menu' }
        )
        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'tools'
        switch ($opt) {
            'BACK' { return }
            'L'    { return }
            'Q'    { exit }
            'K' { $script:LastToolkitOutput = Show-HealthOverviewSummary }
            'E' { $script:LastToolkitOutput = Show-EventErrorSummary }
            'S' { $script:LastToolkitOutput = Show-StartupManager }
            'V' { $script:LastToolkitOutput = Show-AutoServiceHealth }
            'C' { $script:LastToolkitOutput = Show-CrashDumpSummary }
            'F' { $script:LastToolkitOutput = Show-SecurityPostureSummary }
            'M' { $script:LastToolkitOutput = Show-TimeSyncSummary }
            'R' { $script:LastToolkitOutput = Invoke-GuidedRepairMenu }
            'D' { $script:LastToolkitOutput = Show-DiskHealthSummary }
            'Y' { $script:LastToolkitOutput = Show-PrivacyToggleMenu }
            'X' { $script:LastToolkitOutput = Export-RedactedToolkitBundle -LastOutput $script:LastToolkitOutput }
            'U' { $script:LastToolkitOutput = Show-RigKitUpdateCheck -PromptOpen }
            '9' { Show-MoreToolsMenu }
        }
        if ($script:FinishSoundEnabled -and $opt -notin @('BACK', 'L', 'Q', '9')) { Invoke-FinishSound }
        Read-Host "  Press Enter to return to modules menu"
    }
}

# ==============================================================================
# LEGACY HUB LOOP (ARROW-KEY NAVIGATION) - wrapped as function for v3 menu [L]
# ==============================================================================
function Start-LegacyToolkitHub {
while ($true) {
    if ($gpuMatched) {
        $curLod = (Get-ItemProperty -Path $umdPs -Name LodAdj -ErrorAction SilentlyContinue).LodAdj
        $lodBadge = if (-not $curLod) { "$grn[STOCK]$rst" } else { "$red[LodAdj: $curLod]$rst" }
    } elseif ($gpuVendor -eq 'AMD') {
        $lodBadge = "$red[NO AMD UMD]$rst"
    } else {
        $lodBadge = "$gry[N/A on $gpuVendor]$rst"
    }

    $header = {
        Show-HubBanner
        Write-Host "  ${gry}v4.1.0  -  Universal PC Toolkit  |  AMD / NVIDIA / Intel / Generic  |  Created by ${wht}Master J$rst"
        Write-Host "  ${slv}GPU:$rst ${wht}$gpuName$rst $vendorTag ${gry}[$slotLabel]$rst   ${slv}Profile:$rst $lodBadge"
        Write-Host ''
    }

    $items = @(
        @{ Key = '1'; Label = 'SYSTEM & DIAGNOSTICS';    Color = $cyn; Desc = 'CPU/RAM, 1s Live Monitor, Storage & Export' },
        @{ Key = '2'; Label = 'GPU TWEAKS & LOW-SPEC';   Color = $yel; Desc = 'Low-Spec Mode (all GPUs) + AMD UMD Profiles' },
        @{ Key = '3'; Label = 'CLEANER & ORGANIZER';     Color = $grn; Desc = 'Temp, Shader, Recycle Bin & Downloads Sort' },
        @{ Key = '4'; Label = 'BACKUP & SAFETY VAULT';   Color = $yel; Desc = 'Sanity Check, .reg Backups, Restore & Logs' },
        @{ Key = '5'; Label = 'NETWORK & PING CENTER';   Color = $pur; Desc = '1-Click Commands, DNS Switch & Cheatsheet' },
        @{ Key = '6'; Label = 'SYSTEM HEALTH & TOOLS';   Color = $cyn; Desc = 'v4 Modules: Health, Security, Privacy, Repair' },
        @{ Key = '7'; Label = 'DEBLOAT & APPS';          Color = $red; Desc = 'Native Appx allowlist remover, Safe profile, preview first' },
        @{ Key = 'U'; Label = 'CHECK FOR UPDATES';       Color = $cyn; Desc = 'Read-only GitHub latest release check (no auto-download)' },
        @{ Key = 'Q'; Label = 'Quit Toolkit';            Color = $red; Desc = 'Close RIGKIT (Alt+F4 also works)' },
        @{ Key = '0'; Label = 'Exit Toolkit';            Color = $gry; Desc = 'Close RIGKIT' }
    )

    $choice = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'hub'
    switch ($choice) {
        'BACK' { exit }
        '0' { exit }
        'Q' { exit }
        '1' { Show-DiagnosticsMenu }
        '2' { Show-GpuTweaksMenu }
        '3' { Show-CleanerMenu }
        '4' { Show-VaultMenu }
        '5' { Show-NetworkMenu }
        '6' { Show-ToolkitModulesMenu }
        '7' { Show-DebloatMenu }
        'U' { Show-RigKitUpdateCheck -PromptOpen | Out-Null; Read-Host "  Press Enter to return" }
    }
}
}


# ==============================================================================
# COMMAND-LINE MODE (no menu, no window changes)
# ==============================================================================
if ($script:CliMode) {
    $script:LastToolkitOutput = ''
    try {
        if ($Help) {
            Write-Output 'RIGKIT v4.1.0 - command-line flags'
            Write-Output ''
            Write-Output '  powershell -ExecutionPolicy Bypass -File RigKit.ps1 [flag]'
            Write-Output ''
            Write-Output '    -Help     Show this help'
            Write-Output '    -Detect   Hardware detection + capability map (any vendor)'
            Write-Output '    -GameScan [path]  Read-only Clay Potato game scan (optional .exe or folder)'
            Write-Output '    -CheckUpdate  Read-only GitHub latest release check (no download or install)'
            Write-Output '    -Json     With -Detect, -GameScan, or -CheckUpdate: machine-readable JSON output'
            Write-Output '    -Health   Full health check (all modules)'
            Write-Output '    -NetTest  Network PASS/FAIL card'
            Write-Output '    -Export   Save masked health report to Logs\'
            Write-Output '    -History  Last 20 activity log lines'
            Write-Output ''
            Write-Output '  Flags can be combined: -Health -Export saves the full report.'
            Write-Output '  -Detect -Json prints the hardware JSON used by GUI / web front-ends.'
            Write-Output '  -GameScan [path] -Json prints read-only PE offsets and feature availability for Clay Potato Lab.'
            Write-Output '  -CheckUpdate queries the public GitHub latest release once; it never downloads or installs anything.'
            Write-Output ''
            Write-Output '  RIGKIT v4.1.0 - Created by Master J.'
            exit 0
        }
        if ($CheckUpdate) {
            $upd = Get-RigKitUpdateCheck
            if ($Json) {
                Write-Output ($upd | ConvertTo-Json -Depth 6)
            } else {
                Write-Output (Format-RigKitUpdateCheck -Result $upd)
            }
            exit 0
        }
        if ($GameScan) {
            if ([string]::IsNullOrWhiteSpace($ScanPath)) {
                $clayScanReport = Get-ClayPotatoGameScan
            } else {
                $clayScanReport = Get-ClayPotatoGameScan -Path $ScanPath
            }
            if ($Json) {
                Write-Output ($clayScanReport | ConvertTo-Json -Depth 14)
            } else {
                Write-Output (Format-ClayPotatoGameScanReport -Report $clayScanReport)
            }
            exit 0
        }
        if ($Detect) {
            if ($Json) { Write-Output (ConvertTo-RigKitHardwareJson -Hw $rigkitHw) }
            else       { Write-Output (Format-RigKitHardwareReport -Hw $rigkitHw) }
            exit 0
        }
        if ($Health) {
            $report = Get-HealthOverviewSummary -Detailed
            Write-Output $report
            $script:LastToolkitOutput = $report
        }
        if ($NetTest) {
            $net = Invoke-NetworkHealthCard
            Write-Output $net
            if ($script:LastToolkitOutput) { $script:LastToolkitOutput = $script:LastToolkitOutput + [Environment]::NewLine + $net }
            else { $script:LastToolkitOutput = $net }
        }
        if ($Export) {
            $file = Export-RedactedToolkitBundle -LastOutput $script:LastToolkitOutput
            Write-Output "Report saved: $file"
        }
        if ($History) {
            Write-Output ':: RECENT ACTIVITY LOG (last 20) ::'
            if (Test-Path $LogFile) {
                Get-Content -Path $LogFile -Tail 20 | ForEach-Object { Write-Output $_ }
            } else {
                Write-Output 'No log entries yet.'
            }
        }
        exit 0
    } catch {
        Write-Output "CLI ERROR: $($_.Exception.Message)"
        exit 1
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Start-LegacyToolkitHub
}
