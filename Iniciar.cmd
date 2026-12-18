@echo off
start "" powershell.exe -WindowStyle Hidden -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0NetPilot.ps1"
