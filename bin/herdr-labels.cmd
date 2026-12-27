@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0herdr-labels.ps1" %*
exit /b %ERRORLEVEL%
