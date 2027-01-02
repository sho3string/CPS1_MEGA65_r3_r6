@echo off
rem Build the MEGA65 Ghouls'n Ghosts ROM files from a MAME ghouls zip (Windows).
rem Runs ghouls.ps1 with PowerShell, so no Python is needed.
rem   ghouls.bat [ghouls.zip] [-Out arcade\ghouls]
rem With no arguments it reads ghouls.zip next to this file and writes arcade\ghouls here.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ghouls.ps1" %*
if errorlevel 1 (
  echo ROM build failed.
  if "%~1"=="" pause
  exit /b 1
)
if "%~1"=="" pause
