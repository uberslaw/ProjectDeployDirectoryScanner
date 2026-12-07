@echo off
setlocal
cd /d "%~dp0"
echo Project Deploy scanner
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Scan-ProjectDeploy.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo.
  echo Scan failed with exit code %RC%.
  echo The log path was printed above.
  pause
  exit /b %RC%
)
echo %cmdcmdline% | find /I "/c" >nul
if "%ERRORLEVEL%"=="0" pause
exit /b 0
