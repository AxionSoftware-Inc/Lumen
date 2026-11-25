# Arvela BIM Revit Connector - Release Packaging Script
# Ushbu skript foydalanuvchilarga tarqatish uchun tayyor installer ZIP arxivini yaratadi.

param(
    [string]$Version = "1.1.0"
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$releaseDir = Join-Path $scriptDir "releases"
$zipPath = Join-Path $releaseDir "ArvelaBIM_Revit_Connector_v$Version`_Installer.zip"
$stageDir = Join-Path $releaseDir "stage"

Write-Host "Arvela BIM Connector v$Version tarqatish paketi tayyorlanmoqda..." -ForegroundColor Cyan

if (Test-Path $stageDir) {
    Remove-Item -Path $stageDir -Recurse -Force
}
if (-not (Test-Path $releaseDir)) {
    New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null
}
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

# 1. Kerakli fayllarni sahnaga nusxalash
Copy-Item (Join-Path $scriptDir "ArvelaBIM.bundle") -Destination (Join-Path $stageDir "ArvelaBIM.bundle") -Recurse -Force
Copy-Item (Join-Path $scriptDir "Install.cmd") -Destination $stageDir -Force
Copy-Item (Join-Path $scriptDir "Uninstall.cmd") -Destination $stageDir -Force
Copy-Item (Join-Path $scriptDir "install.ps1") -Destination $stageDir -Force
Copy-Item (Join-Path $scriptDir "README_INSTALL.txt") -Destination $stageDir -Force

# 2. ZIP arxivini yaratish
if (Test-Path $zipPath) {
    Remove-Item -Path $zipPath -Force
}

Compress-Archive -Path "$stageDir\*" -DestinationPath $zipPath -CompressionLevel Optimal
Remove-Item -Path $stageDir -Recurse -Force

Write-Host "`n✓ Tarqatish paketi muvaffaqiyatli yaratildi!" -ForegroundColor Green
Write-Host "Fayl: $zipPath" -ForegroundColor Yellow
