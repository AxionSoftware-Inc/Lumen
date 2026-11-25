@echo off
chcp 65001 > nul
title Arvela BIM Revit Connector - O'rnatuvchi
color 0b

echo.
echo  =============================================================
echo    ARVELA BIM CONNECTOR FOR AUTODESK REVIT (2021-2026)
echo    O'rnatish jarayoni boshlanmoqda...
echo  =============================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"

echo.
pause
