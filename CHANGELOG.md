# Changelog

## 1.1 — 2026-12-22

### New
- **Boot delay in seconds for each program**, for example "≈ 5.2 s". BootLens watches who keeps the PC busy after sign-in and divides every busy second among the programs by their share of the work. It shows the median of your last 5 boots. This is a careful estimate; the before and after result below is the real measurement.
- **Expected saving:** the page, the boot report and the selection bar tell you how many seconds turning things off could save.
- **Boot report:** a chart of your last boots, a clear before and after result ("9.9 s faster"), and the five programs that delay your boot the most. It says so when there is no real difference, or not enough data yet.
- **Alerts:** a normal Windows notification when a program adds itself to startup, or when something you turned off turns itself back on. Suspicious items get a stronger warning. What you turn on yourself in BootLens is not announced.
- **Automatic monitoring** (off until you turn it on) does the measuring and the alerts. It is a scheduled task with normal rights that runs after sign-in and every 30 minutes, then closes.
- **Microsoft Store apps** that start with Windows are now listed, with their icons, and can be turned off and restored.
- Messages and questions use the app's own theme, and warnings default to *No*.
- The *Apply* button shows how many items are ticked, and ticked rows are highlighted.
- Right-click menu: the main action (disable, enable or restore) comes first.
- *Check for updates* in the About window, which opens the release page in your browser.
- Cleaner sidebar, a close button (or `Esc`) for the details panel, and visible keyboard focus everywhere.
- `BootLens.bat` accepts options, for example `BootLens.bat -Demo`.

### Fixed
- Text is sharp at every size. Above 100% it used to look slightly blurry.
- With large text or a small window the layout becomes compact, so the table always stays visible and nothing is cut off.
- The *Boot speed* card no longer shows a measurement that is months old as the "last boot". Windows 11 often stops measuring, so BootLens now measures by itself.
- Undo now works for per-user services after a restart. Windows renames them at every sign-in.
- Turning off a per-user service now also changes its template, so the change should last after the next sign-in.
- *Undo all* restores each item once, straight to its original state, and no longer reports its own entries as modified.
- *Recently added* no longer lists admin-only tasks, returning items or updated versions as new.
- PowerShell, cmd and similar items no longer show the memory of unrelated windows. Discord-style launchers now show as running correctly.
- Saving the settings no longer resets a text size such as 120% to 100%.
- A service that hangs while stopping no longer freezes the app.
- Start options such as `-Lang` and `-Theme` are kept when the app restarts as administrator.
- A damaged data file no longer stops the scan.

### Security
- Links open in your normal browser without administrator rights.
- The undo log is saved in two steps with a backup copy, so a crash can't destroy it.
- Only one copy of the app runs at a time.

## 1.0 — 2026-12-05

*(First published under the number 2.0.0.)*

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

## Before 1.0

*Startup Guardian*: first versions, for personal use.
