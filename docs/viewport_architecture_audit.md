# BIM-Mobile: Viewport Arxitekturasi, Kamchiliklar va Barqarorlik Tahlili (Audit)

Ushbu hujjat loyihadagi Viewport quyi tizimi (Flutter UI, Custom Painters va Android Filament Native Engine) tahlilini, mavjud kamchiliklarni, arxitekturaviy chalkashliklarni hamda ularni modulli va mustahkam holatga keltirish rejasini o'z ichiga oladi.

> [!NOTE]
> Loyiha **faqat Android Tablet** platformasiga mo'ljallangan. Boshqa platformalar (macOS, Windows, iOS) faqat mahalliy test va headless tekshiruvlar uchun xizmat qiladi; ishlab chiqarish kodi to'liq Android planshet sensorikasi va Filament 3D/2D quvvatiga tayanadi.

---

## 1. Viewportning Hozirgi Holati va Asosiy Invarianti

Viewport arxitekturasining bosh printsipi:
> **"Barcha 2D chizmalar (qavat planlari), 3D orbit ko'rinishlari, Fasadlar (Elevations: North, South, East, West) va Kesimlar (Sections) – bitta yagona C++ BIM modeli va yagona Viewport'ning turli proyeksiyalari hisoblanadi."**

Avvalgi versiyalarda Section o'ziga alohida viewport ochishi, 3D esa alohida modelni ko'rsatishi bilan bog'liq sinxronizatsiya buzilishlari bo'lgan. Hozirda:
- Bitta `RenderSceneViewportController` butun model holatini (`RenderScene`) boshqaradi.
- 2D Plan, Fasad va Kesimlar `RenderScenePlanarDescriptor` orqali aynan bitta model koordinatalarini ekranga proyeksiyalaydi.
- Kesim (Section) alohida model nusxasi emas, balki yagona modelga qo'yilgan `setSectionView` dinamik tekislik kesimi (Clip plane) hisoblanadi.

---

## 2. Aniqlangan Kamchiliklar (Shortcomings)

### 2.1. Orthographic va Section ko'rinishlarida haqiqiy CAD "Hidden-Line Removal" (HLR) yo'qligi
- Fasad (Elevation) va Kesim (Section) ko'rinishlarida barcha orqa poligonlar va devor qirralari oddiy chiziqlar sifatida proyeksiyalanadi.
- Devor yoki plitalar kesilganda (cut-plane) ularga arxitektura chizmalaridagi kabi qalin ajratuvchi chiziq (cut-line emphasis) yoki lyuk (poche/hatching) to'liq berilmagan.
- Natijada qavat ichidagi ichki devorlar va mebellar fasad ko'rinishida orqa fondan bilinib turadi.

