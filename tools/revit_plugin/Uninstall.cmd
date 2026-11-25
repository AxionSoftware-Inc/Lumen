@echo off
chcp 65001 > nul
title Arvela BIM Revit Connector - O'chirish
color 0c

echo.
echo  =============================================================
echo    ARVELA BIM CONNECTOR FOR AUTODESK REVIT
echo    Plaginni kompyuterdan o'chirish (Uninstall)
echo  =============================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Uninstall

echo.
pause
