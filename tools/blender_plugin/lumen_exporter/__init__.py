"""Lumen Blender exporter.

Exports the current Blender scene as a self-contained Lumen ``.lumenpkg``
package or an embedded-texture ``.glb`` file.  The package is intentionally
small and conventional: Lumen's tablet loader reads ``manifest.json`` and
``shell.opt.glb`` without needing Blender or any companion texture files.

The exporter delegates glTF serialization to Blender's maintained glTF 2.0
exporter.  That preserves Principled PBR graphs, image textures, UVs, vertex
colors, alpha modes, animation clips, and custom object metadata supported by
the glTF exporter.  Non-glTF shader nodes are reported as a warning because a
mobile PBR renderer cannot execute an arbitrary Blender node graph.
"""

from __future__ import annotations

import json
import os
import time
import zipfile
from pathlib import Path

import bpy
from bpy.props import BoolProperty, EnumProperty, PointerProperty, StringProperty
from bpy.types import Operator, Panel, PropertyGroup
from mathutils import Vector


bl_info = {
    "name": "Lumen Project Exporter",
    "author": "Lumen",
    "version": (1, 0, 0),
    "blender": (3, 6, 0),
    "location": "View3D > Sidebar > Lumen",
    "description": "Export a self-contained Blender scene for Lumen realtime visualization",
    "category": "Import-Export",
}


PACKAGE_FORMAT = "lumenpkg"
PACKAGE_VERSION = 1
SHELL_NAME = "shell.opt.glb"


class LUMEN_PG_export_settings(PropertyGroup):
    filepath: StringProperty(
        name="Export path",
        description="Absolute path or Blender-relative path for the Lumen export",
        subtype="FILE_PATH",
        default="//lumen_project.lumenpkg",
    )
    use_selection: BoolProperty(
        name="Selected objects only",
        description="Export only selected and visible objects instead of the whole scene",
        default=False,
    )
    export_animations: BoolProperty(
        name="Animations",
        description="Include supported Blender animation actions and NLA tracks",
        default=True,
    )
    export_custom_properties: BoolProperty(
        name="Custom properties",
        description="Write supported Blender custom properties as glTF extras",
        default=True,
    )


def _absolute_path(filepath: str, default_extension: str) -> Path:
    raw = (filepath or "").strip()
    if not raw:
        raw = str(Path.home() / "Downloads" / f"lumen_project{default_extension}")
    # Blender's // path is relative to the current .blend file.  An unsaved
    # scene has no project directory, and Blender may resolve // to the addon
    # installation folder, which is commonly read-only.  Use Downloads for
    # that case so the first export works without any path setup.
    if raw.startswith("//") and not bpy.data.filepath:
        path = Path.home() / "Downloads" / raw[2:]
    else:
        path = Path(bpy.path.abspath(raw)).expanduser()
    if not path.parent.exists() or not os.access(path.parent, os.W_OK):
        path = Path.home() / "Downloads" / path.name
    if path.suffix.lower() not in {".lumenpkg", ".glb"}:
        path = path.with_suffix(default_extension)
    return path


def _set_supported(options: dict, name: str, value) -> None:
    """Add an exporter option only when the installed Blender supports it."""
    try:
        properties = bpy.ops.export_scene.gltf.get_rna_type().properties
        if name in properties:
            options[name] = value
    except (AttributeError, TypeError, RuntimeError):
        # Older Blender builds expose the operator differently.  The core
        # options below are accepted by every supported Blender release.
        pass


def _scene_objects(scene: bpy.types.Scene, selected_only: bool) -> list[bpy.types.Object]:
    source = bpy.context.selected_objects if selected_only else scene.objects
    result = []
    for obj in source:
        if obj.type not in {"MESH", "CURVE", "SURFACE", "FONT", "META"}:
            continue
        try:
            if not obj.visible_get():
                continue
        except RuntimeError:
            if obj.hide_viewport:
                continue
        result.append(obj)
    return result


def _unit_scale(scene: bpy.types.Scene) -> float:
    value = float(scene.unit_settings.scale_length or 1.0)
    return value if value > 0.0 else 1.0


def _bounds(objects: list[bpy.types.Object], meters_per_unit: float) -> dict:
    points = []
    for obj in objects:
        try:
            points.extend(obj.matrix_world @ Vector(corner) for corner in obj.bound_box)
        except (AttributeError, TypeError, ValueError):
            # A few evaluated Blender object types do not expose bound_box.
            # Their world-space dimensions still provide a safe audit bound.
            try:
                center = obj.matrix_world.translation
                half = Vector(obj.dimensions) * 0.5
                points.extend(
                    center + Vector((sx * half.x, sy * half.y, sz * half.z))
                    for sx in (-1.0, 1.0)
                    for sy in (-1.0, 1.0)
                    for sz in (-1.0, 1.0)
                )
            except (AttributeError, TypeError, ValueError):
                continue
    if not points:
        return {
            "minMeters": [0.0, 0.0, 0.0],
            "maxMeters": [0.0, 0.0, 0.0],
            "dimensionsMeters": [0.0, 0.0, 0.0],
        }
    minimum = [min(point[i] for point in points) * meters_per_unit for i in range(3)]
    maximum = [max(point[i] for point in points) * meters_per_unit for i in range(3)]
    return {
        "minMeters": [round(float(value), 6) for value in minimum],
        "maxMeters": [round(float(value), 6) for value in maximum],
        "dimensionsMeters": [round(float(maximum[i] - minimum[i]), 6) for i in range(3)],
    }


