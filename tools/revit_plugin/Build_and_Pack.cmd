@echo off
chcp 65001 > nul
title Arvela BIM Revit Connector - Barcha Versiyalarni Qurish
color 0a

echo.
echo  =============================================================
echo    ARVELA BIM CONNECTOR - MULTI-VERSION BUILD & PACK
echo    Revit 2021, 2022, 2023, 2024, 2025, 2026
echo  =============================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_all.ps1" -UseNuGet
if %errorlevel% neq 0 (
    echo.
    echo [X] Xatolik yuz berdi! Iltimos yuqoridagi logni ko'ring.
    pause
    exit /b %errorlevel%
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0package_release.ps1"

echo.
echo [✓] Jarayon yakunlandi! 'releases' papkasida tayyor ZIP arxiv hosil bo'ldi.
pause
