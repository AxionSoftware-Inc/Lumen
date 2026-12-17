# Lumen 3D Revit Exporter (`LumenRevitExporter`)

Autodesk Revit (2021–2026) dan modellarni fotorealistik va planshetda tezkor ishlashga moslangan **glTF 2.0 Binary (`.glb`)** formatiga eksport qiluvchi plagin.

## Imkoniyatlar
- **Haqiqiy masshtab va koordinata**: Revit fut (`Z-up`) tizimidan glTF metr (`0.3048`, `Y-up`) tizimiga to'g'ri aylantirish.
- **PBR Materiallar & Teksturalar**: `AppearanceAssetElement` (`UnifiedBitmap`, diffuse, bump→normal xaritasi, metallic, roughness, shaffoflik, emissive) larni WPF yordamida avtomatik o'lchamlab (512 / 1024 / 2048 px) va SHA-256 bo'yicha dublikatsiyasiz `.glb` ichiga joylaydi.
- **GPU Instancing**: Bir xil `FamilySymbol` (derazalar, eshiklar, stullar, chiroqlar) glTF da bitta mesh sifatida saqlanadi va barcha nusxalari transformatsiya matritsasi bilan beriladi.
- **Lumen Streaming Taglari**: Qavatlar (`Floor_01`, `Floor_02`...) va interyer elementlari (`Floor_01_Interior_Furniture_...`) avtomatik nomlanadi — Lumen ilovasida qavatma-qavat kesish va interyer streaming darhol ishlaydi.
- **Planshetga ADB Yuborish**: `"Planshetga Yuborish"` tugmasi modelni eksport qilib, ulangan planshetga (`/sdcard/Download/Lumen/`) to'g'ridan-to'g'ri yuboradi.

## O'rnatish (Revit 2025)
PowerShell orqali ishga tushiring:
```powershell
cd F:\Lumen\tools\lumen_revit_plugin
.\build.ps1 -RevitVersion 2025
```
Plagin `%APPDATA%\Autodesk\Revit\Addins\2025\` papkasiga o'rnatiladi va Revit ochilganda **"Lumen 3D"** tabida paydo bo'ladi.
