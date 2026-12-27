# Installation automatique de PowerShell 7 MinISE
$miRepo  = "coworkom/MinISE"
$miBase  = "https://github.com/$miRepo/releases/latest/download"
$miDir   = Join-Path $env:LOCALAPPDATA "MiniISE7"
$miAppId = "Coworkom.MinISE"

# 1. TLS 1.2 pour Windows PowerShell 5.1
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# 2. Trouver PowerShell 7 (preferer MSI, sinon alias WindowsApps; sinon winget)
function Get-MiPwshPath {
    foreach ($miTry in @(
        (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe")
    )) {
        if ($miTry -and (Test-Path -LiteralPath $miTry -PathType Leaf)) { return $miTry }
    }
    $miCmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($miCmd -and $miCmd.Source) { return $miCmd.Source }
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
    foreach ($miFile in @("MinISE.ps1", "ICSharpCode.AvalonEdit.dll", "MinISE.ico")) {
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

# 4. Marqueur AppUserModelID pour regrouper l'icone dans la barre des taches
if (-not ('MinIseLnk' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class MinIseLnk {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PK { public Guid f; public uint p; public PK(string g, uint i) { f = new Guid(g); p = i; } }
    [StructLayout(LayoutKind.Sequential)]
    struct PV { public ushort vt, r1, r2, r3; public IntPtr ptr, ptr2; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPS {
        [PreserveSig] int GetCount(out uint c);
        [PreserveSig] int GetAt(uint i, out PK k);
        [PreserveSig] int GetValue(ref PK k, out PV v);
        [PreserveSig] int SetValue(ref PK k, ref PV v);
        [PreserveSig] int Commit();
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPS s);
    [DllImport("ole32.dll")]
    static extern int PropVariantClear(ref PV v);

    static readonly Guid IID = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    static readonly PK K_ID  = new PK("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3", 5);

    public static int StampShortcut(string lnk, string id) {
        IPS s; Guid g = IID;
        int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref g, out s);
        if (hr != 0 || s == null) return hr;
        PV v = new PV { vt = 31, ptr = Marshal.StringToCoTaskMemUni(id) };
        try {
            PK k = K_ID; hr = s.SetValue(ref k, ref v);
            return hr != 0 ? hr : s.Commit();
        } finally {
            PropVariantClear(ref v);
            Marshal.ReleaseComObject(s);
        }
    }
}
'@
}

# 5. Recreer proprement les raccourcis (Bureau + Menu Demarrer) sans fenetre noire
$miConhost  = Join-Path $env:SystemRoot "System32\conhost.exe"
$miPs1Path  = Join-Path $miDir "MinISE.ps1"
$miIcoPath  = Join-Path $miDir "MinISE.ico"
$miArgs     = '--headless "{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -HideConsole' -f $miPwsh, $miPs1Path
$miWsh      = New-Object -ComObject WScript.Shell
$miSh       = New-Object -ComObject Shell.Application
$miStartDir = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
$miLnkList  = @(
    (Join-Path ([Environment]::GetFolderPath("Desktop")) "MinISE.lnk"),
    (Join-Path $miStartDir "MinISE.lnk")
)

foreach ($miLnkPath in $miLnkList) {
    if (Test-Path -LiteralPath $miLnkPath -PathType Leaf) {
        Remove-Item -LiteralPath $miLnkPath -Force -ErrorAction SilentlyContinue
    }
    $miLnk = $miWsh.CreateShortcut($miLnkPath)
    $miLnk.TargetPath       = $miConhost
    $miLnk.Arguments        = $miArgs
    $miLnk.WorkingDirectory = $miDir
    $miLnk.IconLocation     = "$miIcoPath,0"
    $miLnk.Description      = "PowerShell 7 MinISE v$($miMan.version)"
    $miLnk.Save()

    $miHr    = [MinIseLnk]::StampShortcut($miLnkPath, $miAppId)
    $miChkId = $miSh.Namespace((Split-Path -Parent $miLnkPath)).ParseName((Split-Path -Leaf $miLnkPath)).ExtendedProperty("System.AppUserModel.ID")
    Write-Host ("[OK] {0} | hr=0x{1:X8} | AppID='{2}'" -f $miLnkPath, $miHr, $miChkId) -ForegroundColor Green
}

Write-Host ""
Write-Host "[OK] MinISE v$($miMan.version) installe dans : $miDir" -ForegroundColor Green