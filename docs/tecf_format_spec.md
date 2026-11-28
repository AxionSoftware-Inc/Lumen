# Tecton Family Format Specification (`.tecf`) — v0.1 Alpha

> **Status:** Draft Standard (`0.1.0-alpha`)  
> **Scope:** Reusable parametric 2D/3D BIM & MEP components (doors, windows, furniture, structural columns, plumbing fixtures, HVAC diffusers, electrical devices), evolving from `.bimfamily`.

---

## 1. Design Goals

1. **Single Portable Asset:** Bundles 3D geometry (with LODs), 2D architectural plan symbol, parametric dimensions, materials, MEP connectors, and preview thumbnail into one file.
2. **Zero-Cost Instancing:** Placing 500 instances of a `.tecf` family in a `.tec` project references one shared `geom_id` / `family_id`.
3. **Revit `.rfa` Pipeline Ready:** Designed so open-license `.rfa` families exported from Revit map cleanly into `.tecf` without losing 2D CAD symbols, host-wall cutout bounds, or MEP connectors.

---

## 2. `.tecf` Container Structure (ZIP Archive)

```text
window_casement_1200x1500.tecf (ZIP)
├── manifest.json          # Required: Identity, category, placement, parameters
├── geometry.tbe.bin       # Required: TBEB v2 GEOM + MATS chunks (LOD0 + optional LOD1)
├── symbol_2d.bin          # Optional: Vector 2D plan/elevation linework & swing arcs
├── connectors.json        # Optional: MEP/host connection points
└── preview.png            # Optional: 256x256 library thumbnail
```

---

## 3. `manifest.json` Schema (`0.1.0-alpha`)

```json
{
  "format": "tecton_family",
  "schema_version": "0.1.0-alpha",
  "family_id": "window_casement_double",
  "name": "Double Casement Window",
  "category": "window",
  "placement_mode": "wall_hosted",
  "units": "meters",
  "origin": "bottom_center",
  "default_dimensions": {
    "width_m": 1.20,
    "depth_m": 0.16,
    "height_m": 1.50,
    "sill_height_m": 0.90
  },
  "cut_opening": {
    "enabled": true,
    "width_m": 1.20,
    "height_m": 1.50
  },
  "parameters": [
    { "name": "width_m", "type": "length", "default": 1.20, "min": 0.40, "max": 4.00 },
    { "name": "height_m", "type": "length", "default": 1.50, "min": 0.40, "max": 3.20 },
    { "name": "sill_height_m", "type": "length", "default": 0.90, "min": 0.00, "max": 2.40 }
  ],
  "types": [
    { "name": "1200x1500", "values": { "width_m": 1.20, "height_m": 1.50 } },
    { "name": "1800x1500", "values": { "width_m": 1.80, "height_m": 1.50 } }
  ],
  "license": "CC0-1.0",
  "author": "Tecton Library",
  "created_at": "2026-11-28T15:00:00Z"
}
```

### Supported `category` & `placement_mode` Values
- **`category`**: `door`, `window`, `furniture`, `casework`, `column`, `beam`, `plumbing_fixture`, `hvac_terminal`, `mechanical_equipment`, `electrical_fixture`, `lighting_fixture`, `mep_fitting`, `site`, `generic`.
- **`placement_mode`**:
  - `wall_hosted`: Requires a host `WALL`; cuts an opening if `cut_opening.enabled == true`.
  - `level_hosted`: Placed on a `LEVL` elevation (furniture, columns, equipment).
  - `ceiling_hosted`: Snaps to ceiling underside (downlights, air diffusers, sprinklers).
  - `mep_inline`: Snaps onto pipe/duct centerline (valves, dampers, fittings).
  - `free`: Arbitrary 3D placement.

---

## 4. `geometry.tbe.bin` (Mesh & Material Slots)

Uses the exact same `TBEB v2` header + `MATS` + `GEOM` chunks defined in `tec_format_spec.md`:
- `geom_id = 1`: **LOD0** (full architectural detail for close-up 3D & Render Studio).
- `geom_id = 2` *(optional)*: **LOD1** (simplified proxy <= 256 triangles for distant campus/megacity views).
- Coordinates are in **local family space** (meters, Z-up), centered on `origin` (`bottom_center` by default).

---

## 5. `symbol_2d.bin` (Binary 2D CAD Plan Symbol)

Compact little-endian vector primitives in local XY meters (`Z = 0`):
- `uint32 magic = 0x32534354` (`"TCS2"`)
- `uint16 version = 1`
- `uint32 primitive_count`
- Each primitive:
  - `uint8 type`: `1` = Polyline (`uint16 pt_count`, `float32[pt_count * 2] xy`), `2` = Arc (`float32 cx, cy, r, start_rad, sweep_rad`), `3` = FilledRect (`float32 min_x, min_y, max_x, max_y`)
  - `uint8 stroke_role`: `1` = PrimaryCut, `2` = Swing/ThinDashed, `3` = MEP_Symbol

---

## 6. `connectors.json` (MEP & Host Connectors)

Enables future parametric MEP routing (Phase 2) without changing the `.tecf` container:

```json
{
  "schema_version": "0.1.0-alpha",
  "connectors": [
    {
      "id": "cold_in",
      "domain": "piping",
      "system_class": "DomesticColdWater",
      "origin": [0.0, -0.25, 0.45],
      "direction": [0.0, -1.0, 0.0],
      "shape": "round",
      "diameter_m": 0.020,
      "flow": "in"
    }
  ]
}
```

---

## 7. Migration & Versioning Policy

1. **Legacy `.bimfamily` Compatibility:** Existing `assets/families/*.bimfamily` files remain supported by the loader and can be batch-converted to `.tecf` without breaking existing projects.
2. **Additive Schema Evolution:** New fields in `manifest.json` or `connectors.json` must be optional with sensible defaults; `geometry.tbe.bin` inherits `TBEB v2` chunk-skipping guarantees.
3. **Golden-File Verification:** Maintain `tests/fixtures/golden_v1_window.tecf` and `tests/fixtures/golden_v1_toilet_mep.tecf` in CI to verify round-trip loading, bounds, 2D symbol parsing, and connector integrity across releases.
