# MinISE

![License](https://img.shields.io/github/license/coworkom/MinISE)
![Release](https://img.shields.io/github/v/release/coworkom/MinISE)
![Platform](https://img.shields.io/badge/platform-Windows-0078D6)
![PowerShell](https://img.shields.io/badge/PowerShell-7%2B-5391FE)

Lightweight, portable PowerShell 7 ISE replacement built with WPF and AvalonEdit. No Electron, no heavy installer: designed by a sysadmin for Windows workstations and servers.

<p align="center">
  <img src="screenshots/minise-main.png" alt="MinISE main interface" width="850" />
</p>

> **Why not VS Code?** VS Code is brilliant for full development workflows, and MinISE isn't trying to replace it. MinISE is built for sysadmins who want an instant, portable, single-file editor to run, inspect, and troubleshoot PowerShell 7 scripts directly on servers or standalone PCs without installing a heavy IDE.

## Install

```powershell
irm https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1 | iex
```

Installs into `%LOCALAPPDATA%\MinISE`, creates Desktop and Start Menu shortcuts, and registers MinISE in Windows **Installed apps** (`HKCU`, no administrator rights required).

## Design Choices (Sysadmin-First)

- **Single-file architecture (`MinISE.ps1`)**: A deliberate choice for portability, integrity, and enterprise deployment:
  - One exact **SHA-256** hash verified by the installer and auto-updater against `MinISE-latest.json`.
  - One `.ps1` file to transfer and **Authenticode-sign** internally in production environments (no tree of `.psm1`/`.psd1` modules to juggle and re-sign on every update).
  - Inline C# (`Add-Type`) keeps the WPF/AvalonEdit UI responsive without shipping extra compiled DLLs. *(Note: on locked-down machines, compiling inline C# from an unsigned script can trigger EDR/AppLocker alerts; Authenticode-signing the script internally or waiting for signed public releases is recommended for strict environments.)*
- **Built-in `RunAs` / User-Admin toggle**: Switching Active Directory accounts works smoothly with **KeePass Auto-Type**, where Windows' standard `Shift + right-click` is often awkward or unusable on domain-joined workstations and servers.
- **Resource monitor bar (CPU / RAM / NET)**: Lets you keep an eye on system load while running heavy scripts or remote jobs without jumping back and forth to Task Manager.
- **Plain-text & auditable**: Unlike Microsoft's proprietary PowerShell ISE, the entire source is readable plain text.

## Features

- **Native PowerShell 7 console** with **F5** (run script), **F8** (run selection or current line), and cleaner native CLI `stderr` handling (e.g. `git` status output without false `[Error - Line ...]` prefixes)
- **Flexible pane layouts & quick restore**: switch between **Top/Bottom** (horizontal split), **Side-by-Side** (vertical split), and **Maximize Script Pane**, with a contextual **Script ↓** restore button when the script pane is collapsed
- **External & Remote PowerShell 7 sessions**: launch a standalone `pwsh.exe` window directly in the active script's directory, or open a remote `Enter-PSSession` window via the built-in dialog
- **Live syntax checking** with inline error underlines in the editor
- **Script analysis panel**: non-modal window to inspect modules, commands, syntax errors, **static Security (SOC) risk & capabilities** via PowerShell AST (zero execution), insert `#Requires` statements, and generate a text report
- **Commands bank & history**: browse command help, insert commands directly, and recall previous executions
- **Multi-tab editor**: recent files, configurable save-before-run prompt, extended Open / Save As filters, and automatic UTF-8 encoding (with BOM for PowerShell, without BOM for web/Python files)
- **One-click User / Admin toggle & `RunAs`** to switch elevation or Active Directory account
- **Portable & verifiable**: self-contained script with built-in Authenticode + SHA-256 integrity check and update manifest (`MinISE-latest.json`)
- **Handy quick-edit extras** *(not meant to replace dedicated editors like Notepad++)*: plain-text mode plus basic AvalonEdit highlighting for common formats (`.py`, `.html`/`.htm`, `.php`, `.css`, `.js`, `.json`, `.xml`, `.md`). `.html`/`.htm` opens in the default browser on **F5**, basic `.py` scripts run via **F5 / F8** (with auto-indent and guides), and `.php`/web/text files are safely blocked from PowerShell execution.

## Quick Start

- **Requirements**: Windows 10/11 or Windows Server, PowerShell 7 (`pwsh`). *Optional: Python 3 in `PATH`.*
- **Installed mode**: run the `install.ps1` one-liner above, then launch **MinISE** from the Desktop or Start Menu.
- **Portable mode**: download `MinISE.ps1`, `ICSharpCode.AvalonEdit.dll`, and `MinISE.ico` from [Releases](https://github.com/coworkom/MinISE/releases/latest) into any folder and run:
  ```powershell
  pwsh -File .\MinISE.ps1
  ```
  *(Requires PowerShell 7, not Windows PowerShell 5.1. Portable mode does not touch the Windows registry.)*

## How-To & Usage Guide

### Running Scripts & Interactive Prompts
- Press **F5** to run the entire active script, or **F8** to run only the highlighted selection (or current line).
- When a script calls `Read-Host`, the console prompt input is automatically highlighted and focused so you can type immediately.
- Use the **Commands bank** to search cmdlets, view help, or insert commands straight into the editor, and the **History** tab to recall previous runs.

### Pane Layouts, External Console & Remote Sessions
- Use the toolbar layout buttons to switch between **Top/Bottom** (horizontal split), **Side-by-Side** (vertical split), and **Maximize Script Pane** (full-screen editor).
- If you drag the splitter all the way up to hide the script pane, a **Script ↓** (*Show Script Pane*) button appears in the top-right corner of the console to restore it in one click.
- Click the **External PowerShell 7** button to open a standalone `pwsh.exe` console directly in the active script's folder, or **Remote PowerShell 7** to launch an `Enter-PSSession` window for a remote host (using current or custom credentials).

### Switching Accounts & Elevation (`User / Admin` & `RunAs`)
- Click the **User / Admin** button to relaunch MinISE in the opposite elevation mode (standard user ↔ Administrator).
- Use the **RunAs** menu to start MinISE under another Active Directory account, designed to work reliably with **KeePass Auto-Type** on domain-joined machines. The active AD account is displayed in the title bar.

### Analysing a Script (Modules, Errors & Security SOC)
- Open the **Script Analysis** panel to inspect external modules, commands used, syntax errors, unused variables, and **Security (SOC)** risks in the current tab.
- The **Security (SOC)** tab evaluates the script statically via PowerShell AST (without executing it), assigns an overall risk level (`LOW`, `MEDIUM`, `HIGH`, `CRITICAL`), summarizes detected capabilities ("What this script does"), and lists line-by-line findings (double-click to jump to the line).
- The analysis window is **non-modal**, so you can scroll, edit, and re-run your script in the main window side by side.
- If external non-core modules are detected, use the **`#Requires`** button to generate the corresponding `#Requires -Modules` header, or export a plain-text report (including the `[4. SECURITY & SOC SUMMARY]` section).

### Verifying Integrity & Updates
- Open **About** to view the live integrity status:
  1. **Authenticode** signature check (Code Signing EKU, issuer, and expiry)
  2. **SHA-256** comparison against the published `MinISE-latest.json` manifest
- MinISE checks for updates automatically, verifies the SHA-256 hash before applying anything, and keeps its Windows **Installed apps** metadata (`DisplayVersion`, `EstimatedSize`, `InstallDate`) in sync.

### Quick-Editing Non-PowerShell Files
- **`.py`**: runs via `python`/`py` inside the MinISE console on **F5 / F8**, with automatic 4-space indentation after `:`.
- **`.html` / `.htm`**: opens in your default web browser on **F5**.
- **`.php`, `.css`, `.js`, `.json`, `.xml`, `.md`, `.txt`**: syntax highlighting only; PowerShell execution is blocked to prevent accidental runs.

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| **F5** | Run current script (or open `.html` in browser / run `.py`) |
| **F8** | Run selected text or current line |
| **Ctrl+N** | New tab |
| **Ctrl+O** | Open file |
| **Ctrl+S** | Save current file |
| **Ctrl+W** | Close current tab |
| **Ctrl+F / Ctrl+H** | Find / Replace |
| **Ctrl+Z / Ctrl+Y** | Undo / Redo |

## Uninstall

- **From Windows**: open **Settings → Apps → Installed apps**, find **MinISE**, and click **Uninstall**.
- **From PowerShell**:
  ```powershell
  pwsh -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\MinISE\uninstall.ps1"
  ```
  *Options:*
  - `-KeepData`: Keep local configuration and data files.
  - `-Force`: Skip confirmation prompts.
  - `-PauseOnExit`: Keep the console window open after completion.

## More Screenshots

### Pane Layouts & External PowerShell 7
<table>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-vertical-split.png" alt="Side-by-side vertical split layout" width="420" /><br />
      <sub>Side-by-side layout (vertical split)</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-start-PS7-external.png" alt="Start PowerShell 7 in external window" width="420" /><br />
      <sub>External PowerShell 7 console</sub>
    </td>
  </tr>
</table>

### Execution & Commands Bank
<table>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-run-selection.png" alt="Run selection with F8" width="420" /><br />
      <sub>Run selection (F8)</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-history.png" alt="Command history" width="420" /><br />
      <sub>Command history</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-commands-insert.png" alt="Insert command from bank" width="420" /><br />
      <sub>Commands bank: insert</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-main-commands-help.png" alt="Command help from bank" width="420" /><br />
      <sub>Commands bank: help</sub>
    </td>
  </tr>
</table>

### Script Analysis
<table>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-analysis-modules.png" alt="Script analysis - modules" width="420" /><br />
      <sub>Script analysis: modules</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-analysis-commands.png" alt="Script analysis - commands" width="420" /><br />
      <sub>Script analysis: commands</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-analysis-errors.png" alt="Script analysis - errors" width="420" /><br />
      <sub>Script analysis: errors</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-analysis-security.png" alt="Script analysis - security SOC" width="420" /><br />
      <sub>Script analysis: Security (SOC)</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="screenshots/minise-analysis-text-report.png" alt="Script analysis - text report" width="520" /><br />
      <sub>Script analysis: text report</sub>
    </td>
  </tr>
</table>

### Save As & File Filters
<p align="center">
  <img src="screenshots/minise-main-saveas.png" alt="Save As dialog with file type filters" width="650" /><br />
  <sub>Save As dialog: PowerShell, Python, HTML, PHP and Text filters</sub>
</p>

### User / Admin Mode & About
<table>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/minise-switch.png" alt="Switch between User and Admin mode" /><br />
      <sub>User / Admin mode switch</sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/minise-about.png" alt="About window and integrity check" width="420" /><br />
      <sub>About &amp; integrity check</sub>
    </td>
  </tr>
</table>
