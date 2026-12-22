@echo off
rem Build the MEGA65 SF2' Hyper Fighting ROM files from a MAME sf2hf or sf2hfu zip (Windows).
rem Runs sf2hf.ps1 with PowerShell, so no Python is needed.
rem   sf2hf.bat [sf2hfu.zip] [-Out arcade\sf2hf]
rem With no arguments it reads sf2hf.zip or sf2hfu.zip next to this file and writes arcade\sf2hf here.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sf2hf.ps1" %*
if errorlevel 1 (
  echo ROM build failed.
  if "%~1"=="" pause
  exit /b 1
)
if "%~1"=="" pause
