# Automated installer for PowerShell 7 MinISE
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

$miRepo    = "coworkom/MinISE"
$miBranch  = "main"
$miRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MinISE"
$miBase    = "https://github.com/$miRepo/releases/latest/download"
$miDir     = Join-Path $env:LOCALAPPDATA "MinISE"
$miOldDir  = Join-Path $env:LOCALAPPDATA "MiniISE7"
$miAppId   = "Coworkom.MinISE"

# 1. TLS 1.2 for Windows PowerShell 5.1
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# 2. Locate PowerShell 7 (prefer MSI, then WindowsApps alias; otherwise winget)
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
    Write-Host "[...] PowerShell 7 not found: installing via winget..." -ForegroundColor Cyan
    $miWinget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $miWinget) {
        Write-Warning "winget was not found. Install PowerShell 7 from the Microsoft Store and re-run this command."
        return
    }
    winget install --id Microsoft.PowerShell --source winget --accept-package-agreements --accept-source-agreements
    $miPwsh = Get-MiPwshPath
    if (-not $miPwsh) {
        Write-Warning "PowerShell 7 was installed, but pwsh.exe is not detected yet. Close and reopen your terminal, then re-run this command."
        return
    }
}
Write-Host "[OK] PowerShell 7: $miPwsh" -ForegroundColor Green

