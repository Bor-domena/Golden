@echo off
setlocal
set "SCRIPT=%~dp0GoldRepeatSync.ps1"
if not exist "%SCRIPT%" (
  echo Chybi GoldRepeatSync.ps1. Stahni oba soubory do stejne slozky.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Mode Install
if errorlevel 1 pause
