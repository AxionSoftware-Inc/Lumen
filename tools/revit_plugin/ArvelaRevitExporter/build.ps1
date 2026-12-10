# Kanso Revit Connector Build, Code-Sign & Deploy Script
param(
    [int]$RevitVersion = 2025,
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $scriptDir

Write-Host "Kanso Revit Connector (Revit $RevitVersion) kompilyatsiya qilinmoqda..." -ForegroundColor Cyan
dotnet build "ArvelaRevitExporter.csproj" -c $Configuration -p:RevitVersion=$RevitVersion

$targetTfm = if ($RevitVersion -ge 2025) { "net8.0-windows" } else { "net48" }
$outputDll = Join-Path $scriptDir "bin\$Configuration\$targetTfm\ArvelaRevitExporter.dll"

# Create or reuse Kanso Code Signing Certificate and trust it locally so Revit loads silently
$certSubject = "CN=Kanso Studio, O=Kanso BIM"
$cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
    Where-Object { $_.Subject -eq $certSubject -and $_.NotAfter -gt (Get-Date) } |
    Select-Object -First 1

if (-not $cert) {
    Write-Host "Kanso Studio raqamli imzo sertifikati yaratilmoqda..." -ForegroundColor Yellow
    $cert = New-SelfSignedCertificate `
        -Type CodeSigningCert `
        -Subject $certSubject `
        -FriendlyName "Kanso Studio Revit Add-in" `
        -CertStoreLocation "Cert:\CurrentUser\My" `
        -NotAfter (Get-Date).AddYears(5)
}

$cerPath = Join-Path $scriptDir "KansoCodeSigning.cer"
Export-Certificate -Cert $cert -FilePath $cerPath -Force | Out-Null
Import-Certificate -FilePath $cerPath -CertStoreLocation "Cert:\CurrentUser\Root" | Out-Null
Import-Certificate -FilePath $cerPath -CertStoreLocation "Cert:\CurrentUser\TrustedPublisher" | Out-Null

if (Test-Path $outputDll) {
    $sig = Set-AuthenticodeSignature -FilePath $outputDll -Certificate $cert -HashAlgorithm SHA256
    Write-Host "DLL imzolandi: $($sig.Status)" -ForegroundColor Green
}

$addinDir = "$env:APPDATA\Autodesk\Revit\Addins\$RevitVersion"
if (-not (Test-Path $addinDir)) {
    New-Item -ItemType Directory -Path $addinDir -Force | Out-Null
}

if (Test-Path $outputDll) {
    Copy-Item $outputDll -Destination "$addinDir\ArvelaRevitExporter.dll" -Force
}
Copy-Item "ArvelaRevitExporter.addin" -Destination "$addinDir\ArvelaRevitExporter.addin" -Force

Write-Host "Muvaffaqiyatli imzolandi va o'rnatildi! Revit $RevitVersion Addins: $addinDir" -ForegroundColor Green
