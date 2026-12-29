# Uninstall PowerShell 7 MinISE (per-user + legacy MinISE and Program Files detection)
# Copyright (c) 2026 coworkom
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.

param(
    [switch]$KeepData,
    [switch]$Force,
    [switch]$PauseOnExit
)

$miDir        = Join-Path $env:LOCALAPPDATA "MinISE"
$miOldDir     = Join-Path $env:LOCALAPPDATA "MiniISE7"
$miRegPath    = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MinISE"
$miStartDir   = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
$miDeskLnk    = Join-Path ([Environment]::GetFolderPath("Desktop")) "MinISE.lnk"
$miStartLnk   = Join-Path $miStartDir "MinISE.lnk"
$miPinnedLnk  = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\MinISE.lnk"
$miAppFiles   = @("MinISE.ps1", "ICSharpCode.AvalonEdit.dll", "MinISE.ico", "Install-PS7.ps1", "uninstall.ps1")
$miAppDirs    = @("Updates")
$miLegacyDir  = Join-Path $env:ProgramFiles "PowerShell\7\Modules\MinISE"
$miLegacyLnks = @()

function Wait-MiClose {
    if ($PauseOnExit -and -not $Force) {
        [void](Read-Host "Press Enter to close")
    }
}

# Detect any global shortcuts pointing to the legacy Program Files folder
$miWshLeg = New-Object -ComObject WScript.Shell
foreach ($cand in @(
    (Join-Path ([Environment]::GetFolderPath("CommonDesktopDirectory")) "MinISE.lnk"),
    (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\MinISE.lnk")
)) {
    if (Test-Path -LiteralPath $cand -PathType Leaf) {
        try {
            $sc = $miWshLeg.CreateShortcut($cand)
            if (($sc.TargetPath + " " + $sc.Arguments) -match 'Modules[\\/]+MinISE') {
                $miLegacyLnks += $cand
            }
        } catch { }
    }
}

Write-Host "=== Uninstalling MinISE ===" -ForegroundColor Cyan

# 1. Check if there is anything to uninstall
$hasDir       = Test-Path -LiteralPath $miDir -PathType Container
$hasOldDir    = Test-Path -LiteralPath $miOldDir -PathType Container
$hasDeskLnk   = Test-Path -LiteralPath $miDeskLnk -PathType Leaf
$hasStartLnk  = Test-Path -LiteralPath $miStartLnk -PathType Leaf
$hasReg       = Test-Path -LiteralPath $miRegPath
$hasLegacyDir = Test-Path -LiteralPath $miLegacyDir -PathType Container
$hasLegacy    = $hasLegacyDir -or ($miLegacyLnks.Count -gt 0)

if (-not $hasDir -and -not $hasOldDir -and -not $hasDeskLnk -and -not $hasStartLnk -and -not $hasReg -and -not $hasLegacy) {
    Write-Host "[OK] No MinISE installation detected." -ForegroundColor Green
    if (Test-Path -LiteralPath $miPinnedLnk -PathType Leaf) {
        Write-Warning "A pinned taskbar shortcut remains: right-click > Unpin from taskbar."
    }
    Wait-MiClose
    return
}

# 2. Global confirmation (unless -Force)
if (-not $Force) {
    Write-Host "Targets:"
    if ($hasDir)       { Write-Host "  - Folder    : $miDir" }
    if ($hasOldDir)    { Write-Host "  - Legacy    : $miOldDir (optional removal)" }
    if ($hasDeskLnk)   { Write-Host "  - Shortcut  : $miDeskLnk" }
    if ($hasStartLnk)  { Write-Host "  - Shortcut  : $miStartLnk" }
    if ($hasReg)       { Write-Host "  - Registry  : $miRegPath" }
    if ($hasLegacyDir) { Write-Host "  - Legacy    : $miLegacyDir (optional removal if Admin)" }
    foreach ($l in $miLegacyLnks) { Write-Host "  - Legacy    : $l" }

    $ans = Read-Host "Continue uninstallation? (y/N)"
    if ($ans -notmatch '^(y|yes)$') {
        Write-Host "[...] Uninstallation canceled." -ForegroundColor Yellow
        Wait-MiClose
        return
    }
}

# 3. Close any running instance launched from MinISE or MiniISE7 (otherwise the DLL remains locked)
$miProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ProcessId -ne $PID -and
    $_.Name -match '^(pwsh|powershell)\.exe$' -and
    $_.CommandLine -and
    ($_.CommandLine -match '(?:MinISE|MiniISE7)[\\/]+MinISE\.ps1')
})

