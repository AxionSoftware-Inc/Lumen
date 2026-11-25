# Arvela BIM Revit Exporter Plugin Quick Build & Deploy Script
param(
    [int]$RevitVersion = 2025,
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $scriptDir

Write-Host "Arvela Revit Exporter (Revit $RevitVersion) kompilyatsiya qilinmoqda..." -ForegroundColor Cyan
dotnet build "ArvelaRevitExporter.csproj" -c $Configuration -p:RevitVersion=$RevitVersion

$addinDir = "$env:APPDATA\Autodesk\Revit\Addins\$RevitVersion"
if (-not (Test-Path $addinDir)) {
    New-Item -ItemType Directory -Path $addinDir -Force | Out-Null
}

$targetTfm = if ($RevitVersion -ge 2025) { "net8.0-windows" } else { "net48" }
$outputDll = "bin\$Configuration\$targetTfm\ArvelaRevitExporter.dll"

if (Test-Path $outputDll) {
    Copy-Item $outputDll -Destination "$addinDir\ArvelaRevitExporter.dll" -Force
}
Copy-Item "ArvelaRevitExporter.addin" -Destination "$addinDir\ArvelaRevitExporter.addin" -Force

Write-Host "Muvaffaqiyatli o'rnatildi! Revit $RevitVersion Addins papkasiga nusxalandi: $addinDir" -ForegroundColor Green
