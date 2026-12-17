param(
    [int]$RevitVersion = 2025,
    [string]$Configuration = "Release",
    [switch]$SkipSign
)

$ErrorActionPreference = "Stop"

$RootDir = $PSScriptRoot
$ProjPath = Join-Path $RootDir "LumenRevitExporter\LumenRevitExporter.csproj"
$env:TMP = "F:\tmp"
$env:TEMP = "F:\tmp"
if (!(Test-Path "F:\tmp")) {
    New-Item -ItemType Directory -Path "F:\tmp" | Out-Null
}

Write-Host "Building LumenRevitExporter for Revit $RevitVersion ($Configuration)..." -ForegroundColor Cyan
dotnet build $ProjPath -c $Configuration -p:RevitVersion=$RevitVersion --nologo
if ($LASTEXITCODE -ne 0) {
    throw "dotnet build failed with exit code $LASTEXITCODE"
}

$Tfm = if ($RevitVersion -ge 2025) { "net8.0-windows" } else { "net48" }
$BuildOut = Join-Path $RootDir "LumenRevitExporter\bin\$Configuration\$Tfm"
$DllPath = Join-Path $BuildOut "LumenRevitExporter.dll"
$AddinSrc = Join-Path $RootDir "LumenRevitExporter\LumenRevitExporter.addin"

if (!(Test-Path $DllPath)) {
    throw "Expected output DLL not found at $DllPath"
}

if (-not $SkipSign) {
    $CertSubject = "CN=LumenRevitExporterDev"
    $Cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
        Where-Object { $_.Subject -eq $CertSubject } |
        Select-Object -First 1

    if ($null -eq $Cert) {
        Write-Host "Creating self-signed Authenticode certificate ($CertSubject)..." -ForegroundColor Yellow
        $Cert = New-SelfSignedCertificate `
            -Subject $CertSubject `
            -Type CodeSigningCert `
            -CertStoreLocation Cert:\CurrentUser\My `
            -NotAfter (Get-Date).AddYears(5)
    }

    $StoreTP = New-Object System.Security.Cryptography.X509Certificates.X509Store("TrustedPublisher", "CurrentUser")
    $StoreTP.Open("ReadWrite")
    if (-not ($StoreTP.Certificates | Where-Object { $_.Thumbprint -eq $Cert.Thumbprint })) {
        $StoreTP.Add($Cert)
    }
    $StoreTP.Close()

    $sig = Set-AuthenticodeSignature -FilePath $DllPath -Certificate $Cert -HashAlgorithm SHA256
    Write-Host "Code-signing status: $($sig.Status)" -ForegroundColor Green
}

$AddinDestDir = Join-Path $env:APPDATA "Autodesk\Revit\Addins\$RevitVersion"
$SubFolder = Join-Path $AddinDestDir "LumenRevitExporter"
New-Item -ItemType Directory -Path $AddinDestDir -Force | Out-Null
New-Item -ItemType Directory -Path $SubFolder -Force | Out-Null

# Keep DLL + deps in Addins\RevitVersion\ (as declared by <Assembly>LumenRevitExporter.dll</Assembly>)
Copy-Item $DllPath (Join-Path $AddinDestDir "LumenRevitExporter.dll") -Force
$DepsJson = Join-Path $BuildOut "LumenRevitExporter.deps.json"
if (Test-Path $DepsJson) {
    Copy-Item $DepsJson (Join-Path $AddinDestDir "LumenRevitExporter.deps.json") -Force
}
Copy-Item $AddinSrc (Join-Path $AddinDestDir "LumenRevitExporter.addin") -Force

Write-Host ""
Write-Host "Successfully deployed LumenRevitExporter to:" -ForegroundColor Green
Write-Host "  $AddinDestDir\LumenRevitExporter.addin" -ForegroundColor White
Write-Host "  $AddinDestDir\LumenRevitExporter.dll" -ForegroundColor White
