# Arvela BIM Revit Connector - Universal Installer
# Ushbu skript plaginni istalgan Windows kompyuteriga (Revit 2021-2026) o'rnatadi.
# Standart rejimda Administrator huquqlari TALAB QILINMAYDI (%APPDATA% ga o'rnatiladi).

param(
    [switch]$AllUsers = $false,
    [switch]$Uninstall = $false,
    [int]$SingleVersion = 0,
    [switch]$ForceBuild = $false
)

$ErrorActionPreference = "Continue"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$bundleSource = Join-Path $scriptDir "ArvelaBIM.bundle"

# O'rnatish manzili:
# - Barcha foydalanuvchilar (All Users): %PROGRAMDATA%\Autodesk\ApplicationPlugins
# - Joriy foydalanuvchi (Current User): %APPDATA%\Autodesk\ApplicationPlugins (Standart)
$targetBaseDir = if ($AllUsers) {
    Join-Path $env:ProgramData "Autodesk\ApplicationPlugins"
} else {
    Join-Path $env:APPDATA "Autodesk\ApplicationPlugins"
}
$targetBundle = Join-Path $targetBaseDir "ArvelaBIM.bundle"

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "       Arvela BIM Connector - Universal O'rnatuvchi       " -ForegroundColor Cyan
Write-Host "  Autodesk Revit 2021, 2022, 2023, 2024, 2025, 2026      " -ForegroundColor DarkCyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host ""

# 1. O'chirish (Uninstall) jarayoni
if ($Uninstall) {
    Write-Host "[-] Arvela BIM plagini tizimdan o'chirilmoqda..." -ForegroundColor Yellow
    $removed = $false

    # Current User bundle
    $userBundle = Join-Path $env:APPDATA "Autodesk\ApplicationPlugins\ArvelaBIM.bundle"
    if (Test-Path $userBundle) {
        Remove-Item -Path $userBundle -Recurse -Force
        Write-Host "  ✓ Foydalanuvchi paketi o'chirildi: $userBundle" -ForegroundColor Green
        $removed = $true
    }

    # All Users bundle
    $allUsersBundle = Join-Path $env:ProgramData "Autodesk\ApplicationPlugins\ArvelaBIM.bundle"
    if (Test-Path $allUsersBundle) {
        Remove-Item -Path $allUsersBundle -Recurse -Force
        Write-Host "  ✓ Umumiy paket o'chirildi: $allUsersBundle" -ForegroundColor Green
        $removed = $true
    }

    # Legacy Addins kataloglari
    2021..2026 | ForEach-Object {
        $legacyAddin = Join-Path $env:APPDATA "Autodesk\Revit\Addins\$_\ArvelaRevitExporter.addin"
        if (Test-Path $legacyAddin) {
            Remove-Item -Path $legacyAddin -Force
            Write-Host "  ✓ Revit $_ addin o'chirildi: $legacyAddin" -ForegroundColor Green
            $removed = $true
        }
    }

    if ($removed) {
        Write-Host "`n✓ Arvela BIM plagini to'liq muvaffaqiyatli o'chirildi!" -ForegroundColor Green
    } else {
        Write-Host "Tizimda o'rnatilgan Arvela BIM plagini topilmadi." -ForegroundColor Gray
    }
    exit 0
}

# 2. Ishlab turgan Revit jarayonini tekshirish
$revitProc = Get-Process -Name "Revit" -ErrorAction SilentlyContinue
if ($revitProc) {
    Write-Warning "DIQQAT: Autodesk Revit hozirda ochiq turibdi!"
    Write-Warning "Fayllar to'g'ri yangilanishi uchun o'rnatish tugagach Revitni qayta ishga tushiring.`n"
}

# 3. Kompyuterda o'rnatilgan Revit versiyalarini aniqlash
Write-Host "[1/3] Kompyuterda o'rnatilgan Revit versiyalari aniqlanmoqda..." -ForegroundColor Cyan
$detectedVersions = @()
2021..2026 | ForEach-Object {
    $ver = $_
    $regPath = "HKLM:\SOFTWARE\Autodesk\Revit\$ver"
    $progPath = "C:\Program Files\Autodesk\Revit $ver\Revit.exe"
    if ((Test-Path $regPath) -or (Test-Path $progPath)) {
        $detectedVersions += $ver
        Write-Host "  ✓ Autodesk Revit $ver aniqlandi!" -ForegroundColor Green
    }
}

