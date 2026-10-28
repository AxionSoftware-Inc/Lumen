# BIM-Mobile: Backend, C-API va Tashqi Plugin / AI Integratsiya Arxitekturasi

> [!IMPORTANT]
> **DIQQAT (Kelgusi Agentlar va Dasturchilar Uchun):**
> Ushbu loyihadagi C++ backend, `EngineSession`, `ICommand` tranzaksiyalar tizimi va `EngineCApi.h` (C-API / FFI) to'liq barqaror, testlangan va tayyor holatda. Unga asossiz o'zgartirish kiritish, API interfeyslarini qayta buzish yoki o'zgartirish qat'iyan taqiqlanadi. Barcha yangi xususiyatlar (pluginlar, AI agentlar, tashqi vositalar) mavjud tayyor C-API / FFI ustiga qatlam (layer) sifatida qo'shilishi kerak.

---

## 1. Backend Arxitekturasi Umumiy Ko'rinishi

Loyihaning backend yadrosi zamonaviy **C++20** da yozilgan bo'lib, uning asosiy qismlari:

```
src/
├── core/                                # Asosiy BIM Domen Yadrosi
│   ├── include/tbe/core/
│   │   ├── Document.hpp                 # Markaziy BIM modeli (barcha elementlar egasi)
│   │   ├── Element.hpp                  # Elementlar ierarxiyasi (Wall, Level, Opening, Room...)
│   │   ├── Command.hpp                  # ICommand komandalar va Undo/Redo deltalari
│   │   ├── Units.hpp                    # O'lchov birliklari tizimi
│   │   ├── IfcExchange.hpp              # IFC import/export vositasi
│   │   └── SpatialIndexStats.hpp        # Bounding-box va BVH fazoviy indekslash
│   └── src/                             # C++ implementatsiyalari
└── api/                                 # FFI va Engine Fassad Qatlami
    ├── include/tbe/api/
    │   ├── EngineApi.hpp                # C++ EngineSession fassadi
    │   └── EngineCApi.h                 # Tashqi FFI uchun C-API interfeysi (extern "C")
    └── src/
        ├── EngineApi.cpp
        └── EngineCApi.cpp
```

### 1.1. Yadro Xususiyatlari:
* **To'liq Tranzaksionlik (Undo/Redo):** Barcha o'zgarishlar (`CreateWallCommand`, `MoveWallCommand`, `SplitWallCommand`, `CreateLevelCommand` va h.k.) orqali bajariladi va `DocumentDelta` yordamida orqaga qaytariladi.
* **Topologik Bog'lanishlar:** Eshik va derazalar devorlarga (`host_wall_id`), devorlar qavatlarga (`level_id`) qat'iy bog'langan.
* **Avtomatik Hisob-kitoblar:** Devorlar tutashganda avtomatik xonalar va maydonlar (`detect_rooms()`) hisoblanadi. Burchaklar avtomatik miter/butt ulanadi (`auto_join_walls()`).
* **BIM / IFC Standarti:** `export_ifc()` va `import_ifc()` orqali to'liq IFC4/IFC2x3 mosligi mavjud.

---

## 2. Tashqi API (Pluginlar va AI Boshqaruvi) Arxitekturasi

Tashqi pluginlar (third-party extensions), tashqi dasturlar va **AI Agentlar** (LLM, Gemini, Claude, lokal modellar) uchun backendga ulanishning 3 ta tayyor kanali mavjud:

```mermaid
flowchart TD
    User["Foydalanuvchi (Tablet / Ovoz / Matn)"] --> AI["AI Agent / LLM (Gemini / Claude)"]
    Plugin["Tashqi Pluginlar / Python Skriptlar"] --> Dispatcher["BimCommandDispatcher (JSON-RPC / REST)"]
    AI --> Dispatcher

    subgraph AppHost["BIM-Mobile Ilovasi (Android Tablet)"]
        Dispatcher --> Service["AuthoringCommandService (Dart Fassad)"]
        Service --> FFI["Dart FFI (libtbe_capi)"]
        FFI --> CApi["EngineCApi.h (C-API)"]
        CApi --> Engine["EngineSession & Document (C++ Core)"]
        Engine --> Viewport["RenderSceneViewport (Ekranda Real-time Yangilanish)"]
    end
```

### 2.1. Standart Komanda Formati (JSON Protocol)
Tashqi pluginlar va AI agentlar model bilan JSON protokoli orqali muloqot qiladi:

#### A) Devor Chizish Komandasi (`create_wall`):
```json
{
  "command": "create_wall",
  "params": {
    "name": "Wall 1",
    "start": [0.0, 0.0],
    "end": [6.0, 0.0],
    "thickness": 0.2,
    "height": 3.0,
    "levelId": 1
  }
}
```

#### B) Xostlangan Ochilma (Deraza/Eshik) Qo'yish (`create_window`):
```json
{
  "command": "create_window",
  "params": {
    "name": "Window 1",
    "hostWallId": 14,
    "offset": 2.5,
    "width": 1.5,
    "height": 1.4,
    "sillHeight": 0.9
  }
}
```

#### C) Qavatlar va Xonalar Maydonini So'rash (`query_analytics`):
```json
{
  "query": "rooms_summary",
  "params": { "levelId": 1 }
}
```

---

## 3. AI Boshqaruvi Uchun MCP / Tool Calling Sxemasi

AI agentlar (Gemini, Claude yoki lokal modellar) ushbu buyruqlarni to'g'ridan-to'g'ri Function Calling sifatida chaqirishi mumkin:

```json
{
  "tools": [
    {
      "name": "create_wall",
      "description": "BIM modelida ko'rsatilgan koordinatalar bo'yicha yangi devor quradi",
      "parameters": {
        "type": "object",
        "properties": {
          "start_x": { "type": "number", "description": "Boshlang'ich X koordinata (metr)" },
          "start_y": { "type": "number", "description": "Boshlang'ich Y koordinata (metr)" },
          "end_x": { "type": "number", "description": "Tugash X koordinata (metr)" },
          "end_y": { "type": "number", "description": "Tugash Y koordinata (metr)" },
          "thickness": { "type": "number", "default": 0.2 },
          "height": { "type": "number", "default": 3.0 }
        },
        "required": ["start_x", "start_y", "end_x", "end_y"]
      }
    },
    {
      "name": "insert_opening",
      "description": "Devorga eshik yoki deraza o'rnatadi",
      "parameters": {
        "type": "object",
        "properties": {
          "type": { "type": "string", "enum": ["door", "window"] },
          "host_wall_id": { "type": "integer" },
          "offset_along_wall": { "type": "number" },
          "width": { "type": "number" },
          "height": { "type": "number" }
        },
        "required": ["type", "host_wall_id", "offset_along_wall"]
      }
    }
  ]
}
```

---

## 4. Xulosa va Qoida

1. **Mavjud Backendga tegilmaydi:** C++ yadro va C-API to'liq tayyor, barqaror va testlar bilan himoyalangan.
2. **Kengaytmalar ustiga quriladi:** Tashqi pluginlar va AI agentlar mavjud `AuthoringCommandService` yoki `EngineCApi.h` fassadiga JSON marshrutizatori orqali xavfsiz ulanadi.
