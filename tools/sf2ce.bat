@echo off
rem Build the MEGA65 SF2' Champion Edition ROM files from a MAME sf2ce zip (Windows).
rem Runs sf2ce.ps1 with PowerShell, so no Python is needed.
rem   sf2ce.bat [sf2ce.zip] [-Out arcade\sf2ce]
rem With no arguments it reads sf2ce.zip next to this file and writes arcade\sf2ce here.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sf2ce.ps1" %*
if errorlevel 1 (
  echo ROM build failed.
  if "%~1"=="" pause
  exit /b 1
)
if "%~1"=="" pause
