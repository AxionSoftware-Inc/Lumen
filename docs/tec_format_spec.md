# Tecton Project Format Specification (`.tec`) — v0.1 Alpha

> **Status:** Draft Standard (`0.1.0-alpha`)  
> **Scope:** Cross-platform BIM project persistence, Revit ↔ Mobile Wi-Fi exchange, and large-model streaming (`C++ Engine`, `Dart/Flutter`, `C# Revit Plugin`).

---

## 1. Design Goals

1. **Zero JSON Geometry Bloat:** All 3D meshes, transforms, levels, walls, openings, and MEP networks are stored in a compact little-endian binary stream (`TBEB v2`). Only a tiny ~1–2 KB `manifest.json` remains human-readable for fast inspection and indexing.
2. **Million-Element Scalability:** Geometry deduplication (`GEOM` pool + `INST` transforms) allows 10,000+ repeated windows, doors, chairs, or MEP fittings to store their mesh once.
3. **Strict Forward & Backward Compatibility:** Readers must cleanly open older `TBEB v1` files and skip unknown `TBEB v2` chunks without crashing.
4. **Multi-Discipline Ready:** Covers Architecture, Structure, MEP (Plumbing, HVAC, Fire Protection, Electrical), Materials, and AI/Render metadata.

---

## 2. `.tec` Container Structure (ZIP Archive)

A `.tec` file is a standard ZIP archive (Deflate or Stored for already-compressed chunks) with the following layout:

```text
project.tec (ZIP)
├── manifest.json          # Required: Lightweight project header (~1-2 KB)
├── model.tbe.bin          # Required: TBEB v2 chunked binary BIM model
├── preview.png            # Optional: Start-screen thumbnail (e.g. 640x480)
├── textures/              # Optional: Referenced PBR textures (KTX2 / PNG)
│   └── <sha256_or_id>.ktx2
└── extensions/            # Optional: Non-core domain blobs
    ├── sheets.bin         # Documentation / PDF sheet layouts
    └── render_presets.json
```

### 2.1 `manifest.json` Schema (`0.1.0-alpha`)

```json
{
  "format": "tecton_project",
  "schema_version": "0.1.0-alpha",
  "tbeb_version": 2,
  "min_reader_tbeb_version": 1,
  "project_id": "550e8400-e29b-41d4-a716-446655440000",
  "project_name": "Residential Complex A",
  "units": "meters",
  "up_axis": "Z",
  "disciplines": ["arch", "struct", "mep"],
  "stats": {
    "level_count": 12,
    "element_count": 48210,
    "triangle_count": 1420500
  },
  "bounds": {
    "min": [-45.2, -30.0, -3.5],
    "max": [45.2, 30.0, 42.0]
  },
  "generator": "Tecton Mobile 0.4.0 / ArvelaRevitExporter 1.2",
  "created_at": "2026-11-28T15:00:00Z",
  "updated_at": "2026-11-28T15:20:00Z"
}
```

---

## 3. `model.tbe.bin` (`TBEB v2` Chunked Binary Specification)

All multi-byte integers and IEEE-754 floats are **Little-Endian**.  
Strings are UTF-8 encoded as `uint16 byte_length` followed by `byte_length` UTF-8 bytes (or `uint32` where explicitly noted).

### 3.1 File Header (16 bytes)

| Offset | Type | Field | Value / Description |
|---|---|---|---|
| `0x00` | `uint32` | `magic` | `0x42454254` (`'T','B','E','B'`) |
| `0x04` | `uint32` | `version` | `2` (`1` = legacy sequential v1) |
| `0x08` | `uint32` | `flags` | Bit 0: has_instancing, Bit 1: has_mep, Bit 2: has_textures |
| `0x0C` | `uint32` | `reserved` | `0` (must be ignored by readers) |

### 3.2 Chunk Framing (16 bytes per chunk header)

Immediately after the 16-byte header, the file consists of a sequence of self-describing chunks:

| Offset | Type | Field | Description |
|---|---|---|---|
| `0x00` | `char[4]` | `tag` | 4-byte ASCII FourCC (e.g. `"LEVL"`, `"MATS"`, `"GEOM"`, `"WALL"`) |
| `0x04` | `uint16` | `chunk_flags` | Bit 0: payload is GZip-compressed (`0` = raw) |
| `0x06` | `uint16` | `chunk_version` | Schema version of this chunk's payload (starts at `1`) |
| `0x08` | `uint64` | `payload_size` | Exact byte length of payload following this header |

> **Forward Compatibility Rule:** If a reader encounters an unknown `tag` or a `chunk_version` newer than it understands (when `chunk_flags` allows skipping), it **MUST** advance `offset += payload_size` and continue reading subsequent chunks.

---

## 4. Standard `TBEB v2` Chunks (`chunk_version = 1`)

### 4.1 `LEVL` — Building Levels
- `uint32 count`
- Repeated `count` times:
  - `int64 level_id`
  - `string name`
  - `float64 elevation_meters`
  - `float64 default_wall_height_meters`
  - `uint8 is_story` (`0` or `1`)

### 4.2 `MATS` — Materials & PBR Policy
- `uint32 count`
- Repeated `count` times:
  - `uint32 material_id`
  - `string name`
  - `string category` (`brick`, `plaster`, `concrete`, `wood`, `glass`, `metal`, `mep`, `site`, ...)
  - `float32[4] rgba_linear` (`r, g, b, a`)
  - `float32 roughness` (`0.0..1.0`)
  - `float32 metallic` (`0.0..1.0`)
  - `float32 reflectance` (`0.0..1.0`)
  - `float32 texture_scale_meters`
  - `uint8 flags` (Bit 0: `is_glass`, Bit 1: `double_sided`)
  - `string albedo_texture_ref` (empty if procedural)
  - `string normal_texture_ref` (empty if none)

