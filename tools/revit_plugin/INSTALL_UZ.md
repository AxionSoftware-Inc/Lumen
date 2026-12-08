# 🚀 Arvela BIM Revit Connector - Universal O'rnatish Qo'llanmasi

Ushbu plagin **Autodesk Revit (2021–2026)** va **Arvela Mobile/Tablet CAD** o'rtasida simsiz Wi-Fi tarmoq orqali yuqori tezlikda ikki tomonlama parametrik sinxronizatsiyani ta'minlaydi.

---

## 💻 Qo'llab-quvvatlanadigan Revit Versiyalari

| Autodesk Revit | .NET Texnologiyasi | Holati |
|:--------------:|:------------------:|:------:|
| **Revit 2021** | .NET Framework 4.8 | ✅ To'liq qo'llab-quvvatlanadi |
| **Revit 2022** | .NET Framework 4.8 | ✅ To'liq qo'llab-quvvatlanadi |
| **Revit 2023** | .NET Framework 4.8 | ✅ To'liq qo'llab-quvvatlanadi |
| **Revit 2024** | .NET Framework 4.8 (64-bit ElementId) | ✅ To'liq qo'llab-quvvatlanadi |
| **Revit 2025** | .NET 8.0-windows   | ✅ To'liq qo'llab-quvvatlanadi |
| **Revit 2026** | .NET 8.0-windows   | ✅ To'liq qo'llab-quvvatlanadi |

---

## 🛠 O'rnatish Usullari

### 1-usul: 1-Click Tezkor O'rnatish (Eng oson)
1. Taqdim etilgan arxivni oching.
2. Papka ichidagi **`Install.cmd`** faylini sichqoncha bilan ikki marta bosing.
   > [!NOTE]
   > Administrator (Admin) huquqi talab qilinmaydi. Plagin joriy foydalanuvchining `%APPDATA%\Autodesk\ApplicationPlugins` papkasiga xavfsiz o'rnatiladi.
3. Skript avtomatik tarzda kompyuteringizdagi barcha o'rnatilgan Revit versiyalarini aniqlaydi va plaginni joylashtiradi.
4. Revitni oching — yuqori menyuda (Ribbon) yangi **`Arvela BIM`** bo'limi paydo bo'ladi.

---

### 2-usul: Standart Installer (`Setup.exe`) Orqali O'rnatish
Agar foydalanuvchilarga rasmiy Windows o'rnatuvchi dastur shaklida berishni istasangiz:
1. `installer/ArvelaBIM_Setup.iss` faylini **Inno Setup** dasturida oching va `Compile` tugmasini bosing.
2. `releases/ArvelaBIM_Setup_v1.1.1.exe` fayli hosil bo'ladi.
3. Foydalanuvchi ushbu `.exe` faylni ishga tushirsa, chiroyli o'rnatish ustasi (Wizard) chiqadi va 5 soniyada plaginni o'rnatadi.
4. Windows "Dasturlarni o'chirish" (Installed Apps) ro'yxatida ham to'liq paydo bo'ladi.

---

### 3-usul: Qo'lda (Manual) O'rnatish
Agar skriptlarsiz qo'lda o'rnatishni ma'qul ko'rsangiz:
1. Klaviaturada `Win + R` bosing.
2. Quyidagi manzilni yozing va `Enter` bosing:
   ```cmd
   %APPDATA%\Autodesk\ApplicationPlugins
   ```
3. Shu papkaga **`ArvelaBIM.bundle`** papkasini to'liqligicha nusxalang (Copy/Paste).
4. Revitni qayta ishga tushiring.

---

## 🔄 Plaginni O'chirish (Uninstall)
Plaginni kompyuterdan butunlay olib tashlash uchun:
- **`Uninstall.cmd`** faylini ikki marta bosing, yoki
- `%APPDATA%\Autodesk\ApplicationPlugins\ArvelaBIM.bundle` papkasini o'chirib tashlang.

---

## 📱 Planshet Bilan Qanday Ishlatiladi?

```mermaid
flowchart LR
    A["Autodesk Revit (PC)"] -- "Wi-Fi HTTP (48888)\nPlanshetga Uzatish" --> B["Arvela Tablet (Flutter/C++)"]
    B -- "Wi-Fi HTTP /export\nPlanshetdan Qabul Qilish" --> A
```

1. **Ulanish**: Kompyuter va planshetni bir xil Wi-Fi tarmog'iga ulang.
2. **IP ko'rish**: Planshetdagi Arvela ilovasini oching — tepada planshet IP manzili chiqadi (masalan: `192.168.1.50:48888`).
3. **Revitdan uzatish**: Revitda loyihani ochib, **Planshetga Uzatish (Wi-Fi)** tugmasini bosing. Planshet IP manzili va bosh ekranda ko'rsatilgan Wi-Fi tokenini kiriting.
4. **Planshetdan qabul qilish**: Planshetda o'zgarishlar kiritilgach, Revitda **Planshetdan Qabul Qilish (Wi-Fi)** tugmasini bosing va tokenni kiriting. Qo'llab-quvvatlangan yangi elementlar Revitda parametrik shaklda tiklanadi; qolgan geometriya DirectShape bo'lishi mumkin.
