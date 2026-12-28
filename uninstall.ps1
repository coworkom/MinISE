# Desinstallation de PowerShell 7 MinISE (par utilisateur + detection heritage Program Files)
param(
    [switch]$KeepData,
    [switch]$Force,
    [switch]$PauseOnExit
)

$miDir        = Join-Path $env:LOCALAPPDATA "MiniISE7"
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
        [void](Read-Host "Appuie sur Entree pour fermer")
    }
}

# Detecter d'eventuels raccourcis globaux pointant vers l'ancien dossier Program Files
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

Write-Host "=== Desinstallation de MinISE ===" -ForegroundColor Cyan

# 1. Verifier s'il y a quelque chose a desinstaller
$hasDir       = Test-Path -LiteralPath $miDir -PathType Container
$hasDeskLnk   = Test-Path -LiteralPath $miDeskLnk -PathType Leaf
$hasStartLnk  = Test-Path -LiteralPath $miStartLnk -PathType Leaf
$hasReg       = Test-Path -LiteralPath $miRegPath
$hasLegacyDir = Test-Path -LiteralPath $miLegacyDir -PathType Container
$hasLegacy    = $hasLegacyDir -or ($miLegacyLnks.Count -gt 0)

if (-not $hasDir -and -not $hasDeskLnk -and -not $hasStartLnk -and -not $hasReg -and -not $hasLegacy) {
    Write-Host "[OK] Aucune installation MinISE detectee." -ForegroundColor Green
    if (Test-Path -LiteralPath $miPinnedLnk -PathType Leaf) {
        Write-Warning "Un raccourci epingle subsiste dans la barre des taches : clic droit > Detacher de la barre des taches."
    }
    Wait-MiClose
    return
}

# 2. Confirmation globale (sauf -Force)
if (-not $Force) {
    Write-Host "Elements cibles :"
    if ($hasDir)       { Write-Host "  - Dossier   : $miDir" }
    if ($hasDeskLnk)   { Write-Host "  - Raccourci : $miDeskLnk" }
    if ($hasStartLnk)  { Write-Host "  - Raccourci : $miStartLnk" }
    if ($hasReg)       { Write-Host "  - Registre  : $miRegPath" }
    if ($hasLegacyDir) { Write-Host "  - Heritage  : $miLegacyDir (suppression optionnelle si Admin)" }
    foreach ($l in $miLegacyLnks) { Write-Host "  - Heritage  : $l" }

    $ans = Read-Host "Continuer la desinstallation ? (o/N)"
    if ($ans -notmatch '^(o|oui|y|yes)$') {
        Write-Host "[...] Desinstallation annulee." -ForegroundColor Yellow
        Wait-MiClose
        return
    }
}

# 3. Fermer toute instance active lancee depuis MiniISE7 (sinon la DLL reste verrouillee)
$miProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ProcessId -ne $PID -and
    $_.Name -match '^(pwsh|powershell)\.exe$' -and
    $_.CommandLine -and
    ($_.CommandLine -match 'MiniISE7[\\/]+MinISE\.ps1')
})

if ($miProcs.Count -gt 0) {
    Write-Host "[...] Instance(s) MinISE active(s) detectee(s) (PID : $($miProcs.ProcessId -join ', '))." -ForegroundColor Yellow
    $stopIt = $Force
    if (-not $stopIt) {
        $ansStop = Read-Host "Fermer ces instances maintenant ? (o/N)"
        $stopIt = ($ansStop -match '^(o|oui|y|yes)$')
    }
    if ($stopIt) {
        foreach ($p in $miProcs) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 500
        Write-Host "[OK] Instance(s) fermee(s)." -ForegroundColor Green
    } else {
        Write-Warning "Ferme MinISE manuellement puis relance ce script."
        Wait-MiClose
        return
    }
}

