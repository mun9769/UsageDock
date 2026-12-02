@echo off
cd /d "%~dp0"
if not exist UsageDock.exe call Build.cmd
if not exist UsageDock.exe goto failed
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1"
if not errorlevel 1 exit /b 0
:failed
echo Installation failed.
pause
exit /b 1
