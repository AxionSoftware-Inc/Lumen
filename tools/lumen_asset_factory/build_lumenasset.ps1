param(
  [Parameter(Mandatory=$true)][string]$InputFile,
  [Parameter(Mandatory=$true)][string]$AssetId,
  [string]$Title = "",
  [ValidateSet("sofas","chairs","tables","lighting","decor","exterior")][string]$Category = "sofas",
  [int]$TargetTris = 3500,
  [int]$TexSize = 512,
  [double]$Scale = 1.0,
  [string]$OutFile = "",
  [switch]$PushToTablet
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$blender = Get-ChildItem "C:\Program Files\Blender Foundation" -Recurse -Filter "blender.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (-not $blender) {
  throw "Blender topilmadi. C:\Program Files\Blender Foundation ichiga Blender o'rnating."
}

$resolvedInput = (Resolve-Path $InputFile).Path
if (-not $Title) { $Title = $AssetId }
if (-not $OutFile) {
  $outDir = Join-Path $scriptDir "out"
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  $OutFile = Join-Path $outDir "$AssetId.lumenasset"
}

$stageDir = Join-Path ([System.IO.Path]::GetTempPath()) ("lumen_asset_" + $AssetId + "_" + [guid]::NewGuid().ToString("N").Substring(0,6))
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null

try {
  Write-Host "[1/2] High-Poly -> Low-Poly + Normal/ORM Bake & 3x LOD ($TargetTris tris)..."
  & $blender --background --python (Join-Path $scriptDir "blender_bake_asset.py") -- `
    --input $resolvedInput `
    --output-dir $stageDir `
    --id $AssetId `
    --title $Title `
    --category $Category `
    --target-tris $TargetTris `
    --tex-size $TexSize `
    --scale $Scale

  if ($LASTEXITCODE -ne 0) { throw "Blender bake failed with exit code $LASTEXITCODE" }

  Write-Host "[2/2] Paketlash (.lumenasset)..."
  python (Join-Path $scriptDir "pack_lumenasset.py") --stage-dir $stageDir --output $OutFile
  if ($LASTEXITCODE -ne 0) { throw "Packaging failed" }

  if ($PushToTablet) {
    $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    if (Test-Path $adb) {
      & $adb push $OutFile "/sdcard/Download/$AssetId.lumenasset"
      Write-Host "Planshetga yuborildi: /sdcard/Download/$AssetId.lumenasset"
    }
  }
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $stageDir
}