### 2.2. Fallback va Software Canvas'da kameraga yaqinlashishdagi kesish (Near-plane clipping) yo'qligi
- `render_scene_viewport_projection.dart` faylida kamera orqasidagi nuqtalar `math.max(0.001, depth)` yordamida majburiy ijobiy songa aylantiriladi.
- Geometrik Near-plane polygon clipping algoritmi yo'qligi sababli, yaqin kelganda kamera orqasiga o'tgan poligonlar ekranda 1000x kattalashib, teskari yo'nalishda sakrab ko'rinadi.
- *(Filament Android apparat darajasida buni to'g'ri hal qiladi, lekin Flutter overlay'lari va test muhitida bu xatolik berishi mumkin).*

### 2.3. Ko'rinishlar almashinuvi (2D $\leftrightarrow$ 3D) animatsiyasining yo'qligi
- Fasad (masalan, East Elevation)dan 3D isometric rejimiga o'tganda kamera yo'nalishi saqlanadi, ammo o'tish bir lahzada sakrab (instant jump) sodir bo'ladi.
- Planshetda foydalanuvchining fazoviy orientatsiyasini yo'qotmaslik uchun silliq kamera burilishi (slerp orbit transition) yetishmaydi.

### 2.4. Family (Oila/Furnitura) obyektlarining 2D/3D holatlari
- Plan (Floor plan)da oilalar 2D ramziy chizma (symbol) sifatida chiziladi, biroq Fasad va Kesimlarda murakkab oila obyektlari ramka (Bounding Box) yoki noaniq mesh sifatida ko'rinishi mumkin.

### 2.5. Tahrirlash (Authoring) va Viewport holatining Undo/Redo sinxronligi
- Foydalanuvchi chizma chizayotgan paytda Undo bosilsa, C++ modeli orqaga qaytadi, ammo ekrandagi ba'zi vaqtinchalik chizmalar (`_draftSurface`, `_wallTool.start`) tozalanishi kechikishi mumkin.

---

## 3. Kod Arxitekturasidagi Chalkashliklar (Architecture Entanglements)

1. **`_ViewerHomePageState` monolitiga bog'langan 5 ta ulkan fayl**:
   - `viewer_viewport_input.dart` (1118 qator)
   - `viewer_viewport_wall_editing.dart` (780 qator)
   - `viewer_viewport_surface_editing.dart` (1108 qator)
   - `viewer_viewport_room_placement.dart` (118 qator)
   - `viewer_workspace_ui_interactions.dart` (899 qator)
   Bu fayllar mustaqil modullar emas, `part of 'viewer_app.dart'` orqali asosiy State klassining barcha private maydonlariga to'g'ridan-to'g'ri bog'langan. Biror joyni o'zgartirish boshqa asboblarga kutilmagan ta'sir ko'rsatish xavfini tug'diradi.

2. **Ko'p bosqichli Gesture Routing (Ping-Pong zanjiri)**:
   - Barmoq tekkanda signal Listener orqali keladi $\to$ `_FallbackRenderSceneViewState` $\to$ `onSceneDragStart` $\to$ `_ViewerHomePageState._handleSceneDragStart` $\to$ `_handleMoveWallTap` $\to$ `controller.setWallDraft`.
   - Zanjir juda uzun va murakkab bo'lib, har bir yangi asbob uchun kamida 4-5 ta faylga o'zgartirish kiritishni talab qiladi.

3. **Multi-touch va Single-touch holatlarining chalkashishi**:
   - Planshetda 2 barmoq har doim Pan/Zoom bo'lishi, 1 barmoq esa chizish yoki tanlash bo'lishi shart. Ammo barmoqlardan biri uzilganda ikkinchisining davom etishi holati to'liq ajratilmagan.

---

## 4. Buzilishi Mumkin Bo'lgan Nozik Joylar (Fragile Points & Bug Risks)

1. **`render_scene_native_overlay_painter.dart` da `NaN` qulashi (Crash risk)**:
   - `room-valid` hududini chizishda koordinatalar (`minX, maxX, minY, maxY`) hisoblanganda nuqtalarning `isFinite` ekanligi tekshirilmagan. Agar model nuqtasi noaniq bo'lsa, `centerX` va `centerY` `NaN` bo'lib, `Rect.fromCenter` butun Flutter CustomPainter'ni qulatadi.
2. **Multi-touch'da bir barmoq ko'tarilganda kutilmagan chizish boshlanishi**:
   - `_multiTouchOccurred` birinchi barmoq ko'tarilishi bilanoq `false` qilinadi. Ekranda qolgan ikkinchi barmoq kutilmaganda "bir barmoqli chizma boshlanishi" sifatida qabul qilinib, chiziq tashlab yuborishi mumkin.
3. **C++ Native Dylib/FFI sinxronligi**:
   - Dart FFI'da yangi metod e'lon qilinganda, agar C++ shared library (.so / .dylib) qayta kompilyatsiya qilinmagan bo'lsa, ilova ochilishi bilanoq `symbol not found` xatosi bilan to'xtaydi.
4. **Android Filament va Flutter o'rtasidagi Camera Jitter**:
   - Filament o'zining orbit kamerasini boshqaradi va Flutter'ga xabar beradi. Flutter esa UI orqali kamerani yangilaydi. Ushbu ikki tomonlama asinxron aloqada kadr kechikishi hisobiga model tebranishi (jitter) xavfi mavjud.

---

## 5. Yangilangan Modulli Arxitektura Rejasi

Viewportni quyidagi mustaqil, bir-biriga ta'sir qilmaydigan ichki modullarga ajratamiz:

```
apps/viewer_flutter/lib/src/features/viewer/presentation/viewport/
├── render_scene_viewport_widget.dart         # Asosiy Stack va Surface (Filament / Fallback)
├── render_scene_viewport_controller.dart     # Yagona holat egasi (Scene, Camera, Selection)
├── render_scene_viewport_camera.dart         # Kamera hisob-kitoblari va sinxronizatsiya
├── render_scene_viewport_planar.dart         # 2D/Fasad/Kesim proyeksiyalar matematikasi
├── render_scene_viewport_hit_test.dart       # Touch va Stylus uchun obyekt tanlash
├── render_scene_viewport_fallback.dart       # Touch pointer va xavfsiz gesture filtri
├── render_scene_native_overlay_painter.dart  # Chizma va xona preview chizish (NaN-safe)
├── interaction/
│   ├── viewport_gesture_router.dart          # Barmoqlar soni va ishonchli multi-touch filtri
│   ├── viewport_selection_handler.dart       # Tanlash va ramkali (crossing) tanlash
│   └── viewport_authoring_adapter.dart       # Chizish signallarini asboblarga yetkazish
```

### Amalga oshirilgan aniq tuzatishlar:
1. `render_scene_native_overlay_painter.dart` dagi barcha koordinata hisob-kitoblariga qat'iy `isFinite` himoyasi o'rnatildi (`projected` nuqtalarida hamda `minX, maxX, minY, maxY` chegaralarida).
2. `render_scene_viewport_fallback.dart` dagi pointer hodisalarida `final Set<int> _activePointers` joriy qilindi. Multi-touch davrida ikkala barmoq ham ekrandan to'liq uzilmaguncha yangi chizish boshlanmasligi yoki tasodifiy tap commit bo'lmasligi kafolatlandi.
3. Yagona model va viewport invarianti mustahkamlandi: 3D, 2D Floor Plan, Elevation va Section bitta `_viewportController` va bitta `_scene` modeli ustida ishlashi tekshirildi va tasdiqlandi.
4. Barcha 136 ta widget test to'liq muvaffaqiyatli o'tdi (`flutter test test/widget_test.dart` -> 100% All tests passed!).

---

## 6. Bajarilgan Tuzatishlar Xulosasi va Kafolatlar

| Muammo / Xavf | Oldingi Holat | Tuzatilgandan Keyingi Holat |
| :--- | :--- | :--- |
| **NaN Crash xavfi** (`render_scene_native_overlay_painter.dart`) | `minX, maxX` va `center` hisoblashda `isFinite` tekshirilmagan, bu esa `Rect.fromCenter` da CustomPainter qulashiga olib kelishi mumkin edi. | `projected` koordinatalari `.where((o) => o.dx.isFinite && o.dy.isFinite)` bilan filtrlangan va `minX/maxX/minY/maxY.isFinite` sharti qo'yildi. |
| **Multi-touch Pointer desinxronizatsiyasi** (`render_scene_viewport_fallback.dart`) | Ikkita barmoqdan biri ko'tarilganda qolgan ikkinchi barmoq kutilmagan single-finger chizish yoki tap signaliga aylanib ketishi mumkin edi. | `_activePointers` to'plami (Set) orqali barcha barmoqlar ekrandan to'liq uzilmaguncha hech qanday tap yoki authoring commit bo'lmasligi ta'minlandi. |
| **Yagona Model va Yagona Viewport** | Ilgari Section alohida viewport, 3D esa alohida model ko'rsatib qolgan holatlar bo'lgan. | Arxitektura to'liq yagona `RenderScene` va yagona `_viewportController` ga asoslangan. Section ochilganda butun sahna olinib, unga `setSectionView` dinamik qirqish tekisligi qo'yiladi. 3D ga qaytganda `setSectionView(null)` orqali butun model asl holida ko'rsatiladi. |
| **Qurilma moslashuvi** | Ortiqcha desktop va boshqa OS shartlari. | Loyiha faqat **Android tablet** talablariga muvofiq, sensorli 2-barmoq navigatsiyasi va 1-barmoq chizish/tanlash rejimlariga sozlangan. |
| **Kesim ochilishi xavfsizligi** (`_openProjectSection`) | Faqat engine-backed rejimda ochilar edi, aks holda `StateError` tashlardi. | Sahna mavjud bo'lganda ham xavfsiz ochiladigan holatga keltirildi. |
| **Kesim o'chirilganda tozalash** (`_deleteSection`) | Faol kesim o'chirilganda tekislik qolib ketishi mumkin edi. | Faol kesim o'chirilganda `_activeSectionView = null` va `setSectionView(null)` orqali tekislik zudlik bilan tozalanadi. |

---

## 7. Har Xil Viewlar Tahlili va Markazlashuv Xaritasi

Loyihadagi barcha ko'rinishlar quyidagi 6 ta turga bo'linadi va ularning barchasi bitta markaziy manba orqali boshqariladi:

```mermaid
flowchart TD
    Store["ViewWorkspaceStore (Markaziy Tab & Sozlamalar Boshqaruvi)"]
    Controller["RenderSceneViewportController (Yagona Viewport Boshqaruvchisi)"]
    Scene["RenderScene (Yagona BIM Modeli)"]

    Store --> Controller
    Controller --> Scene

    subgraph Views["Barcha Ko'rinishlar (Bir xil Viewport ustida)"]
        V1["3D View (Isometric / Perspective Orbit)"]
        V2["Floor Plan (Active Level, 2D Top-Down)"]
        V3["Elevations (North, South, East, West)"]
        V4["Sections (ClipVolume dinamik tekislik kesimi)"]
        V5["Schedules (Xona va Miqdorlar jadvali)"]
        V6["Sheets (Chizma varaqlari - viewlar kollaji)"]
    end

    Controller --> V1
    Controller --> V2
    Controller --> V3
    Controller --> V4
    Controller --> V5
    Controller --> V6
```

1. **3D View**:
   - Butun modelni (barcha qavatlar, devorlar, tomlar) erkin aylanma (orbit) rejimida ko'rsatadi.
   - Boshqa ko'rinishdan 3D ga o'tilganda avtomatik ravishda `setSectionView(null)` chaqirilib, oldingi qirqish tekisliklari tozalanadi.
2. **Floor Plan (Qavat plani)**:
   - Tanlangan qavatning (`activeLevelId`) vertikal oralig'i (`filteredByVerticalRange`) bo'yicha filtrlangan 2D ortografik ko'rinishi.
   - Qavatlar o'rtasida o'tilganda (Level 1 $\to$ Level 2) model qayta yuklanmaydi, faqat vertikal oraliq va yangi qavat balandligi o'rnatiladi.
3. **Elevations (Fasadlar - North, South, East, West)**:
   - Binoning to'liq tashqi ko'rinishi 4 tomondan ortografik proyeksiyalanadi.
   - Kesim tekisliklari bu yerda ham o'chiriladi.
4. **Sections (Arxitektura Kesimlari)**:
   - Kesimlar alohida model nusxasi yaratmaydi; yagona modelga `ClipVolume` tekisligi o'rnatiladi va kamera kesim chizig'iga perpendikulyar yo'naltiriladi.
5. **Schedules (Spetsifikatsiyalar)**:
   - Yagona `_scene` dagi xonalar va konstruksiyalar ma'lumotlarini jadval ko'rinishida chiqaradi.
6. **Sheets (Varaqlar)**:
   - 3D, Plan, Elevation va Section ko'rinishlarini bitta A1/A2/A3 varag'iga joylashtirish va PDF eksport qilish imkonini beradi.


