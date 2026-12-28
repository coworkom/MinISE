# MinISE

Lightweight, portable PowerShell 7 ISE replacement built with WPF and AvalonEdit. No Electron, no heavy installer.

## Install

```powershell
irm [https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1](https://raw.githubusercontent.com/coworkom/MinISE/main/install.ps1) | iex
```

## Features

- **Native PowerShell 7 console** with **F5** (run script) and **F8** (run selection or current line)
- **Live syntax checking** with inline error underlines in the editor
- **Script analysis panel**: inspect modules, commands, syntax errors, and generate a text report
- **Commands bank & history**: browse command help, insert commands directly, and recall previous executions
- **Multi-tab editor**: recent files, configurable save-before-run prompt, extended Open / Save As filters, and automatic UTF-8 encoding (with BOM for PowerShell, without BOM for web/Python files)
- **One-click User / Admin toggle** to switch elevation mode
- **Portable & verifiable**: self-contained script with built-in SHA-256 integrity check and update manifest (`MinISE-latest.json`)
- **Handy quick-edit extras** *(not meant to replace dedicated editors like Notepad++)*: plain-text mode plus basic AvalonEdit highlighting for common formats (`.py`, `.html`/`.htm`, `.php`, `.css`, `.js`, `.json`, `.xml`, `.md`). `.html`/`.htm` opens in the default browser on **F5**, basic `.py` scripts run via **F5 / F8** (with auto-indent and guides), and `.php`/web/text files are safely blocked from PowerShell execution.

## Quick Start

- **Requirements**: Windows 10/11 or Windows Server, PowerShell 7 (`pwsh`). *Optional: Python 3 in `PATH`.*
- **Download**: grab `MinISE.ps1`, `ICSharpCode.AvalonEdit.dll`, and `MinISE.ico` from [Releases](https://github.com/coworkom/MinISE/releases/latest), or run `install.ps1`.
- **Launch**: `pwsh -File .\MinISE.ps1` *(requires PowerShell 7, not Windows PowerShell 5.1)*.

## Screenshots

### Main Interface
<p align="center">
  <img src="screenshots/minise-main.png" alt="MinISE main interface" width="850" />
</p>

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
      <img src="screenshots/minise-analysis-text-report.png" alt="Script analysis - text report" width="420" /><br />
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

