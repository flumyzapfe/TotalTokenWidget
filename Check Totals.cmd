@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0TTW.ps1" -ScanOnly
pause
