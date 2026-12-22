# Lumen 3D Universal Exporter for Autodesk 3ds Max (2021–2026)

3ds Max sahnalarini (**Corona**, **V-Ray**, **Physical Material**, **OpenPBR / Arnold**, **Standard**, **Arch & Design**, **glTF**, **FStorm**, **Octane**, **Redshift**, **Multi/Sub-Object**, **Layered**, **Blend**, **Shell**, **Override**, **2-Sided** va istalgan boshqa materiallar) hech qanday cheklovsiz **glTF 2.0 (`.glb`)** yoki tayyor pre-bake **`.lumenpkg`** formatiga eksport qiluvchi plagin.

## Imkoniyatlar
- **Universal material konverter**:
  - `CoronaPhysicalMtl`, `CoronaLegacyMtl`, `CoronaMtl`, `CoronaLightMtl`, `CoronaLayeredMtl`, `CoronaSelectMtl`, `CoronaRaySwitchMtl`, `CoronaBitmap`, `CoronaNormal`, `CoronaColorCorrect`, `CoronaTriplanar`
  - `VRayMtl`, `VRay2SidedMtl`, `VRayBlendMtl`, `VRayOverrideMtl`, `VRayMtlWrapper`, `VRaySwitchMtl`, `VRayLightMtl`, `VRayBitmap`/`VRayHDRI`, `VRayNormalMap`, `VRayColor`, `VRayDirt`
  - `PhysicalMaterial`, `OpenPBR`, `StandardSurface`/`ai_standard_surface`, `Standardmaterial`, `glTF_Material`, `Arch___Design__mi`, `Multimaterial`, `Shell_Material`, `Blend`, `DoubleSided`
  - Noma’lum/maxsus plagin materiallari uchun **avtomatik fuzzy introspection**
- **Protsedural / composite maplarni avtomatik bake qilish**: `renderMap` orqali tekis PNG/JPEG teksturaga aylantiradi, `KHR_texture_transform` bilan tiling/offset/angle saqlaydi.
- **Bump → Normal xarita**: Kulrang bump xaritalar `LumenPreBakeCli.exe` da avtomatik OpenGL Y-up tangent-space normal xaritalarga aylantiriladi.
- **Geometriya & Tezlik**:
  - Native MaxScript binary dumper (`LMX1`) — yuz minglab uchburchaklarni soniyada yig‘adi.
  - Sistema birligidan (`mm / cm / m / in / ft`) avtomatik metrga, `Z-up` dan `Y-up` ga o‘tkazadi.
  - `baseObject` bo‘yicha **GPU Instancing**, mirrored obyektlarda winding ni avtomatik to‘g‘irlash.
  - Smoothing-group bo‘yicha aniq normallar (qirrali devorlar o‘tkir, egri yuzalar silliq).
- **Lumen integratsiyasi**:
  - Qavatlar va podval (`Basement`, `Podval`, `Parking`, `L1`, `Ground`...) qatlamlardan avtomatik aniqlanib `extras.lumenLevels` ga yoziladi.
  - Eshik, deraza, vitraj, rom va panjaralar QEM/streaming dan himoyalanadi.
  - Revit bilan 100% bir xil **PC Pre-Bake `.lumenpkg`** (QEM + HLOD + ETC2 `.ltex`).
  - Planshetga to‘g‘ridan-to‘g‘ri **ADB** yuborish tugmasi.

## O‘rnatish (3ds Max 2025)
PowerShell da ishga tushiring:
```powershell
cd F:\Lumen\tools\lumen_max_plugin
.\install.ps1 -MaxVersion 2025
```
So‘ng 3ds Max ni qayta oching — yuqori menyuda **`Lumen 3D → Eksport (GLB / .lumenpkg)...`** paydo bo‘ladi.
