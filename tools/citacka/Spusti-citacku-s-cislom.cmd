@echo off
chcp 65001 >nul
title Most pre citacku kariet (s cislom karty)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0citacka-most.ps1" -UkazUid %*
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" echo Most skoncil s kodom %RC%.
pause
exit /b %RC%