if ($miProcs.Count -gt 0) {
    Write-Host "[...] Running MinISE instance(s) detected (PID: $($miProcs.ProcessId -join ', '))." -ForegroundColor Yellow
    $stopIt = $Force
    if (-not $stopIt) {
        $ansStop = Read-Host "Close these instances now? (y/N)"
        $stopIt = ($ansStop -match '^(y|yes)$')
    }
    if ($stopIt) {
        foreach ($p in $miProcs) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 500
        Write-Host "[OK] Instance(s) closed." -ForegroundColor Green
    } else {
        Write-Warning "Close MinISE manually, then re-run this script."
        Wait-MiClose
        return
    }
}

# 4. Leave MinISE or MiniISE7 if the current directory points there (prevents deletion locks)
$loc = Get-Location
if ($loc.Provider -and $loc.Provider.Name -eq "FileSystem") {
    $miCurNorm = $loc.ProviderPath.TrimEnd('\')
    foreach ($dirToLeave in @($miDir, $miOldDir)) {
        $norm = $dirToLeave.TrimEnd('\')
        if ($miCurNorm.Equals($norm, [System.StringComparison]::OrdinalIgnoreCase) -or
            $miCurNorm.StartsWith("$norm\", [System.StringComparison]::OrdinalIgnoreCase)) {
            Set-Location -LiteralPath $env:TEMP
            break
        }
    }
}

# 5. Remove user shortcuts (Desktop + Start Menu)
foreach ($lnk in @($miDeskLnk, $miStartLnk)) {
    if (Test-Path -LiteralPath $lnk -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $lnk -Force -ErrorAction Stop
            Write-Host "[OK] Shortcut removed: $lnk" -ForegroundColor Green
        } catch {
            Write-Warning "Could not remove ${lnk}: $($_.Exception.Message)"
        }
    }
}

if (Test-Path -LiteralPath $miPinnedLnk -PathType Leaf) {
    Write-Warning "Pinned taskbar shortcut detected: right-click > Unpin from taskbar."
}

# 6. Clean up application files (including uninstall.ps1) and the Updates folder
if ($hasDir) {
    foreach ($f in $miAppFiles) {
        $full = Join-Path $miDir $f
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            try {
                Remove-Item -LiteralPath $full -Force -ErrorAction Stop
                Write-Host "[OK] Removed: $f" -ForegroundColor Green
            } catch {
                Write-Warning "Could not remove ${full}: $($_.Exception.Message)"
            }
        }
    }

    Get-ChildItem -LiteralPath $miDir -Filter "*.tmp" -File -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
    }

    foreach ($d in $miAppDirs) {
        $fullDir = Join-Path $miDir $d
        if (Test-Path -LiteralPath $fullDir -PathType Container) {
            try {
                Remove-Item -LiteralPath $fullDir -Recurse -Force -ErrorAction Stop
                Write-Host "[OK] Folder removed: $d" -ForegroundColor Green
            } catch {
                Write-Warning "Could not remove ${fullDir}: $($_.Exception.Message)"
            }
        }
    }

    # Handle any remaining files (config, notes, personal files)
    $remaining = @(Get-ChildItem -LiteralPath $miDir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        try {
            Remove-Item -LiteralPath $miDir -Force -ErrorAction Stop
            Write-Host "[OK] Folder removed: $miDir" -ForegroundColor Green
        } catch {
            Write-Warning "Could not remove ${miDir}: $($_.Exception.Message)"
        }
    } else {
        $removeRest = $false
        if ($KeepData) {
            Write-Host "[OK] Remaining files kept (-KeepData): $($remaining.Name -join ', ')" -ForegroundColor Cyan
        } elseif ($Force) {
            $removeRest = $true
        } else {
            Write-Host "Remaining files in ${miDir}: $($remaining.Name -join ', ')" -ForegroundColor Yellow
            $ansRest = Read-Host "Also remove these files and the folder $miDir? (y/N)"
            $removeRest = ($ansRest -match '^(y|yes)$')
        }

        if ($removeRest) {
            try {
                Remove-Item -LiteralPath $miDir -Recurse -Force -ErrorAction Stop
                Write-Host "[OK] Full folder removed: $miDir" -ForegroundColor Green
            } catch {
                Write-Warning "Could not completely remove ${miDir}: $($_.Exception.Message)"
            }
        } elseif (-not $KeepData) {
            Write-Host "[OK] Remaining files kept in: $miDir" -ForegroundColor Cyan
        }
    }
}

