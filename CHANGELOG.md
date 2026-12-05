# Changelog

## 2.0.0 — 2026-12-05

The first public release under the new name **BootLens · مِنظار** (previously *Startup Guardian*).

### New
- Redesigned modern interface:
  - Sidebar with views and tools.
  - Summary cards.
  - Item icons and a status dot for each item.
  - A details panel.
  - A scan progress overlay.
- **Themes:** Light, Dark, Midnight or follow Windows, plus **8 accent colours**.
- **Program icons:** each item shows its program's real icon, and Windows components show the Windows logo.
- **Recently added** view: new or changed items since the last scan, with a badge.
- **Boot speed** card: last boot, the average of the last 5 boots, the trend, and uptime.
- Filters menu: *Active only*, *Show Windows services*, *Expert mode*.
- **VirusTotal** lookup by SHA-256 hash, and **Open in Windows**, which opens Services, Task Scheduler or the exact Registry key.
- **CSV (Excel)** export.
- **Demo mode** (`-Demo`) with sample data.
- *About* window, app icon, and coloured title bar on Windows 11.

### Security and privacy
- Exported reports hide the user name, PC name, profile path, SIDs and email addresses.
- CSV export is protected against formula injection.
- External tools are started by full path.
- Network paths and network drives are never opened, so the PC can't be tricked into sending its Windows sign-in to an outside server. Items that run from a network location are marked *Suspicious*.
- Custom rules can never unprotect important Windows items, and a bad custom regex can't freeze the app.
- The undo log is checked before use, so a tampered log can never turn off an important item or touch an unknown registry key.
- Settings files with invalid values no longer crash the app.

### Changed
- Data folder moved to `%LOCALAPPDATA%\BootLens`. Data from *Startup Guardian* is copied over automatically on first run.

## 1.x

*Startup Guardian*: first versions, for personal use.
