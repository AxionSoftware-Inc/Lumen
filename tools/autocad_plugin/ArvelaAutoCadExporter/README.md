# Arvela BIM AutoCAD Connector

Autodesk AutoCAD (2021–2026) uchun **Arvela BIM** eksport va Wi-Fi sinxronizatsiya plagini.

## Imkoniyatlar
- **`ARVELAEXPORT`** — DWG 3D (`Solid3d`, `SubDMesh`, `PolyFaceMesh`, `Face`, nested `BlockReference`) va 2D Layer-based (`WALL`, `DOOR`, `WINDOW`, `COLUMN`, `FLOOR`, `ROOF`) chizmalarni ixcham `.tbe.bin` yoki `.tec` formatga eksport qiladi.
- **`ARVELAWIFISYNC`** — Modelni GZip bilan siqib, to'g'ridan-to'g'ri planshetga Wi-Fi orqali yuboradi.
- **`ARVELAWIFIPULL`** — Planshetda tahrirlangan modelni AutoCAD'ga `ARVELA_*` layerlarda qayta yuklaydi.
- **`ARVELAINFO`** — Buyruqlar ro'yxatini ko'rsatadi.

## Windows'da yig'ish va o'rnatish
```powershell
cd tools\autocad_plugin\ArvelaAutoCadExporter
.\build.ps1
```
Hosil bo'lgan `dist\ArvelaBIM_AutoCAD_Connector.bundle` papkasini quyidagi manzilga nusxalang:
`%APPDATA%\Autodesk\ApplicationPlugins\ArvelaBIM_AutoCAD_Connector.bundle`
AutoCAD'ni qayta ochsangiz buyruqlar avtomatik yuklanadi.
