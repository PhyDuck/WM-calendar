@echo off
title Licai
cd /d "%~dp0"
if exist "app\server.ps1" goto run
powershell -NoProfile -Command "Write-Host (-join[char[]](0x8bf7,0x5148,0x628a,0x538b,0x7f29,0x5305,0x5b8c,0x6574,0x89e3,0x538b,0xff0c,0x518d,0x53cc,0x51fb,0x8fd9,0x4e2a,0x6587,0x4ef6,0x3002))"
pause
exit /b 1
:run
powershell -NoProfile -ExecutionPolicy Bypass -File "app\server.ps1"
if errorlevel 1 pause