def _material_report(objects: list[bpy.types.Object]) -> tuple[list[dict], list[str]]:
    materials = {}
    warnings = []
    for obj in objects:
        data = getattr(obj, "data", None)
        for material in getattr(data, "materials", []) or []:
            if material is None or material.name in materials:
                continue
            node_types = set()
            image_count = 0
            has_principled = False
            if material.use_nodes and material.node_tree:
                for node in material.node_tree.nodes:
                    node_types.add(node.type)
                    if node.type == "BSDF_PRINCIPLED":
                        has_principled = True
                    elif node.type == "TEX_IMAGE":
                        image_count += 1
            if not has_principled:
                warnings.append(
                    f"'{material.name}' Principled BSDF ishlatmaydi; glTF fallback ko‘rinishi mumkin."
                )
            materials[material.name] = {
                "name": material.name,
                "useNodes": bool(material.use_nodes),
                "principled": has_principled,
                "imageTextures": image_count,
                "nodeTypes": sorted(node_types),
            }
    return list(materials.values()), warnings


def _export_options(settings: LUMEN_PG_export_settings) -> dict:
    options = {
        "filepath": "",
        "export_format": "GLB",
        "use_selection": bool(settings.use_selection),
        "export_apply": True,
        "export_yup": True,
        "export_animations": bool(settings.export_animations),
        "export_materials": "EXPORT",
        "export_image_format": "AUTO",
        "export_texcoords": True,
        "export_normals": True,
        "export_tangents": True,
        "export_colors": True,
        "export_attributes": True,
        "export_extras": bool(settings.export_custom_properties),
        "export_lights": False,
        "export_cameras": False,
        "export_current_frame": False,
    }
    supported = {}
    for name, value in options.items():
        if name == "filepath":
            supported[name] = value
        else:
            _set_supported(supported, name, value)
    return supported


def _write_package(output: Path, glb: Path, manifest: dict) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = output.with_name(f".{output.name}.part")
    if temporary.exists():
        temporary.unlink()
    try:
        # STORE is intentional: Lumen's package loader can stream/extract the
        # GLB without paying a second decompression cost on the tablet.
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_STORED) as package:
            package.writestr(
                "manifest.json",
                json.dumps(manifest, ensure_ascii=False, indent=2).encode("utf-8"),
            )
            package.write(glb, SHELL_NAME)
        os.replace(temporary, output)
    finally:
        if temporary.exists():
            temporary.unlink()


def _manifest(scene: bpy.types.Scene, objects: list[bpy.types.Object], materials: list[dict], warnings: list[str]) -> dict:
    meters_per_unit = _unit_scale(scene)
    return {
        "format": PACKAGE_FORMAT,
        "version": PACKAGE_VERSION,
        "generator": "Lumen Blender Exporter 1.0",
        "shell": SHELL_NAME,
        "scene": scene.name,
        "sourceFile": bpy.data.filepath,
        "createdAtUtc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "units": {
            "system": scene.unit_settings.system or "NONE",
            "scaleLength": meters_per_unit,
            "metersPerBlenderUnit": meters_per_unit,
            "coordinateSystem": "glTF 2.0, Y-up, meters",
        },
        "bounds": _bounds(objects, meters_per_unit),
        "objectCount": len(objects),
        "materialCount": len(materials),
        "materials": materials,
        "texturesEmbedded": True,
        "warnings": warnings,
    }


