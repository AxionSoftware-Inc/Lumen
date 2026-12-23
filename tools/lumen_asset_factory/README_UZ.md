# Lumen Asset Factory (3ds Max / FBX / OBJ / GLB → `.lumenasset`)

Millionlab poligonli 3ds Max mebel va dekor modellarini Lumen ilovasi uchun **3 ta LOD (`LOD0/1/2`) + Normal/AO/Roughness bake + preview** dan iborat yengil `.lumenasset` paketiga aylantiradi.

## Qanday ishlatiladi?
1. 3ds Max'dan bitta mebelni `.fbx` yoki `.obj` (yoki `LumenMaxExporter` orqali `.glb`) qilib eksport qiling.
2. PowerShell'da ishga tushiring:
```powershell
cd F:\Lumen\tools\lumen_asset_factory
.\build_lumenasset.ps1 `
  -InputFile "C:\Models\italian_sofa.fbx" `
  -AssetId "italian_sofa" `
  -Title "Italiya divani" `
  -Category sofas `
  -TargetTris 3500 `
  -TexSize 512 `
  -PushToTablet
```
3. Tayyor `italian_sofa.lumenasset` faylini Lumen ilovasida **Kutubxona → `+ .lumenasset`** tugmasi orqali doimiy kutubxonaga qo‘shing. Sahnada 100+ marta qo‘yilganda ham GPU xotirasi faqat 1 ta nusxada saqlanadi!
