@echo off
setlocal
cd /d "%~dp0"
if "%~1"=="" (
  echo Usage: Run-Review.cmd output-folder
  echo Example: Run-Review.cmd output\20261207-120000
  pause
  exit /b 2
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Review-Scan.ps1" -OutputDir "%~1"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo Review page failed with exit code %RC%.
  pause
  exit /b %RC%
)
exit /b 0
