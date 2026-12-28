@echo off
rem ============================================================
rem  RIGKIT - ONE-TIME SETUP (run this once)
rem  Creates a Scheduled Task so the toolkit launches
rem  ELEVATED with ZERO UAC prompts on every launch.
rem  (Windows cannot silently elevate on its own - this is
rem   the standard workaround. Run this file once as admin.)
rem ============================================================

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting admin rights for one-time setup...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

schtasks /create /tn "RIGKIT_Elevated" /tr "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%~dp0RigKit.ps1\"" /sc once /st 00:00 /rl highest /it /f
if %errorlevel% equ 0 (
    echo.
    echo [OK] Scheduled task 'RIGKIT_Elevated' created.
    echo      Future launches via Launch_RigKit.bat = NO UAC prompt.
    echo      NOTE: if you move this folder, re-run this setup file.
) else (
    echo.
    echo [FAIL] Could not create scheduled task. Launch_RigKit.bat will fall back to normal UAC elevation.
)
echo.
pause
