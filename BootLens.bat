@echo off
rem BootLens launcher - opens the app (Windows will ask for administrator rights)
rem Full path to Windows PowerShell so a file with the same name in this folder is never used
rem Options work here too, for example:  BootLens.bat -Demo
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0BootLens.ps1" %*