class LUMEN_OT_export_project(Operator):
    bl_idname = "lumen.export_project"
    bl_label = "Export to Lumen"
    bl_description = "Export the Blender scene as a self-contained Lumen project"
    bl_options = {"REGISTER"}

    mode: EnumProperty(
        name="Export mode",
        items=(
            ("LUMENPKG", "Lumen Package", "Package for direct Lumen import"),
            ("GLB", "Embedded GLB", "Single embedded-texture GLB"),
        ),
        default="LUMENPKG",
    )

    def execute(self, context):
        scene = context.scene
        settings = scene.lumen_export_settings
        output = _absolute_path(settings.filepath, ".lumenpkg" if self.mode == "LUMENPKG" else ".glb")
        if self.mode == "LUMENPKG":
            output = output.with_suffix(".lumenpkg")
        else:
            output = output.with_suffix(".glb")

        objects = _scene_objects(scene, settings.use_selection)
        if not objects:
            self.report({"ERROR"}, "Eksport qilinadigan ko‘rinadigan mesh topilmadi.")
            return {"CANCELLED"}

        materials, warnings = _material_report(objects)
        output.parent.mkdir(parents=True, exist_ok=True)
        # The Blender exporter appends .glb whenever the supplied path does
        # not already end in .glb.  Keep the staging file's final suffix .glb
        # so it never becomes the invalid .glb.part.glb.
        temporary_glb = output if self.mode == "GLB" else output.with_name(f".{output.stem}.export.glb")
        try:
            options = _export_options(settings)
            options["filepath"] = str(temporary_glb)
            bpy.ops.export_scene.gltf(**options)
            if not temporary_glb.is_file() or temporary_glb.stat().st_size < 20:
                raise RuntimeError("Blender glTF exporter GLB faylini yaratmadi.")

            manifest = _manifest(scene, objects, materials, warnings)
            if self.mode == "LUMENPKG":
                _write_package(output, temporary_glb, manifest)
            else:
                sidecar = output.with_suffix(".lumen.json")
                sidecar.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception as error:
            self.report({"ERROR"}, f"Lumen eksport xatosi: {error}")
            return {"CANCELLED"}
        finally:
            if self.mode == "LUMENPKG" and temporary_glb.exists():
                temporary_glb.unlink()

        message = f"Lumen eksport qilindi: {output.name} ({len(objects)} obyekt, {len(materials)} material)"
        if warnings:
            message += f"; {len(warnings)} ta material fallback ogohlantirishi"
            self.report({"WARNING"}, message)
        else:
            self.report({"INFO"}, message)
        return {"FINISHED"}


class LUMEN_OT_validate_scene(Operator):
    bl_idname = "lumen.validate_scene"
    bl_label = "Validate Lumen scene"
    bl_description = "Check objects, units, materials and dimensions before export"
    bl_options = {"REGISTER"}

    def execute(self, context):
        scene = context.scene
        settings = scene.lumen_export_settings
        objects = _scene_objects(scene, settings.use_selection)
        materials, warnings = _material_report(objects)
        bounds = _bounds(objects, _unit_scale(scene))
        dimensions = bounds["dimensionsMeters"]
        if not objects:
            self.report({"ERROR"}, "Eksport qilinadigan ko‘rinadigan mesh topilmadi.")
            return {"CANCELLED"}
        message = (
            f"Lumen tekshiruv: {len(objects)} obyekt, {len(materials)} material, "
            f"o‘lcham {dimensions[0]:.3f} × {dimensions[1]:.3f} × {dimensions[2]:.3f} m"
        )
        if warnings:
            self.report({"WARNING"}, message + f"; {len(warnings)} ta material fallback talab qiladi")
        else:
            self.report({"INFO"}, message + "; materiallar glTF PBR uchun tayyor")
        return {"FINISHED"}


class LUMEN_PT_export(Panel):
    bl_label = "Lumen Export"
    bl_idname = "LUMEN_PT_export"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "Lumen"

    def draw(self, context):
        layout = self.layout
        settings = context.scene.lumen_export_settings
        layout.prop(settings, "filepath", text="Fayl")
        layout.prop(settings, "use_selection")
        layout.prop(settings, "export_animations")
        layout.prop(settings, "export_custom_properties")
        layout.separator()
        row = layout.row(align=True)
        package = row.operator(LUMEN_OT_export_project.bl_idname, text="Lumen Package", icon="PACKAGE")
        package.mode = "LUMENPKG"
        glb = row.operator(LUMEN_OT_export_project.bl_idname, text="GLB", icon="EXPORT")
        glb.mode = "GLB"
        layout.operator(LUMEN_OT_validate_scene.bl_idname, icon="CHECKMARK")
        box = layout.box()
        box.label(text="O‘lchamlar sahna birliklaridan metrga", icon="INFO")
        box.label(text="aylantiriladi va manifestga yoziladi.")
        box.label(text="Teksturalar GLB ichiga joylanadi.")


CLASSES = (LUMEN_PG_export_settings, LUMEN_OT_export_project, LUMEN_OT_validate_scene, LUMEN_PT_export)


def register():
    for cls in CLASSES:
        bpy.utils.register_class(cls)
    bpy.types.Scene.lumen_export_settings = PointerProperty(type=LUMEN_PG_export_settings)


def unregister():
    if hasattr(bpy.types.Scene, "lumen_export_settings"):
        del bpy.types.Scene.lumen_export_settings
    for cls in reversed(CLASSES):
        bpy.utils.unregister_class(cls)


if __name__ == "__main__":
    register()
