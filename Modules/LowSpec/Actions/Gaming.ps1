# Modules/LowSpec/Actions/Gaming.ps1 - vendor-neutral gaming-related Windows toggles
# Every action is a plain list of registry ops. The LowSpec engine snapshots the
# current value before writing so [U] Undo can restore it. Works on any GPU.

function Get-LowSpecGamingActions {
    return @(
        @{
            Id      = 'gaming.gamedvr_off'
            Module  = 'Gaming'
            Label   = 'Game DVR off'
            Effect  = 'Stops background recording; frees CPU/GPU'
            Risk    = 'low'
            Ops     = @(
                @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_Enabled'; Kind = 'DWord'; Value = 0 }
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'AppCaptureEnabled'; Kind = 'DWord'; Value = 0 }
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'HistoricalCaptureEnabled'; Kind = 'DWord'; Value = 0 }
            )
        }
        @{
            Id      = 'gaming.gamemode_on'
            Module  = 'Gaming'
            Label   = 'Game Mode on'
            Effect  = 'Gives the running game CPU/GPU priority'
            Risk    = 'low'
            Ops     = @(
                @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AllowAutoGameMode'; Kind = 'DWord'; Value = 1 }
                @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AutoGameModeEnabled'; Kind = 'DWord'; Value = 1 }
            )
        }
        @{
            Id      = 'gaming.hags_on'
            Module  = 'Gaming'
            Label   = 'HAGS (Hardware GPU Scheduling)'
            Effect  = 'Lower latency, needs reboot; may be unstable on old drivers'
            Risk    = 'medium'
            Mode    = 'ask'
            Needs   = @{ MinBuild = 19041 }
            Ops     = @(
                @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'HwSchMode'; Kind = 'DWord'; Value = 2 }
            )
        }
        @{
            Id      = 'gaming.fso_off'
            Module  = 'Gaming'
            Label   = 'Fullscreen Optimization FIX'
            Effect  = 'Disables fullscreen optimizations for games; restart games to apply'
            Risk    = 'low'
            Ops     = @(
                @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_FSEBehavior'; Kind = 'DWord'; Value = 2 }
                @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_FSEBehaviorMode'; Kind = 'DWord'; Value = 2 }
                @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_HonorUserFSEBehaviorMode'; Kind = 'DWord'; Value = 1 }
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'GameDVR_DXGIHonorFSEWindowsCompatible'; Kind = 'DWord'; Value = 1 }
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'GameDVR_EFSEFeatureFlags'; Kind = 'DWord'; Value = 0 }
            )
        }
    )
}
