@echo off
rem ============================================================
rem  RIGKIT - One-Click Launcher
rem  Mode A: Scheduled Task exists  -> launches elevated, ZERO UAC
rem  Mode B: No task (first run)    -> one UAC prompt, then elevated
rem ============================================================

schtasks /query /tn "RIGKIT_Elevated" >nul 2>&1
if %errorlevel% equ 0 (
    rem Task installed -> silent elevated launch, no UAC at all
    schtasks /run /tn "RIGKIT_Elevated" >nul 2>&1
    exit /b
)

rem No task yet -> self-elevate once (single UAC click)
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

where wt.exe >nul 2>&1
if %errorlevel% equ 0 (
    wt.exe powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0RigKit.ps1"
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0RigKit.ps1"
)
