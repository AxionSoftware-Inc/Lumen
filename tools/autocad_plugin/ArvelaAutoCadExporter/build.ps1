param(
  [string[]]$Versions = @("2024", "2025")
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dist = Join-Path $Root "dist\ArvelaBIM_AutoCAD_Connector.bundle"

if (Test-Path $Dist) { Remove-Item -Recurse -Force $Dist }
New-Item -ItemType Directory -Force -Path $Dist | Out-Null
Copy-Item (Join-Path $Root "PackageContents.xml") (Join-Path $Dist "PackageContents.xml")

foreach ($ver in $Versions) {
  Write-Host "Building ArvelaAutoCadExporter for AutoCAD $ver..." -ForegroundColor Cyan
  dotnet build (Join-Path $Root "ArvelaAutoCadExporter.csproj") -c Release -p:AutoCadVersion=$ver
  $tf = if ([int]$ver -ge 2025) { "net8.0-windows" } else { "net48" }
  $outDir = Join-Path $Dist "Contents\$ver"
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  Copy-Item (Join-Path $Root "bin\Release\$tf\ArvelaAutoCadExporter.dll") $outDir
}

Write-Host "`nBundle ready: $Dist" -ForegroundColor Green
Write-Host "Copy this folder to: %APPDATA%\Autodesk\ApplicationPlugins\ArvelaBIM_AutoCAD_Connector.bundle"
