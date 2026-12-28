# Modules/LowSpec/Actions/Visuals.ps1 - vendor-neutral Windows visual effects toggles
# Same Settings switches as Personalization > Transparency and Accessibility >
# Visual effects, just applied together. Reversible through the LowSpec backup.

function Get-LowSpecVisualsActions {
    return @(
        @{
            Id      = 'visuals.reduce'
            Module  = 'Visuals'
            Label   = 'Transparency + animations off'
            Effect  = 'Lighter UI, less DWM/GPU load'
            Risk    = 'low'
            Ops     = @(
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'EnableTransparency'; Kind = 'DWord'; Value = 0 }
                @{ Path = 'HKCU:\Control Panel\Desktop\WindowMetrics'; Name = 'MinAnimate'; Kind = 'String'; Value = '0' }
                @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAnimations'; Kind = 'DWord'; Value = 0 }
            )
        }
    )
}