if ($detectedVersions.Count -eq 0) {
    Write-Host "  ! Revit standart katalogda aniqlanmadi (yoki boshqa papkaga o'rnatilgan)." -ForegroundColor Yellow
    Write-Host "  Paket barcha versiyalar (2021-2026) uchun tayyorlanadi." -ForegroundColor Gray
    $detectedVersions = @(2021, 2022, 2023, 2024, 2025, 2026)
}

# 4. DLL fayllar mavjudligini tekshirish yoki avtomatik kompilyatsiya qilish
Write-Host "`n[2/3] Plagin binar modullari (DLL) tekshirilmoqda..." -ForegroundColor Cyan
$needBuild = $ForceBuild
$missingDlls = @()

foreach ($ver in $detectedVersions) {
    $dllPath = Join-Path $bundleSource "Contents\$ver\ArvelaRevitExporter.dll"
    if (-not (Test-Path $dllPath)) {
        $missingDlls += $ver
    }
}

if ($missingDlls.Count -gt 0 -or $needBuild) {
    Write-Host "  Binar fayllar tayyorlanmagan versiyalar: $($missingDlls -join ', ')" -ForegroundColor Yellow
    Write-Host "  Avtomatik kompilyatsiya tekshirilmoqda (.NET SDK)..." -ForegroundColor Gray

    $dotnetCmd = Get-Command "dotnet" -ErrorAction SilentlyContinue
    if ($dotnetCmd) {
        Write-Host "  .NET SDK topildi! Barcha versiyalar uchun kompilyatsiya boshlanmoqda..." -ForegroundColor Green
        $buildScript = Join-Path $scriptDir "build_all.ps1"
        if (Test-Path $buildScript) {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $buildScript -Versions $detectedVersions -UseNuGet
        }
    } else {
        Write-Host "  [!] Ushbu kompyuterda .NET SDK topilmadi." -ForegroundColor Yellow
        Write-Host "  Agar siz dasturchi bo'lsangiz, .NET 8.0 SDK o'rnating yoki oldindan" -ForegroundColor Yellow
        Write-Host "  kompilyatsiya qilingan 'ArvelaBIM.bundle' paketidan foydalaning." -ForegroundColor Yellow
    }
} else {
    Write-Host "  ✓ Barcha kerakli versiyalar uchun DLL fayllar tayyor!" -ForegroundColor Green
}

# 5. Autodesk ApplicationPlugins katalogiga o'rnatish
Write-Host "`n[3/3] Plagin Autodesk ApplicationPlugins katalogiga joylashtirilmoqda..." -ForegroundColor Cyan

if (-not (Test-Path $targetBaseDir)) {
    New-Item -ItemType Directory -Path $targetBaseDir -Force | Out-Null
}

try {
    if (Test-Path $targetBundle) {
        Remove-Item -Path $targetBundle -Recurse -Force -ErrorAction SilentlyContinue
    }
    Copy-Item -Path $bundleSource -Destination $targetBundle -Recurse -Force
    Write-Host "  ✓ Paket nusxalandi: $targetBundle" -ForegroundColor Green
} catch {
    Write-Error "Fayllarni nusxalashda xatolik: $_"
    exit 1
}

# 6. Muvaffaqiyatli yakunlash xabari
Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "    ✓ ARVELA BIM CONNECTOR MUVAFFAQIYATLI O'RNATILDI! 🎉   " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "O'rnatilgan manzil: $targetBundle" -ForegroundColor Gray
Write-Host "Qo'llab-quvvatlanadi: Autodesk Revit 2021, 2022, 2023, 2024, 2025, 2026" -ForegroundColor Gray
Write-Host "`nFOYDALANISH UCHUN:" -ForegroundColor Cyan
Write-Host "1. Autodesk Revit dasturini oching."
Write-Host "2. Yuqoridagi asosiy tasmada (Ribbon) yangi 'Arvela BIM' bo'limi paydo bo'ladi."
Write-Host "3. 'Planshetga Uzatish' tugmasini bosing va planshetingiz IP manziliga bir zumda modelni yuboring!"
Write-Host "==========================================================`n"
