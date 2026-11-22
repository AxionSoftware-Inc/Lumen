# Arvela BIM Revit 2025 Exporter Plugin Build & Deploy Script
$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $scriptDir

Write-Host "Arvela Revit Exporter kompilyatsiya qilinmoqda..." -ForegroundColor Cyan
dotnet build "ArvelaRevitExporter.csproj" -c Release

$addinDir = "$env:APPDATA\Autodesk\Revit\Addins\2025"
if (-not (Test-Path $addinDir)) {
    New-Item -ItemType Directory -Path $addinDir -Force | Out-Null
}

Copy-Item "ArvelaRevitExporter.addin" -Destination "$addinDir\ArvelaRevitExporter.addin" -Force
Write-Host "Muvaffaqiyatli o'rnatildi! Revit 2025 Addins papkasiga nusxalandi: $addinDir\ArvelaRevitExporter.addin" -ForegroundColor Green
