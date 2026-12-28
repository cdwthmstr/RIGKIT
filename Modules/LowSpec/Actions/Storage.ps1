# Modules/LowSpec/Actions/Storage.ps1 - temp + shader cache cleanup (not reversible)
# Uses the vendor-neutral CacheTargets discovered by Core\Detect.ps1 (AMD DxCache,
# NVIDIA DXCache/GLCache/NV_Cache, Intel ShaderCache) plus D3DSCache. Only folders
# that exist on this PC are cleaned, and only safe prefixes are ever touched.

function Get-LowSpecCleanTargets {
    $list = New-Object System.Collections.Generic.List[object]
    if ($env:TEMP) { $list.Add(@{ Label = 'User Temp'; Path = $env:TEMP }) }
    if ($env:LOCALAPPDATA) { $list.Add(@{ Label = 'D3DSCache'; Path = (Join-Path $env:LOCALAPPDATA 'D3DSCache') }) }
    if ($script:RigKitHw -and $script:RigKitHw.CacheTargets) {
        foreach ($ct in @($script:RigKitHw.CacheTargets)) {
            if (-not $ct.Path) { continue }
            $dup = $false
            foreach ($x in $list) { if ($x.Path -ieq $ct.Path) { $dup = $true; break } }
            if (-not $dup) { $list.Add(@{ Label = $ct.Label; Path = $ct.Path }) }
        }
    }
    return @($list.ToArray())
}

function Get-LowSpecCleanPreview {
    $bits = @()
    foreach ($t in Get-LowSpecCleanTargets) {
        if ($t.Path -and (Test-Path -LiteralPath $t.Path)) {
            $mb = 0
            if (Get-Command Get-FolderSizeMB -ErrorAction SilentlyContinue) { $mb = Get-FolderSizeMB -Path $t.Path }
            $bits += "$($t.Label) ($mb MB)"
        }
    }
    if ($bits.Count -eq 0) { return 'no cache/temp folders found' }
    return ($bits -join ', ')
}

function Invoke-LowSpecStorageApply {
    $freedTotal = 0.0
    foreach ($t in Get-LowSpecCleanTargets) {
        if (-not $t.Path -or -not (Test-Path -LiteralPath $t.Path)) { continue }
        if (Get-Command Clear-FolderSafe -ErrorAction SilentlyContinue) {
            $f = Clear-FolderSafe -Path $t.Path -Label $t.Label
            if ($f) { $freedTotal += [double]$f }
        } else {
            # Fallback when the engine is tested outside RigKit.ps1
            $full = [System.IO.Path]::GetFullPath($t.Path).TrimEnd('\')
            $okPrefix = $false
            foreach ($prefix in @($env:TEMP, $env:LOCALAPPDATA)) {
                if ($prefix -and $full.StartsWith([System.IO.Path]::GetFullPath($prefix).TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) { $okPrefix = $true }
            }
            if (-not $okPrefix) { continue }
            Get-ChildItem -LiteralPath $t.Path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    return [math]::Round($freedTotal, 1)
}
