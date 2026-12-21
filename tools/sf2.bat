@echo off
rem Build the MEGA65 Street Fighter II ROM files from a MAME sf2 zip (Windows).
rem Runs sf2.ps1 with PowerShell, so no Python is needed.
rem   sf2.bat [sf2.zip] [-Out arcade\sf2]
rem With no arguments it reads sf2.zip next to this file and writes arcade\sf2 here.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sf2.ps1" %*
if errorlevel 1 (
  echo ROM build failed.
  if "%~1"=="" pause
  exit /b 1
)
if "%~1"=="" pause
