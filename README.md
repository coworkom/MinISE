# PowerShell 7 MinISE

Éditeur de scripts léger en **PowerShell 7** et **WPF** (coloration **AvalonEdit**), conçu pour l'exécution rapide (`F5` / `F8`) avec hôte `PSHost` personnalisé.

* Version : **2.19**
* Licence : **MIT** (voir [`LICENSE`](LICENSE))
* Composant tiers : **AvalonEdit** (v6.3.0.90) — licence **MIT**

## Prérequis

* Windows avec **PowerShell 7** (`pwsh.exe`)
* `ICSharpCode.AvalonEdit.dll` dans le même dossier que `MinISE.ps1` (ou dans `%LOCALAPPDATA%\MiniISE7\`)

## Installation

Depuis PowerShell 5 ou PowerShell 7 :

```powershell
irm [https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1](https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1) | iex


## Lancement

```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File ".\MinISE.ps1" -HideConsole
```

Si le fichier vient d'Internet, débloque-le d'abord avec `Unblock-File -LiteralPath ".\MinISE.ps1"` (idem pour la DLL).

## Vérification SHA-256 (v2.19)

```powershell
Get-FileHash -LiteralPath ".\MinISE.ps1" -Algorithm SHA256
```

Empreinte attendue : `706B9CE5FED386512EB60FD9188353D958A51C96B351A43E551914D17A80417C`

## Mises à jour (GitHub Releases)

Configure `$Script:GitHubRepo = "coworkom/MinISE"` en haut de `MinISE.ps1` pour activer le bouton **Check for Updates...** en HTTPS.
