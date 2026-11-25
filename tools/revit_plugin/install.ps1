# Arvela BIM Revit Connector - Bir bosqichli O'rnatuvchi (Installer)
# Ushbu skript plaginni Autodesk Revit standart ApplicationPlugins papkasiga o'rnatadi.
# Administrator huquqlari TALAB QILINMAYDI (%APPDATA% ga yoziladi).

param(
    [int]$SingleVersion = 0,
    [switch]$Uninstall = $false
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$bundleSource = Join-Path $scriptDir "ArvelaBIM.bundle"
$pluginsDir = Join-Path $env:APPDATA "Autodesk\ApplicationPlugins"
$targetBundle = Join-Path $pluginsDir "ArvelaBIM.bundle"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Arvela BIM Revit Connector - O'rnatish Dasturi          " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Revit ochiqligini tekshirish
$revitProc = Get-Process -Name "Revit" -ErrorAction SilentlyContinue
if ($revitProc) {
    Write-Warning "Autodesk Revit hozirda ishlab turibdi! Plagin to'liq yangilanishi uchun o'rnatishdan so'ng Revitni qayta ishga tushiring."
}

# 2. O'chirish (Uninstall)
if ($Uninstall) {
    Write-Host "Arvela BIM plagini o'chirilmoqda..." -ForegroundColor Yellow
    if (Test-Path $targetBundle) {
        Remove-Item -Path $targetBundle -Recurse -Force
        Write-Host "✓ ArvelaBIM.bundle o'chirildi: $targetBundle" -ForegroundColor Green
    } else {
        Write-Host "O'chirish uchun o'rnatilgan paket topilmadi." -ForegroundColor Gray
    }
    exit 0
}

# 3. Yagona versiyaga o'rnatish rejimi (Single Version Fallback)
if ($SingleVersion -gt 0) {
    Write-Host "Yagona Revit $SingleVersion versiyasiga o'rnatilmoqda..." -ForegroundColor Cyan
    $versionAddinsDir = Join-Path $env:APPDATA "Autodesk\Revit\Addins\$SingleVersion"
    if (-not (Test-Path $versionAddinsDir)) {
        New-Item -ItemType Directory -Path $versionAddinsDir -Force | Out-Null
    }

    $sourceDll = Join-Path $scriptDir "ArvelaRevitExporter\bin\Release\net8.0-windows\ArvelaRevitExporter.dll"
    if (-not (Test-Path $sourceDll)) {
        $sourceDll = Join-Path $scriptDir "ArvelaRevitExporter\bin\Release\net48\ArvelaRevitExporter.dll"
    }

    $sourceAddin = Join-Path $scriptDir "ArvelaRevitExporter\ArvelaRevitExporter.addin"

    if (Test-Path $sourceDll) {
        Copy-Item $sourceDll -Destination (Join-Path $versionAddinsDir "ArvelaRevitExporter.dll") -Force
        Copy-Item $sourceAddin -Destination (Join-Path $versionAddinsDir "ArvelaRevitExporter.addin") -Force
        Write-Host "✓ Revit $SingleVersion uchun muvaffaqiyatli o'rnatildi: $versionAddinsDir" -ForegroundColor Green
    } else {
        Write-Error "Kompilyatsiya qilingan DLL topilmadi! Iltimos, avval 'build_all.ps1' ni bajaring."
    }
    exit 0
}

# 4. Standart Autodesk Bundle o'rnatish (Tavsiya etilgan: 2021-2026 barcha versiyalar uchun)
if (-not (Test-Path $bundleSource)) {
    Write-Error "ArvelaBIM.bundle papkasi topilmadi: $bundleSource"
}

if (-not (Test-Path $pluginsDir)) {
    New-Item -ItemType Directory -Path $pluginsDir -Force | Out-Null
}

Write-Host "Autodesk ApplicationPlugins papkasiga nusxalanmoqda..." -ForegroundColor Cyan
if (Test-Path $targetBundle) {
    Remove-Item -Path $targetBundle -Recurse -Force
}

Copy-Item -Path $bundleSource -Destination $targetBundle -Recurse -Force

Write-Host "`n✓ Arvela BIM Connector muvaffaqiyatli o'rnatildi! 🎉" -ForegroundColor Green
Write-Host "O'rnatilgan joy: $targetBundle" -ForegroundColor Gray
Write-Host "Qo'llab-quvvatlanadigan versiyalar: Autodesk Revit 2021, 2022, 2023, 2024, 2025, 2026" -ForegroundColor Gray
Write-Host "`nEndi Revitni oching: 'Arvela BIM' yangi ribbon paneli avtomatik paydo bo'ladi!" -ForegroundColor Cyan
