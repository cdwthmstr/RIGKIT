# Modules/LowSpec/Actions/Background.ps1 - vendor-neutral background apps toggle
# Same switch as Settings > Apps > Installed apps > Background apps permissions
# ("Let apps run in the background" = Off). Reversible through LowSpec backup.

function Get-LowSpecBackgroundActions {
    return @(
        @{
            Id      = 'background.apps_off'
            Module  = 'Background'
            Label   = 'Background apps off'
            Effect  = 'Stops UWP apps running in background, saves RAM'
            Risk    = 'low'
            Ops     = @(
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'; Name = 'GlobalUserDisabled'; Kind = 'DWord'; Value = 1 }
            )
        }
    )
}
