@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0TTW.ps1" -Stop
timeout /t 2 >nul
