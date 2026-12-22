BootLens  (version 1.1)
Made by oPrelance — open source, MIT License
Project page: https://github.com/oPrelance/BootLens
==================================================

What is it?
A Windows 10/11 app that puts everything running in the background and at startup
in one window:
  - Services
  - Startup programs (registry Run keys + Startup folders + Microsoft Store apps)
  - Scheduled tasks (third-party ones + Windows telemetry tasks)

Each item gets one of 5 categories, with a plain-language reason:
  Suspicious — check it : runs from Temp / Downloads / Recycle Bin / a network location,
                          a hidden or encoded PowerShell command, or an unsigned file in AppData
  Safe to disable       : telemetry, Xbox, Fax, game and chat launchers at boot, leftovers...
  Depends on usage      : printing, Bluetooth, search, camera, remote desktop, cloud sync...
  Important             : core system, network, audio, security, updates, keyboard
  No impact             : Windows services that only run when needed

How to run
  1) If you downloaded the zip: right-click it > Properties > tick "Unblock" > OK, then extract it.
  2) Double-click BootLens.bat and accept the administrator prompt.
  Without administrator rights you can view everything and manage your own startup programs.
  To try it without changing anything: run  BootLens.bat -Demo  (sample data).

Quick start
  1) Click "Create restore point" (extra backup).
  2) Click the "Safe to disable" card and review the list.
  3) "Select recommended" > "Apply to selected".
  4) Restart your PC.
  Changed your mind? "Disabled by me" > "Restore original", or "Undo all changes".

Views (left sidebar)
  - All items       : everything, sorted by importance.
  - Disabled by me  : everything you turned off, with the date. Restore one or many exactly as they were.
  - Recently added  : what was added or changed since the last scan — useful for spotting
                      programs that add themselves to startup without asking.

For each item
  Its real program icon (Windows components show the Windows logo), publisher, digital
  signature, memory use, command and location, plus buttons for:
  - File location         - Google: search to find out what it is
  - VirusTotal: checks the file's SHA-256 fingerprint only — the file is never uploaded
  - Open in Windows: Services / Task Scheduler / the exact Registry key

Boot speed
  - The "Boot delay" column shows how many seconds each program adds to your boot (an estimate).
  - "Boot report" compares your boot before and after your changes.
  - Turn on "Automatic monitoring" in Settings to measure each boot and get a notification when a
    program adds itself to startup. It runs for seconds, then closes. Off until you turn it on.
  - Removing BootLens: turn monitoring off first, then delete the folder.

Safety
  - Important items are locked unless you turn on "Expert mode" (in Filters) and confirm.
  - Startup programs are disabled the same way Task Manager does it (nothing is deleted).
  - Services: "Disable" = never runs, "Manual" = runs only when a program needs it (the safest choice).
  - Every change is recorded and can be undone.

Privacy
  - No internet connection and no data collection. A browser opens only when you click a link button.
  - Your data stays on your PC in:  %LOCALAPPDATA%\BootLens\
      settings.json          settings
      changes.json           change log (for undo)
      disabled-by-me.json    the "Disabled by me" list
      seen.json              used for "Recently added"
  - Reports (HTML and Excel) are saved to Documents without your user name, PC name or
    profile folder, so you can share them safely.

Settings (bottom of the sidebar)
  - Language: Arabic / English (the layout stays the same in both)
  - Theme: Light / Dark / Midnight / System — and 8 accent colours
  - Text size: 90% to 150% (or A- / A+, Ctrl + mouse wheel, Ctrl and + / -, Ctrl+0 for 100%)
  - Show neutral Windows services, ask before each change
  - Open the data folder, clear the "Disabled by me" list

Shortcuts
  F5 rescan  -  Ctrl+F search  -  Enter in the search box = Google search
  Esc clear search / close details
  Space = tick / untick the selected row

Custom rules
  Copy rules-custom.example.txt as rules-custom.txt next to the app and add your own
  classifications (instructions are inside the file).

Files
  BootLens.bat                 starts the app
  BootLens.ps1                 the app itself (PowerShell + WPF, nothing to install)
  rules-custom.example.txt     custom rules example
  README.txt                   this file (English)
  اقرأني.txt                   the same guide in Arabic
  LICENSE                      MIT license
