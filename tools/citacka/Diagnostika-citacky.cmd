@echo off
chcp 65001 >nul
title Diagnostika citacky kariet
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0citacka-most.ps1" -Diagnostika %*
echo.
pause
