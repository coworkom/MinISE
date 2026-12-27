# MinISE

Lightweight, portable PowerShell 7 ISE replacement built with WPF and AvalonEdit. No Electron, no heavy installer.

## Install

```powershell
irm [https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1](https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1) | iex
```

## Features

- Native PowerShell 7 console with **F5** (run script) and **F8** (selection / current line)
- One-click **User / Admin** mode toggle
- Basic **Python (`.py`)** support: AvalonEdit highlighting, **F5 / F8** execution, auto-indent, visible whitespace, and 4-space indent guides
- **Plain text** mode for non-PowerShell files

## Quick Start

- Requirements: Windows 10/11 or Server, PowerShell 7 (`pwsh`). Optional: Python 3 in `PATH`.
- Download `MinISE.ps1`, `ICSharpCode.AvalonEdit.dll`, and `MinISE.ico` from [Releases](https://github.com/coworkom/MinISE/releases/latest), or run `install.ps1`.
- Launch with `pwsh -File .\MinISE.ps1`.
