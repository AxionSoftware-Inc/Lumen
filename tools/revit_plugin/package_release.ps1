# Arvela BIM Revit Connector - Release Packaging Script
# Ushbu skript foydalanuvchilarga tarqatish uchun tayyor installer ZIP arxivini yaratadi.

param(
    [string]$Version = "1.1.1"
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$releaseDir = Join-Path $scriptDir "releases"
$bundleDir = Join-Path $scriptDir "ArvelaBIM.bundle"
if (-not (Test-Path -LiteralPath $releaseDir)) {
    New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null
}
$zipPath = Join-Path $releaseDir "ArvelaBIM_Revit_Connector_v$Version`_Installer.zip"
$tempPath = Join-Path $releaseDir "ArvelaBIM_Revit_Connector_v$Version`_Installer.tmp.zip"

if (Test-Path -LiteralPath $tempPath) { Remove-Item -LiteralPath $tempPath -Force }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::Open($tempPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    Get-ChildItem -LiteralPath $bundleDir -Recurse -File | ForEach-Object {
        $relative = $_.FullName.Substring($scriptDir.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $relative) | Out-Null
    }
    foreach ($name in @('Install.cmd', 'Uninstall.cmd', 'install.ps1', 'README_INSTALL.txt')) {
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, (Join-Path $scriptDir $name), $name) | Out-Null
    }
}
finally { $archive.Dispose() }

if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
Move-Item -LiteralPath $tempPath -Destination $zipPath
Write-Output $zipPath
