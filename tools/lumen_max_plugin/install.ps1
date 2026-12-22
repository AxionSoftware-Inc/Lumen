param(
    [int]$MaxVersion = 2025,
    [string]$Configuration = "Release",
    [switch]$SkipCliBuild
)

$ErrorActionPreference = "Stop"
$RootDir = $PSScriptRoot
$CliProj = Join-Path $RootDir "LumenPreBakeCli\LumenPreBakeCli.csproj"
$PluginSrc = Join-Path $RootDir "LumenMaxExporter"

if (-not $SkipCliBuild) {
    $env:TMP = "F:\tmp"
    $env:TEMP = "F:\tmp"
    if (!(Test-Path "F:\tmp")) {
        New-Item -ItemType Directory -Path "F:\tmp" | Out-Null
    }
    Write-Host "Building LumenPreBakeCli ($Configuration)..." -ForegroundColor Cyan
    dotnet build $CliProj -c $Configuration --nologo
    if ($LASTEXITCODE -ne 0) {
        throw "dotnet build failed with exit code $LASTEXITCODE"
    }
}

$MaxUserRoot = Join-Path $env:LOCALAPPDATA "Autodesk\3dsMax\$MaxVersion - 64bit\ENU"
if (-not (Test-Path $MaxUserRoot)) {
    throw "3ds Max $MaxVersion user folder not found: $MaxUserRoot (launch 3ds Max once first)."
}

$ScriptsDir = Join-Path $MaxUserRoot "scripts"
$StartupDir = Join-Path $ScriptsDir "startup"
$MacrosDir = Join-Path $MaxUserRoot "usermacros"
$PluginDest = Join-Path $ScriptsDir "LumenMaxExporter"
$PluginBinDest = Join-Path $PluginDest "bin"

New-Item -ItemType Directory -Path $StartupDir, $MacrosDir, $PluginDest, $PluginBinDest -Force | Out-Null

# Deploy Python + MaxScript package
Copy-Item "$PluginSrc\*" $PluginDest -Recurse -Force -Exclude "__pycache__","bin"

# Deploy pre-baker CLI (shared with Revit exporter)
$CliOut = Join-Path $RootDir "LumenPreBakeCli\bin\$Configuration\net8.0-windows"
if (Test-Path $CliOut) {
    Copy-Item "$CliOut\*" $PluginBinDest -Recurse -Force
} else {
    Write-Warning "LumenPreBakeCli build output not found at $CliOut"
}

# Deploy MacroScript with resolved scripts path (use single backslashes for Python raw string)
$McrSrc = Get-Content (Join-Path $RootDir "Lumen3DExporter.mcr") -Raw
$McrOut = $McrSrc.Replace("__LUMEN_SCRIPTS_DIR__", $ScriptsDir.TrimEnd('\'))
$McrDest = Join-Path $MacrosDir "Lumen3DExporter.mcr"
Set-Content -Path $McrDest -Value $McrOut -Encoding UTF8

# Deploy startup loader that registers "Lumen 3D" menu
Copy-Item (Join-Path $RootDir "Lumen3D_Startup.ms") (Join-Path $StartupDir "Lumen3D_Startup.ms") -Force

Write-Host ""
Write-Host "Successfully deployed Lumen 3ds Max Exporter to 3ds Max ${MaxVersion}:" -ForegroundColor Green
Write-Host "  Plugin:  $PluginDest" -ForegroundColor White
Write-Host "  CLI:     $PluginBinDest\LumenPreBakeCli.exe" -ForegroundColor White
Write-Host "  Macro:   $McrDest" -ForegroundColor White
Write-Host "  Startup: $StartupDir\Lumen3D_Startup.ms" -ForegroundColor White
Write-Host ""
Write-Host "Restart 3ds Max $MaxVersion and look for the 'Lumen 3D' menu in the top menu bar." -ForegroundColor Cyan