# 4. Sortir de MiniISE7 si le repertoire courant y pointe (evite le blocage de suppression)
$loc = Get-Location
if ($loc.Provider -and $loc.Provider.Name -eq "FileSystem") {
    $miDirNorm = $miDir.TrimEnd('\')
    $miCurNorm = $loc.ProviderPath.TrimEnd('\')
    if ($miCurNorm.Equals($miDirNorm, [System.StringComparison]::OrdinalIgnoreCase) -or
        $miCurNorm.StartsWith("$miDirNorm\", [System.StringComparison]::OrdinalIgnoreCase)) {
        Set-Location -LiteralPath $env:TEMP
    }
}

# 5. Supprimer les raccourcis utilisateur (Bureau + Menu Demarrer)
foreach ($lnk in @($miDeskLnk, $miStartLnk)) {
    if (Test-Path -LiteralPath $lnk -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $lnk -Force -ErrorAction Stop
            Write-Host "[OK] Raccourci supprime : $lnk" -ForegroundColor Green
        } catch {
            Write-Warning "Impossible de supprimer $lnk : $($_.Exception.Message)"
        }
    }
}

if (Test-Path -LiteralPath $miPinnedLnk -PathType Leaf) {
    Write-Warning "Raccourci epingle detecte dans la barre des taches : clic droit > Detacher de la barre des taches."
}

# 6. Nettoyer les fichiers d'application (dont uninstall.ps1) et le dossier Updates
if ($hasDir) {
    foreach ($f in $miAppFiles) {
        $full = Join-Path $miDir $f
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            try {
                Remove-Item -LiteralPath $full -Force -ErrorAction Stop
                Write-Host "[OK] Supprime : $f" -ForegroundColor Green
            } catch {
                Write-Warning "Impossible de supprimer $full : $($_.Exception.Message)"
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
                Write-Host "[OK] Dossier supprime : $d" -ForegroundColor Green
            } catch {
                Write-Warning "Impossible de supprimer $fullDir : $($_.Exception.Message)"
            }
        }
    }

    # Gerer d'eventuels fichiers restants (config, notes, fichiers perso)
    $remaining = @(Get-ChildItem -LiteralPath $miDir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        try {
            Remove-Item -LiteralPath $miDir -Force -ErrorAction Stop
            Write-Host "[OK] Dossier supprime : $miDir" -ForegroundColor Green
        } catch {
            Write-Warning "Impossible de supprimer $miDir : $($_.Exception.Message)"
        }
    } else {
        $removeRest = $false
        if ($KeepData) {
            Write-Host "[OK] Fichiers restants conserves (-KeepData) : $($remaining.Name -join ', ')" -ForegroundColor Cyan
        } elseif ($Force) {
            $removeRest = $true
        } else {
            Write-Host "Fichiers restants dans $miDir : $($remaining.Name -join ', ')" -ForegroundColor Yellow
            $ansRest = Read-Host "Supprimer aussi ces fichiers et le dossier $miDir ? (o/N)"
            $removeRest = ($ansRest -match '^(o|oui|y|yes)$')
        }

        if ($removeRest) {
            try {
                Remove-Item -LiteralPath $miDir -Recurse -Force -ErrorAction Stop
                Write-Host "[OK] Dossier complet supprime : $miDir" -ForegroundColor Green
            } catch {
                Write-Warning "Impossible de supprimer entierement $miDir : $($_.Exception.Message)"
            }
        } elseif (-not $KeepData) {
            Write-Host "[OK] Fichiers restants conserves dans : $miDir" -ForegroundColor Cyan
        }
    }
}

# 7. Nettoyer d'eventuels apercus HTML temporaires laisses par F5
$tmpPreviews = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Filter "MinISE_preview_*" -File -ErrorAction SilentlyContinue)
if ($tmpPreviews.Count -gt 0) {
    $tmpPreviews | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] Apercu(s) temporaire(s) nettoye(s) : $($tmpPreviews.Count)" -ForegroundColor Green
}

# 8. Supprimer l'entree "Applications installees" dans le registre HKCU
if (Test-Path -LiteralPath $miRegPath) {
    try {
        Remove-Item -LiteralPath $miRegPath -Recurse -Force -ErrorAction Stop
        Write-Host "[OK] Entree registre supprimee : $miRegPath" -ForegroundColor Green
    } catch {
        Write-Warning "Impossible de supprimer $miRegPath : $($_.Exception.Message)"
    }
}

# 9. Detecter et proposer la suppression de l'ancienne installation Program Files (v2.15 ou anterieure)
if ($hasLegacy) {
    $miIsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    Write-Host ""
    Write-Host "[!] Ancienne installation detectee dans Program Files :" -ForegroundColor Yellow
    if ($hasLegacyDir) { Write-Host "  - $miLegacyDir" }
    foreach ($l in $miLegacyLnks) { Write-Host "  - $l" }

    if (-not $miIsAdmin) {
        Write-Warning "Droits Administrateur requis pour supprimer l'installation Program Files. Relance en mode Administrateur si tu veux la nettoyer."
    } else {
        $removeLegacy = $Force
        if (-not $removeLegacy) {
            $ansLeg = Read-Host "Supprimer aussi cette ancienne installation Program Files ? (o/N)"
            $removeLegacy = ($ansLeg -match '^(o|oui|y|yes)$')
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
                    Write-Host "[OK] Ancien dossier supprime : $miLegacyDir" -ForegroundColor Green
                } catch {
                    Write-Warning "Impossible de supprimer $miLegacyDir : $($_.Exception.Message)"
                }
            }
            foreach ($l in $miLegacyLnks) {
                try {
                    Remove-Item -LiteralPath $l -Force -ErrorAction Stop
                    Write-Host "[OK] Ancien raccourci supprime : $l" -ForegroundColor Green
                } catch {
                    Write-Warning "Impossible de supprimer $l : $($_.Exception.Message)"
                }
            }
        }
    }
}

Write-Host ""
Write-Host "[OK] Desinstallation terminee. PowerShell 7 n'a pas ete modifie." -ForegroundColor Green
Wait-MiClose