### 4.3 `GEOM` — Deduplicated Mesh Pool
Stores unique meshes once; elements reference them via `geom_id`.
- `uint32 count`
- Repeated `count` times:
  - `uint32 geom_id`
  - `uint8 vertex_format` (Bit 0: normals `int8x4`, Bit 1: uvs `float32x2`)
  - `float32[6] bounds` (`min_x, min_y, min_z, max_x, max_y, max_z`)
  - `uint32 vertex_count`
  - `float32[vertex_count * 3] positions` (`x, y, z` in meters, Z-up)
  - *(if Bit 0)* `int8[vertex_count * 4] normals`
  - *(if Bit 1)* `float32[vertex_count * 2] uvs`
  - `uint32 index_count`
  - `uint32[index_count] indices`

### 4.4 `WALL` — Parametric Walls
- `uint32 count`
- Repeated `count` times:
  - `int64 element_id`
  - `int64 level_id`
  - `int64 top_level_id` (`0` if unconnected)
  - `uint32 revision`
  - `string name`
  - `float64 start_x, start_y, end_x, end_y` (meters)
  - `float64 thickness_m, height_m, base_offset_m, top_offset_m`
  - `uint8 is_curved` (`1` = arc wall, followed by `float64 arc_mid_x, arc_mid_y`)
  - `uint32 material_id`
  - `uint32 geom_id` (`0` if generated from parameters on load)

### 4.5 `OPEN` — Doors & Windows
- `uint32 count`
- Repeated `count` times:
  - `int64 element_id`
  - `uint8 kind` (`1` = Door, `2` = Window)
  - `int64 host_wall_id` (`0` if unhosted)
  - `int64 level_id`
  - `uint32 revision`
  - `string name`
  - `string family_ref_id` (`.tecf` family identifier, optional)
  - `float64 offset_along_wall_m, sill_height_m, width_m, height_m`
  - `uint32 material_id`
  - `uint32 geom_id`

### 4.6 `SLAB` / `ROOF` / `STAI` — Slabs, Roofs, Stairs
- **Common header per record:** `int64 element_id`, `int64 level_id`, `uint32 revision`, `string name`, `uint32 material_id`, `uint32 geom_id`, followed by element-specific parametric summary (`thickness_m`, stair `riser_height_m`, `tread_depth_m`, `width_m`, `is_curved`).

### 4.7 `MEPS` — MEP Systems & Elements
- `uint32 count`
- Repeated `count` times:
  - `int64 element_id`
  - `int64 level_id`
  - `uint32 system_id`
  - `uint8 system_class`:
    - `1` = DomesticColdWater, `2` = DomesticHotWater, `3` = Sanitary, `4` = FireProtection,
    - `5` = Hydronic, `6` = SupplyAir, `7` = ReturnAir, `8` = ExhaustAir,
    - `9` = PowerElectrical, `10` = LightingElectrical, `11` = DataLowVoltage
  - `uint8 mep_kind`:
    - `1` = Pipe, `2` = PipeFitting, `3` = Duct, `4` = DuctFitting,
    - `5` = CableTray, `6` = Conduit, `7` = MechanicalEquipment,
    - `8` = PlumbingFixture, `9` = AirTerminal, `10` = Sprinkler, `11` = ElectricalDevice
  - `string system_name`
  - `string size_label` (e.g. `"DN50"`, `"400x250"`)
  - `float64[6] endpoints` (`start_x, start_y, start_z, end_x, end_y, end_z`)
  - `float32 diameter_m, width_m, height_m, slope`
  - `uint32 material_id`
  - `uint32 geom_id`

### 4.8 `INST` — Generic & Family Instances
- `uint32 count`
- Repeated `count` times:
  - `int64 element_id`
  - `uint16 category_code` (maps to `Wall`, `Column`, `Beam`, `Furniture`, `Site`, `Proxy`, ...)
  - `int64 level_id`
  - `uint32 revision`
  - `string name`
  - `string family_ref_id`
  - `uint32 geom_id`
  - `uint32 material_id`
  - `float32[16] transform_4x4` (column-major model-to-world matrix)
  - `float64 pos_x, pos_y, pos_z, width_m, depth_m, height_m`

### 4.9 `META` — Extended Key-Value Metadata & Sync IDs
- `uint32 count`
- Repeated `count` times:
  - `int64 element_id`
  - `int64 revit_id` (`0` if authored natively in Tecton)
  - `uint16 kv_count`
  - Repeated `kv_count` times: `string key`, `string value`

### 4.10 `END!` — Integrity Footer
- `uint64 xxhash64_or_crc32` computed over all preceding bytes from `0x00` to the start of `END!`.

---

## 5. Versioning, Migration & Anti-Breakage Policy

1. **Legacy `TBEB v1` Support:** `Document::from_binary` MUST continue reading `version == 1` streams (currently exported by `ArvelaRevitExporter v1.1.0`) alongside `version == 2`.
2. **Append-Only Fields:** Within any `chunk_version`, existing fields must NEVER be removed or reordered. New fields are appended at the end of the record, or placed in a new `chunk_version` / `META` chunk.
3. **Reader Tolerance:** If `manifest.json.min_reader_tbeb_version > supported_version`, show a clear upgrade prompt instead of crashing.
4. **Golden-File CI Gate:** Freeze immutable reference files in `tests/fixtures/`:
   - `golden_v1_arch.tbe.bin`
   - `golden_v2_arch_mep.tec`
   Every build/PR runs `ctest` and `flutter test` to assert exact element count, level elevations, bounds, and semantic categories on all golden fixtures.
