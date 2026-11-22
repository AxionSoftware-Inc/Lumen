# Watches for latest_revit_export.json or any newly exported .json/.arvela and pushes to tablet
param(
    [string]$TargetFile = "D:\BIM-Mobile\latest_revit_export.json",
    [string]$DeviceIp = "192.168.8.102:5555"
)

Write-Host "Revit eksport faylini kutyapman ($TargetFile)..." -ForegroundColor Cyan

while (-not (Test-Path $TargetFile)) {
    Start-Sleep -Milliseconds 500
}

Write-Host "Yangi eksport topildi! Hajmi: $((Get-Item $TargetFile).Length) bayt" -ForegroundColor Green
Write-Host "Planshetga ($DeviceIp) uzatilmoqda..." -ForegroundColor Cyan

# 1. Push to sdcard
adb -s $DeviceIp push $TargetFile /sdcard/Download/revit_export.json

# 2. Push directly to app projects directory
adb -s $DeviceIp shell "run-as com.example.viewer_flutter cp /sdcard/Download/revit_export.json files/projects/Revit_Project.json"

# 3. Restart app on tablet to load the new project
adb -s $DeviceIp shell am force-stop com.example.viewer_flutter
Start-Sleep -Seconds 1
adb -s $DeviceIp shell monkey -p com.example.viewer_flutter -c android.intent.category.LAUNCHER 1

Write-Host "Planshetda loyiha ishga tushirildi!" -ForegroundColor Green
