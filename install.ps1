# Installation automatique de PowerShell 7 MinISE
$miRepo = "coworkom/MinISE"
$miBase = "https://github.com/$miRepo/releases/latest/download"
$miDir  = Join-Path $env:LOCALAPPDATA "MiniISE7"

# 1. Compatibilite TLS 1.2 pour Windows PowerShell 5.1
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# 2. Trouver PowerShell 7 (ou l'installer via winget si absent)
function Get-MiPwshPath {
    $miCmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($miCmd -and $miCmd.Source) { return $miCmd.Source }
    foreach ($miTry in @(
        (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe")
    )) {
        if ($miTry -and (Test-Path -LiteralPath $miTry -PathType Leaf)) { return $miTry }
    }
    return $null
}

$miPwsh = Get-MiPwshPath
if (-not $miPwsh) {
    Write-Host "[...] PowerShell 7 absent : installation via winget..." -ForegroundColor Cyan
    $miWinget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $miWinget) {
        Write-Warning "winget est introuvable. Installe PowerShell 7 depuis le Microsoft Store puis relance cette commande."
        return
    }
    winget install --id Microsoft.PowerShell --source winget --accept-package-agreements --accept-source-agreements
    $miPwsh = Get-MiPwshPath
    if (-not $miPwsh) {
        Write-Warning "PowerShell 7 installe mais pwsh.exe pas encore detecte. Ferme puis rouvre le Terminal et relance cette commande."
        return
    }
}
Write-Host "[OK] PowerShell 7 : $miPwsh" -ForegroundColor Green

# 3. Telecharger le manifeste + les 3 fichiers dans %LOCALAPPDATA%\MiniISE7
New-Item -ItemType Directory -Path $miDir -Force | Out-Null
try {
    $miMan = Invoke-RestMethod -Uri "$miBase/MinISE-latest.json" -TimeoutSec 20
    if ($miMan -is [string]) { $miMan = $miMan | ConvertFrom-Json }
    $miFiles = @("MinISE.ps1", "ICSharpCode.AvalonEdit.dll", "MinISE.ico")
    foreach ($miFile in $miFiles) {
        $miTmp  = Join-Path $miDir "$miFile.tmp"
        $miDest = Join-Path $miDir $miFile
        Write-Host "[...] Telechargement de $miFile..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri "$miBase/$miFile" -OutFile $miTmp -UseBasicParsing -TimeoutSec 60

        if ($miFile -eq "MinISE.ps1") {
            $miHash = (Get-FileHash -LiteralPath $miTmp -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($miHash -ne ([string]$miMan.sha256).ToUpperInvariant()) {
                Remove-Item -LiteralPath $miTmp -Force -ErrorAction SilentlyContinue
                Write-Warning "Empreinte SHA-256 invalide pour MinISE.ps1. Installation annulee."
                return
            }
            Write-Host "[OK] SHA-256 verifie ($miHash)" -ForegroundColor Green
        }

        Move-Item -LiteralPath $miTmp -Destination $miDest -Force
        Unblock-File -LiteralPath $miDest -ErrorAction SilentlyContinue
    }
} catch {
    Get-ChildItem -LiteralPath $miDir -Filter "*.tmp" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Warning "Echec du telechargement : $($_.Exception.Message)"
    return
}

# 4. Creer le raccourci MinISE sur le Bureau
$miDesktop = [Environment]::GetFolderPath("Desktop")
$miLnkPath = Join-Path $miDesktop "MinISE.lnk"
$miPs1Path = Join-Path $miDir "MinISE.ps1"
$miIcoPath = Join-Path $miDir "MinISE.ico"

$miShell = New-Object -ComObject WScript.Shell
$miLnk   = $miShell.CreateShortcut($miLnkPath)
$miLnk.TargetPath       = $miPwsh
$miLnk.Arguments        = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -HideConsole' -f $miPs1Path
$miLnk.WorkingDirectory = $miDir
$miLnk.IconLocation     = "$miIcoPath,0"
$miLnk.Description      = "PowerShell 7 MinISE v$($miMan.version)"
$miLnk.Save()

Write-Host ""
Write-Host "[OK] MinISE v$($miMan.version) installe dans : $miDir" -ForegroundColor Green
Write-Host "[OK] Raccourci cree sur le Bureau : $miLnkPath" -ForegroundColor Green

