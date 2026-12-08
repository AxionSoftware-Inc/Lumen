# Arvela BIM Revit Multi-Version Build Script
# Ushbu skript Revit 2021 dan 2026 gacha bo'lgan barcha versiyalar uchun
# plaginni kompilyatsiya qiladi va ArvelaBIM.bundle papkasiga joylaydi.

param(
    [int[]]$Versions = @(2021, 2022, 2023, 2024, 2025, 2026),
    [string]$Configuration = "Release",
    [switch]$UseNuGet = $false
)

$ErrorActionPreference = "Continue"
$rootDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projPath = Join-Path $rootDir "ArvelaRevitExporter\ArvelaRevitExporter.csproj"
$bundleDir = Join-Path $rootDir "ArvelaBIM.bundle"
$addinTemplate = Join-Path $rootDir "ArvelaRevitExporter\ArvelaRevitExporter.addin"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Arvela BIM Revit Connector - Multi-Version Build Engine  " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$successCount = 0
$failCount = 0

foreach ($v in $Versions) {
    Write-Host "`n>>> Revit $v uchun qurilmoqda (Configuration: $Configuration)..." -ForegroundColor Yellow
    
    $targetTfm = if ($v -ge 2025) { "net8.0-windows" } else { "net48" }
    
    $buildArgs = @(
        "build",
        $projPath,
        "-c", $Configuration,
        "-p:RevitVersion=$v"
    )

    if ($UseNuGet) {
        $buildArgs += "-p:UseRevitNuGet=true"
    }

    & dotnet $buildArgs

    if ($LASTEXITCODE -eq 0) {
        Write-Host "✓ Revit $v muvaffaqiyatli qurildi!" -ForegroundColor Green
        
        # Bundle katalogini tayyorlash
        $targetContentsDir = Join-Path $bundleDir "Contents\$v"
        if (-not (Test-Path $targetContentsDir)) {
            New-Item -ItemType Directory -Path $targetContentsDir -Force | Out-Null
        }

        # Chiqish fayllarini bundle ga nusxalash
        $binDir = Join-Path $rootDir "ArvelaRevitExporter\bin\$Configuration\$targetTfm"
        if (Test-Path $binDir) {
            Get-ChildItem -Path $binDir -File | Where-Object {
                $_.Extension -in @('.dll', '.pdb', '.json') -and
                $_.Name -notmatch '^RevitAPI(UI)?\.dll$'
            } | ForEach-Object {
                Copy-Item $_.FullName -Destination $targetContentsDir -Force
            }
            # .addin faylini nusxalash
            Copy-Item $addinTemplate -Destination (Join-Path $targetContentsDir "ArvelaRevitExporter.addin") -Force
            Write-Host "  -> ArvelaBIM.bundle\Contents\$v papkasiga ko'chirildi" -ForegroundColor Gray
        }

        $successCount++
    } else {
        Write-Host "✕ Revit $v kompilyatsiyasida xatolik yuz berdi" -ForegroundColor Red
        $failCount++
    }
}

Write-Host "`n----------------------------------------------------------" -ForegroundColor Cyan
Write-Host "Natija: $successCount ta versiya muvaffaqiyatli, $failCount ta xatolik." -ForegroundColor $(if ($failCount -eq 0) { "Green" } else { "Yellow" })
Write-Host "Autodesk Paketi tayyor: $bundleDir" -ForegroundColor Cyan
Write-Host "----------------------------------------------------------`n"
