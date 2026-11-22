@echo off
rem FrameForge: abre o programa na propria janela (ver launcher.ps1).
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0launcher.ps1"
