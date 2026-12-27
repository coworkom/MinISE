# PowerShell 7 MinISE

Éditeur de scripts léger en **PowerShell 7** et **WPF** (coloration **AvalonEdit**), conçu pour l'exécution rapide (`F5` / `F8`) avec hôte `PSHost` personnalisé.

* Version : **2.20**
* Licence : **MIT** (voir [`LICENSE`](LICENSE))
* Composant tiers : **AvalonEdit** (v6.3.0.90) — licence **MIT**

## Prérequis

* Windows avec **PowerShell 7** (`pwsh.exe`)
* `ICSharpCode.AvalonEdit.dll` dans le même dossier que `MinISE.ps1` (ou dans `%LOCALAPPDATA%\MiniISE7\`)

## Installation

Depuis PowerShell 5 ou PowerShell 7 :

```powershell
irm https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1 | iex
```


## Lancement

```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File ".\MinISE.ps1" -HideConsole
```

Si le fichier vient d'Internet, débloque-le d'abord avec `Unblock-File -LiteralPath ".\MinISE.ps1"` (idem pour la DLL).

## Vérification SHA-256 (v2.20)

```powershell
Get-FileHash -LiteralPath ".\MinISE.ps1" -Algorithm SHA256
```

Empreinte attendue : `6B54D11495E3C6A071BF0ECFE00DBC78A1AA2690EBD4869382DD978A7FF7C382`

## Mises à jour (GitHub Releases)

Configure `$Script:GitHubRepo = "coworkom/MinISE"` en haut de `MinISE.ps1` pour activer le bouton **Check for Updates...** en HTTPS.
