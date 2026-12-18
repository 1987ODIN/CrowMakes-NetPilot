@echo off
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0NetPilot.ps1"
if errorlevel 1 pause
