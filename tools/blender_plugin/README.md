# Lumen Blender Exporter

This branch adds a Blender add-on that exports a scene for the Lumen tablet
viewer without external texture files.

## Install

1. In Blender, open **Edit → Preferences → Add-ons → Install…**.
2. Select `tools/blender_plugin/lumen_exporter/__init__.py` (or zip the
   `lumen_exporter` folder and select that zip).
3. Enable **Lumen Project Exporter**.
4. Open the 3D View sidebar with `N`, choose the **Lumen** tab, and set the
   output path.

## Export

Use **Lumen Package** for the tablet. It creates one `.lumenpkg` file with:

- `manifest.json` containing source units, meter scale, scene dimensions,
  object/material/light counts, exported lights (`lights`), and material warnings;
- `shell.opt.glb`, a self-contained glTF 2.0 binary with embedded textures and
  `KHR_lights_punctual` + `extras.lumenLights` (including `AREA` lights and
  categories such as `chandelier`, `pendant`, `downlight`, `sconce`,
  `floor_lamp`, `table_lamp`, `linear`, `spotlight`).

In Lumen, choose **Loyihani ochish** and select the `.lumenpkg`. The existing
Lumen package loader recognizes the package directly. **GLB** is also available
when a plain embedded glTF file is preferred; a `.lumen.json` audit sidecar is
written next to it.

## Materials and dimensions

Blender's maintained glTF exporter is used rather than a custom mesh writer.
That preserves Principled PBR materials, image textures, UVs, vertex colors,
alpha modes, supported glTF extensions, and supported animation data. `Apply
Modifiers/Transforms` is enabled for export, Blender scene units are converted
to meters, and the exact meter dimensions are recorded in the manifest.

Arbitrary Blender shader graphs cannot be executed by a glTF/mobile PBR
renderer. The exporter keeps every material slot and reports materials without
a Principled BSDF as a fallback warning so they can be reviewed before import.