# 6b. Optionally clean up legacy %LOCALAPPDATA%\MiniISE7 folder (v2.23 or earlier)
if ($hasOldDir) {
    if ($KeepData) {
        Write-Host "[OK] Legacy folder kept (-KeepData): $miOldDir" -ForegroundColor Cyan
    } else {
        $removeOld = $Force
        if (-not $removeOld) {
            Write-Host ""
            Write-Host "[!] Legacy folder detected: $miOldDir" -ForegroundColor Yellow
            $ansOld = Read-Host "Remove this legacy MiniISE7 folder as well? (y/N)"
            $removeOld = ($ansOld -match '^(y|yes)$')
        }
        if ($removeOld) {
            try {
                Remove-Item -LiteralPath $miOldDir -Recurse -Force -ErrorAction Stop
                Write-Host "[OK] Legacy folder removed: $miOldDir" -ForegroundColor Green
            } catch {
                Write-Warning "Could not remove ${miOldDir}: $($_.Exception.Message)"
            }
        } else {
            Write-Host "[OK] Legacy folder kept: $miOldDir" -ForegroundColor Cyan
        }
    }
}

# 7. Clean up any temporary HTML previews left by F5
$tmpPreviews = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Filter "MinISE_preview_*" -File -ErrorAction SilentlyContinue)
if ($tmpPreviews.Count -gt 0) {
    $tmpPreviews | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] Temporary preview file(s) cleaned up: $($tmpPreviews.Count)" -ForegroundColor Green
}

# 8. Remove the "Installed apps" entry from the HKCU registry
if (Test-Path -LiteralPath $miRegPath) {
    try {
        Remove-Item -LiteralPath $miRegPath -Recurse -Force -ErrorAction Stop
        Write-Host "[OK] Registry entry removed: $miRegPath" -ForegroundColor Green
    } catch {
        Write-Warning "Could not remove ${miRegPath}: $($_.Exception.Message)"
    }
}

# 9. Detect and offer to remove the legacy Program Files installation (v2.15 or earlier)
if ($hasLegacy) {
    $miIsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    Write-Host ""
    Write-Host "[!] Legacy installation detected in Program Files:" -ForegroundColor Yellow
    if ($hasLegacyDir) { Write-Host "  - $miLegacyDir" }
    foreach ($l in $miLegacyLnks) { Write-Host "  - $l" }

    if (-not $miIsAdmin) {
        Write-Warning "Administrator rights are required to remove the Program Files installation. Re-run as Administrator if you want to clean it up."
    } else {
        $removeLegacy = $Force
        if (-not $removeLegacy) {
            $ansLeg = Read-Host "Also remove this legacy Program Files installation? (y/N)"
            $removeLegacy = ($ansLeg -match '^(y|yes)$')
        }
        if ($removeLegacy) {
            $legProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessId -ne $PID -and $_.Name -match '^(pwsh|powershell)\.exe$' -and $_.CommandLine -match 'Modules[\\/]+MinISE[\\/]+MinISE\.ps1'
            })
            if ($legProcs.Count -gt 0) {
                $legProcs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
                Start-Sleep -Milliseconds 500
            }
            if ($hasLegacyDir) {
                try {
                    Remove-Item -LiteralPath $miLegacyDir -Recurse -Force -ErrorAction Stop
                    Write-Host "[OK] Legacy folder removed: $miLegacyDir" -ForegroundColor Green
                } catch {
                    Write-Warning "Could not remove ${miLegacyDir}: $($_.Exception.Message)"
                }
            }
            foreach ($l in $miLegacyLnks) {
                try {
                    Remove-Item -LiteralPath $l -Force -ErrorAction Stop
                    Write-Host "[OK] Legacy shortcut removed: $l" -ForegroundColor Green
                } catch {
                    Write-Warning "Could not remove ${l}: $($_.Exception.Message)"
                }
            }
        }
    }
}

Write-Host ""
Write-Host "[OK] Uninstallation complete. PowerShell 7 was not modified." -ForegroundColor Green
Wait-MiClose


