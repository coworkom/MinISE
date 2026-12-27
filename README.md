# PowerShell 7 MinISE

Éditeur de scripts léger en **PowerShell 7** et **WPF** (coloration **AvalonEdit**), conçu pour l'exécution rapide (`F5` / `F8`) avec hôte `PSHost` personnalisé.

* Version : **2.16**
* Licence : **MIT** (voir [`LICENSE`](LICENSE))
* Composant tiers : **AvalonEdit** (v6.3.0.90) — licence **MIT**

## Prérequis

* Windows avec **PowerShell 7** (`pwsh.exe`)
* `ICSharpCode.AvalonEdit.dll` dans le même dossier que `MinISE.ps1` (ou dans `%LOCALAPPDATA%\MiniISE7\`)

## Lancement

```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File ".\MinISE.ps1" -HideConsole
```

Si le fichier vient d'Internet, débloque-le d'abord avec `Unblock-File -LiteralPath ".\MinISE.ps1"` (idem pour la DLL).

## Vérification SHA-256 (v2.16)

```powershell
Get-FileHash -LiteralPath ".\MinISE.ps1" -Algorithm SHA256
```

Empreinte attendue : `D15B7240A017A4FF8D3C6C9E8D1BE645648C19D758B8C14DA20C5A51BA28AD2A`

## Mises à jour (GitHub Releases)

Configure `$Script:GitHubRepo = "coworkom/MinISE"` en haut de `MinISE.ps1` pour activer le bouton **Check for Updates...** en HTTPS.