# 3. Download the manifest + the 3 files into %LOCALAPPDATA%\MinISE
New-Item -ItemType Directory -Path $miDir -Force | Out-Null
$miFile = "MinISE-latest.json"
try {
    $miMan = Invoke-RestMethod -Uri "$miBase/MinISE-latest.json" -TimeoutSec 20 -ErrorAction Stop
    if ($miMan -is [string]) { $miMan = $miMan | ConvertFrom-Json }
    foreach ($miFile in @("MinISE.ps1", "ICSharpCode.AvalonEdit.dll", "MinISE.ico")) {
        $miTmp  = Join-Path $miDir "$miFile.tmp"
        $miDest = Join-Path $miDir $miFile
        Write-Host "[...] Downloading $miFile..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri "$miBase/$miFile" -OutFile $miTmp -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        $miTmpHash = (Get-FileHash -LiteralPath $miTmp -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
        if ($miFile -eq "MinISE.ps1") {
            if ($miTmpHash -ne ([string]$miMan.sha256).ToUpperInvariant()) {
                Remove-Item -LiteralPath $miTmp -Force -ErrorAction SilentlyContinue
                Write-Warning "Invalid SHA-256 hash for MinISE.ps1. Installation canceled."
                return
            }
            Write-Host "[OK] SHA-256 verified ($miTmpHash)" -ForegroundColor Green
        }
        if (Test-Path -LiteralPath $miDest -PathType Leaf) {
            $miDestHash = (Get-FileHash -LiteralPath $miDest -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
            if ($miTmpHash -eq $miDestHash) {
                Remove-Item -LiteralPath $miTmp -Force -ErrorAction SilentlyContinue
                Write-Host "[OK] $miFile unchanged (kept existing file)." -ForegroundColor DarkGray
                continue
            }
        }
        Move-Item -LiteralPath $miTmp -Destination $miDest -Force -ErrorAction Stop
        Unblock-File -LiteralPath $miDest -ErrorAction SilentlyContinue
    }
} catch {
    Get-ChildItem -LiteralPath $miDir -Filter "*.tmp" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Warning "Installation failed while processing '${miFile}': $($_.Exception.Message)"
    Write-Warning "If MinISE is currently open, close it and re-run install.ps1 from a separate terminal."
    return
}

# 3b. Download uninstall.ps1 locally (for Windows "Installed apps")
$miUninstPath = Join-Path $miDir "uninstall.ps1"
$miUninstUrls = @(
    "$miBase/uninstall.ps1",
    "https://raw.githubusercontent.com/$miRepo/$miBranch/uninstall.ps1"
)
$miUninstOk  = $false
$miUninstErr = $null
foreach ($miU in $miUninstUrls) {
    $miTmpU = "$miUninstPath.tmp"
    try {
        Invoke-WebRequest -Uri $miU -OutFile $miTmpU -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        $miTmpUHash = (Get-FileHash -LiteralPath $miTmpU -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
        if (Test-Path -LiteralPath $miUninstPath -PathType Leaf) {
            $miDestUHash = (Get-FileHash -LiteralPath $miUninstPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
            if ($miTmpUHash -eq $miDestUHash) {
                Remove-Item -LiteralPath $miTmpU -Force -ErrorAction SilentlyContinue
                Write-Host "[OK] uninstall.ps1 unchanged (kept existing file)." -ForegroundColor DarkGray
                $miUninstOk = $true
                break
            }
        }
        Move-Item -LiteralPath $miTmpU -Destination $miUninstPath -Force -ErrorAction Stop
        Unblock-File -LiteralPath $miUninstPath -ErrorAction SilentlyContinue
        Write-Host "[OK] uninstall.ps1 downloaded from: $miU" -ForegroundColor Green
        $miUninstOk = $true
        break
    } catch {
        $miUninstErr = $_.Exception.Message
        Remove-Item -LiteralPath $miTmpU -Force -ErrorAction SilentlyContinue
    }
}
if (-not $miUninstOk -and $miUninstErr) {
    Write-Warning "Failed to update uninstall.ps1: $miUninstErr"
}

# 3c. Migrate user config and clean up legacy %LOCALAPPDATA%\MiniISE7 folder
if (Test-Path -LiteralPath $miOldDir -PathType Container) {
    $miCfgCopyOk = $true
    foreach ($miCfg in @("config.json", "recent.json")) {
        $miOldCfg = Join-Path $miOldDir $miCfg
        $miNewCfg = Join-Path $miDir $miCfg
        if ((Test-Path -LiteralPath $miOldCfg -PathType Leaf) -and -not (Test-Path -LiteralPath $miNewCfg -PathType Leaf)) {
            try {
                Copy-Item -LiteralPath $miOldCfg -Destination $miNewCfg -ErrorAction Stop
                Write-Host "[OK] Migrated $miCfg from legacy MiniISE7 folder." -ForegroundColor Green
            } catch {
                $miCfgCopyOk = $false
                Write-Warning "Could not migrate $miCfg from ${miOldDir}: $($_.Exception.Message)"
            }
        }
    }

    $miOldProcOk  = $true
    $miOldRunning = @()
    try {
        $miOldRunning = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction Stop |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and ($_.CommandLine -match 'MiniISE7[\\/]+MinISE\.ps1') })
    } catch {
        $miOldProcOk = $false
    }

    $miKnownLegacy = @(
        "MinISE.ps1", "ICSharpCode.AvalonEdit.dll", "MinISE.ico",
        "uninstall.ps1", "Install-PS7.ps1", "config.json",
        "recent.json", "MinISE-latest.json", "Updates"
    )
    $miEnumOk      = $true
    $miExtraLegacy = @()
    try {
        $miExtraLegacy = @(Get-ChildItem -LiteralPath $miOldDir -Force -ErrorAction Stop |
            Where-Object { $miKnownLegacy -notcontains $_.Name -and $_.Name -notlike "*.tmp" })
    } catch {
        $miEnumOk = $false
    }

    $miLoc      = Get-Location
    $miInOldDir = $false
    if ($miLoc.Provider -and $miLoc.Provider.Name -eq "FileSystem") {
        $miCwd        = $miLoc.ProviderPath.TrimEnd('\')
        $miOldDirNorm = $miOldDir.TrimEnd('\')
        $miInOldDir   = ($miCwd.Equals($miOldDirNorm, [System.StringComparison]::OrdinalIgnoreCase) -or
                         $miCwd.StartsWith("$miOldDirNorm\", [System.StringComparison]::OrdinalIgnoreCase))
    }

    if (-not $miCfgCopyOk) {
        Write-Warning "Legacy MiniISE7 folder kept because settings migration failed."
    } elseif (-not $miOldProcOk) {
        Write-Warning "Legacy MiniISE7 folder kept because running processes could not be checked."
    } elseif ($miOldRunning.Count -gt 0) {
        Write-Warning "Legacy MiniISE7 folder kept because an older instance is still running (PID: $($miOldRunning.ProcessId -join ', ')). Close it and re-run install.ps1 to remove it."
    } elseif (-not $miEnumOk) {
        Write-Warning "Legacy MiniISE7 folder kept because its contents could not be listed."
    } elseif ($miExtraLegacy.Count -gt 0) {
        Write-Warning "Legacy MiniISE7 folder kept because extra items were found: $(($miExtraLegacy | Select-Object -ExpandProperty Name) -join ', ')."
    } elseif ($miInOldDir) {
        Write-Warning "Legacy MiniISE7 folder kept because the current terminal directory is inside $miOldDir."
    } else {
        try {
            Remove-Item -LiteralPath $miOldDir -Recurse -Force -ErrorAction Stop
            Write-Host "[OK] Removed legacy folder: $miOldDir" -ForegroundColor Green
        } catch {
            Write-Warning "Could not remove legacy folder ${miOldDir}: $($_.Exception.Message)"
        }
    }
}

# 4. AppUserModelID marker to group the icon on the taskbar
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

# 5. Cleanly recreate shortcuts (Desktop + Start Menu) without a black console window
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
    $miLnk.Description      = "PowerShell 7 MinISE"
    $miLnk.Save()

    $miHr    = [MinIseLnk]::StampShortcut($miLnkPath, $miAppId)
    $miChkId = $miSh.Namespace((Split-Path -Parent $miLnkPath)).ParseName((Split-Path -Leaf $miLnkPath)).ExtendedProperty("System.AppUserModel.ID")
    Write-Host ("[OK] {0} | hr=0x{1:X8} | AppID='{2}'" -f $miLnkPath, $miHr, $miChkId) -ForegroundColor Green
}

# Warn if a pinned taskbar shortcut still references the legacy MiniISE7 folder
$miTaskBar = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
if (Test-Path -LiteralPath $miTaskBar -PathType Container) {
    Get-ChildItem -LiteralPath $miTaskBar -Filter "*MinISE*.lnk" -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $miTb = $miWsh.CreateShortcut($_.FullName)
            if (($miTb.TargetPath + " " + $miTb.Arguments + " " + $miTb.WorkingDirectory + " " + $miTb.IconLocation) -match 'MiniISE7') {
                Write-Warning "Pinned taskbar shortcut still points to MiniISE7: $($_.FullName). Unpin it and re-pin MinISE from the Start Menu."
            }
        } catch {}
    }
}

# 6. Register MinISE in "Installed apps" (HKCU, no admin rights required)
if (Test-Path -LiteralPath $miUninstPath -PathType Leaf) {
    $miBytes      = (Get-ChildItem -LiteralPath $miDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    $miSizeKB     = [int][math]::Max(1, [math]::Round($miBytes / 1KB))
    $miUninstCmd  = '"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -PauseOnExit' -f $miPwsh, $miUninstPath
    $miQuietCmd   = '"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -Force' -f $miPwsh, $miUninstPath

    New-Item -Path $miRegPath -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "DisplayName"          -Value "MinISE"                      -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "DisplayVersion"       -Value ([string]$miMan.version)      -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "Publisher"            -Value "coworkom"                    -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "DisplayIcon"          -Value "$miIcoPath,0"                -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "InstallLocation"      -Value $miDir                        -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "InstallDate"          -Value (Get-Date -Format "yyyyMMdd") -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "URLInfoAbout"         -Value "https://github.com/$miRepo"  -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "HelpLink"             -Value "https://github.com/$miRepo"  -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "EstimatedSize"        -Value $miSizeKB                     -PropertyType DWord  -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "NoModify"             -Value 1                             -PropertyType DWord  -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "NoRepair"             -Value 1                             -PropertyType DWord  -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "UninstallString"      -Value $miUninstCmd                  -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $miRegPath -Name "QuietUninstallString" -Value $miQuietCmd                   -PropertyType String -Force | Out-Null

    Write-Host "[OK] Registered in Installed apps (HKCU): $miRegPath" -ForegroundColor Green
} else {
    Write-Warning "uninstall.ps1 not found: Windows 'Installed apps' entry was not created."
}

Write-Host ""
Write-Host "[OK] MinISE v$($miMan.version) installed in: $miDir" -ForegroundColor Green


