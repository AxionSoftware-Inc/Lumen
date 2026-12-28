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
import math
import os
import struct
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
    "version": (1, 1, 0),
    "blender": (3, 6, 0),
    "location": "View3D > Sidebar > Lumen",
    "description": "Export a self-contained Blender scene (with lights & categories) for Lumen realtime visualization",
    "category": "Import-Export",
}


PACKAGE_FORMAT = "lumenpkg"
PACKAGE_VERSION = 1
SHELL_NAME = "shell.opt.glb"

LUMEN_LIGHT_CATEGORY_ITEMS = (
    ("auto", "Avto (Nomi/turiga ko‘ra)", "Detect architectural fixture category automatically"),
    ("chandelier", "Lyustra (Chandelier)", "Central multi-bulb room chandelier"),
    ("pendant", "Osma chiroq (Pendant)", "Hanging pendant over table or island"),
    ("downlight", "Shift spoti (Downlight)", "Recessed ceiling downlight spot"),
    ("sconce", "Devor bra (Wall Sconce)", "Wall-mounted sconce"),
    ("floor_lamp", "Torsher (Floor Lamp)", "Standing floor lamp"),
    ("table_lamp", "Stol chirog‘i (Table Lamp)", "Tabletop / bedside lamp"),
    ("linear", "LED lenta (Linear)", "Linear strip or cove light"),
    ("spotlight", "Proyektor (Spotlight)", "Directional track or accent spotlight"),
)


def _on_light_category_update(self, context):
    obj = getattr(context, "active_object", None)
    if obj is None or obj.type != "LIGHT":
        return
    val = self.active_light_category
    if val == "auto":
        if "lumen_category" in obj:
            del obj["lumen_category"]
    else:
        obj["lumen_category"] = val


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
    export_lights: BoolProperty(
        name="Export lights",
        description="Include Blender interior lights (Point, Spot, Area) with categories & shadows",
        default=True,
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
    active_light_category: EnumProperty(
        name="Kategoriya",
        description="Architectural category written into Lumen light metadata for the active light",
        items=LUMEN_LIGHT_CATEGORY_ITEMS,
        default="auto",
        update=_on_light_category_update,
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


def _rgba_from_material(material, principled=None) -> tuple[float, float, float, float]:
    """Return a useful solid-color fallback for a material graph we cannot export."""
    try:
        rgba = tuple(float(value) for value in material.diffuse_color[:4])
    except (AttributeError, TypeError, ValueError):
        rgba = ()
    if len(rgba) != 4 or not all(math.isfinite(value) for value in rgba):
        rgba = ()
    if rgba and principled is not None:
        try:
            default = tuple(float(value) for value in principled.inputs["Base Color"].default_value[:4])
            # Blender often leaves diffuse_color at neutral grey while a simple
            # Principled graph contains the authored solid colour.
            if all(abs(value - 0.8) < 0.005 for value in rgba[:3]) and default:
                rgba = default
        except (KeyError, AttributeError, TypeError, ValueError):
            pass
    if len(rgba) == 4:
        return tuple(max(0.0, min(1.0, value)) for value in rgba)
    return (0.8, 0.8, 0.8, 1.0)


def _safe_gltf_chain(socket, visited=None) -> bool:
    """Whether a socket is made from nodes Blender's glTF exporter can preserve."""
    if not getattr(socket, "is_linked", False):
        return True
    visited = visited or set()
    link = socket.links[0]
    node = link.from_node
    key = (node.as_pointer(), socket.as_pointer())
    if key in visited:
        return True
    visited.add(key)
    # Keep the exporter-friendly image path intact.  Procedural colour ramps,
    # Mix nodes, and shader groups are not portable to mobile glTF PBR.
    if node.type == "TEX_IMAGE":
        return True
    if node.type in {"TEX_COORD", "MAPPING"}:
        return all(_safe_gltf_chain(inp, visited) for inp in node.inputs if inp.is_linked)
    return False


def _prepare_materials_for_export(objects: list[bpy.types.Object]) -> list[tuple]:
    """Adapt unsupported Blender graphs to mobile Principled PBR temporarily.

    Blender's glTF exporter silently falls back to white for many perfectly valid
    Blender node graphs (Noise/Voronoi/ColorRamp/Mix/Groups).  The tablet cannot
    execute those graphs either, so retaining the unsupported links only produces
    a misleading white scene.  We keep direct image-texture chains untouched and
    replace unsupported paths with the material's authored viewport colour.  All
    edits are recorded and restored after export so the artist's Blender scene is
    never changed by pressing Export.
    """
    touched = []
    seen = set()
    for obj in objects:
        data = getattr(obj, "data", None)
        for material in getattr(data, "materials", []) or []:
            if material is None or material.name in seen:
                continue
            seen.add(material.name)
            record = {"material": material, "use_nodes": bool(material.use_nodes), "links": [], "added": [], "values": [], "created": []}
            try:
                if not material.use_nodes:
                    material.use_nodes = True
                tree = material.node_tree
                if tree is None:
                    touched.append(record)
                    continue
                nodes = tree.nodes
                links = tree.links
                output = next((node for node in nodes if node.type == "OUTPUT_MATERIAL"), None)
                principled = next((node for node in nodes if node.type == "BSDF_PRINCIPLED"), None)
                created_principled = principled is None
                image_nodes = [node for node in nodes if node.type == "TEX_IMAGE"]
                if principled is None:
                    principled = nodes.new("ShaderNodeBsdfPrincipled")
                    principled.name = "Lumen Export Principled"
                    record["created"].append(principled)
                rgba = _rgba_from_material(material, principled)
                try:
                    base = principled.inputs["Base Color"]
                    if created_principled:
                        base.default_value = rgba
                        if image_nodes and not base.is_linked:
                            color = image_nodes[0].outputs.get("Color")
                            if color is not None:
                                links.new(color, base)
                                record["added"].append((color, base))
                    elif base.is_linked and not _safe_gltf_chain(base):
                        # Preserve image-backed graphs even when a procedural
                        # intermediate is not portable; Blender can often
                        # recover the authored bitmap during glTF export.
                        if not image_nodes:
                            for link in list(base.links):
                                record["links"].append((link.from_socket, link.to_socket))
                                links.remove(link)
                            record["values"].append((base, tuple(base.default_value)))
                            base.default_value = rgba
                except (KeyError, AttributeError, TypeError, ValueError):
                    pass
                if output is None:
                    output = nodes.new("ShaderNodeOutputMaterial")
                    output.name = "Lumen Export Output"
                    record["created"].append(output)
                surface = output.inputs.get("Surface")
                if surface is not None:
                    for link in list(surface.links):
                        if link.from_node != principled:
                            record["links"].append((link.from_socket, link.to_socket))
                            links.remove(link)
                    if not surface.is_linked:
                        links.new(principled.outputs["BSDF"], surface)
                        record["added"].append((principled.outputs["BSDF"], surface))
                touched.append(record)
            except (AttributeError, RuntimeError, TypeError, ValueError):
                # A linked/read-only Blender material should still be exported;
                # it is reported by _material_report rather than blocking export.
                continue
    return touched


def _restore_materials_after_export(records: list[tuple]) -> None:
    for record in reversed(records):
        material = record["material"]
        try:
            tree = material.node_tree
            if tree is not None:
                links = tree.links
                for from_socket, to_socket in record["added"]:
                    for link in list(to_socket.links):
                        if link.from_socket == from_socket:
                            try:
                                links.remove(link)
                            except (RuntimeError, ReferenceError):
                                pass
                for from_socket, to_socket in record["links"]:
                    try:
                        links.new(from_socket, to_socket)
                    except (RuntimeError, TypeError):
                        pass
                for socket, value in record["values"]:
                    try:
                        socket.default_value = value
                    except (RuntimeError, TypeError, ValueError):
                        pass
                for node in record["created"]:
                    try:
                        tree.nodes.remove(node)
                    except (RuntimeError, ReferenceError):
                        pass
            material.use_nodes = record["use_nodes"]
        except (AttributeError, RuntimeError, ReferenceError):
            pass


def _kelvin_to_linear_rgb(kelvin: float) -> list[float]:
    temp = max(1500.0, min(12000.0, float(kelvin))) / 100.0
    if temp <= 66.0:
        r = 1.0
        g = max(0.0, min(1.0, (99.4708025861 * math.log(max(temp, 1.0)) - 161.1195681661) / 255.0))
        b = 0.0 if temp <= 19.0 else max(0.0, min(1.0, (138.5177312231 * math.log(max(temp - 10.0, 1.0)) - 305.0447927307) / 255.0))
    else:
        r = max(0.0, min(1.0, (329.698727446 * ((temp - 60.0) ** -0.1332047592)) / 255.0))
        g = max(0.0, min(1.0, (288.1221695283 * ((temp - 60.0) ** -0.0755148492)) / 255.0))
        b = 1.0
    # sRGB to approximate linear
    return [round((c ** 2.2), 4) for c in (r, g, b)]


def _infer_light_category(obj: bpy.types.Object, light_data, world_z_m: float, down_dot: float) -> str:
    explicit = obj.get("lumen_category") or getattr(light_data, "get", lambda *_: None)("lumen_category")
    if isinstance(explicit, str) and explicit in {item[0] for item in LUMEN_LIGHT_CATEGORY_ITEMS if item[0] != "auto"}:
        return explicit

    parts = [obj.name or "", getattr(light_data, "name", "") or ""]
    if obj.parent is not None:
        parts.append(obj.parent.name or "")
    for col in getattr(obj, "users_collection", ()) or ():
        parts.append(col.name or "")
    text = " ".join(parts).lower()

    if any(k in text for k in ("chandelier", "lyustra", "lustre", "candelabra")):
        return "chandelier"
    if any(k in text for k in ("pendant", "osma", "hang", "drop_light")):
        return "pendant"
    if any(k in text for k in ("sconce", "bra", "wall_light", "walllamp", "devor")):
        return "sconce"
    if any(k in text for k in ("floor", "torsher", "standing", "torchiere")):
        return "floor_lamp"
    if any(k in text for k in ("table", "desk", "bedside", "nightstand", "stol")):
        return "table_lamp"
    if any(k in text for k in ("linear", "strip", "cove", "profile", "neon", "lenta", "tube")):
        return "linear"
    if any(k in text for k in ("downlight", "recessed", "can_light", "potlight", "spot_ceiling")):
        return "downlight"
    if any(k in text for k in ("track", "spot", "projector", "proyektor")):
        return "spotlight"

    ltype = getattr(light_data, "type", "POINT")
    if ltype == "AREA":
        sx = float(getattr(light_data, "size", 0.5) or 0.5)
        sy = float(getattr(light_data, "size_y", sx) or sx) if getattr(light_data, "shape", "SQUARE") in {"RECTANGLE", "ELLIPSE"} else sx
        if max(sx, sy) > max(0.05, min(sx, sy) * 2.4):
            return "linear"
        return "downlight" if down_dot > 0.65 else "sconce"
    if ltype == "SPOT":
        return "downlight" if down_dot > 0.72 and world_z_m >= 1.9 else "spotlight"
    if world_z_m >= 2.15:
        return "pendant"
    if world_z_m >= 1.35:
        return "sconce"
    if world_z_m >= 0.70:
        return "table_lamp"
    return "floor_lamp"


def _extract_light_color_and_kelvin(light_data) -> tuple[list[float], int]:
    r, g, b = (float(c) for c in light_data.color)
    kelvin = 3000
    # Blender 4.0+/5.x physical temperature support
    if getattr(light_data, "use_temperature", False):
        kelvin = int(round(float(getattr(light_data, "temperature", 3000.0) or 3000.0)))
        tr, tg, tb = _kelvin_to_linear_rgb(kelvin)
        r *= tr
        g *= tg
        b *= tb
    elif getattr(light_data, "use_nodes", False) and getattr(light_data, "node_tree", None):
        for node in light_data.node_tree.nodes:
            if node.type == "BLACKBODY":
                k_val = float(node.inputs["Temperature"].default_value)
                kelvin = int(round(k_val))
                tr, tg, tb = _kelvin_to_linear_rgb(kelvin)
                r, g, b = tr, tg, tb
                break
    else:
        # Infer rough CCT from tint warmth
        if r > b * 1.18:
            kelvin = 2700
        elif b > r * 1.12:
            kelvin = 5600
        else:
            kelvin = 3500
    mx = max(r, g, b, 1e-4)
    return [round(min(1.0, max(0.0, c / mx)), 4) for c in (r, g, b)], max(1800, min(9000, kelvin))


def _collect_lights(scene: bpy.types.Scene, selected_only: bool, meters_per_unit: float) -> list[dict]:
    source = bpy.context.selected_objects if selected_only else scene.objects
    collected = []
    for idx, obj in enumerate(source):
        if obj.type != "LIGHT" or obj.data is None:
            continue
        try:
            if not obj.visible_get():
                continue
        except RuntimeError:
            if obj.hide_viewport:
                continue

        light_data = obj.data
        ltype = getattr(light_data, "type", "POINT")
        if ltype == "SUN":
            # Sun is controlled interactively by Lumen's Solar Hemisphere.
            continue

        mat = obj.matrix_world
        loc = mat.translation
        px = round(float(loc.x) * meters_per_unit, 5)
        py = round(float(loc.z) * meters_per_unit, 5)
        pz = round(float(-loc.y) * meters_per_unit, 5)

        aim_b = (mat.to_3x3() @ Vector((0.0, 0.0, -1.0))).normalized()
        dx, dy, dz = float(aim_b.x), float(aim_b.z), float(-aim_b.y)
        dlen = math.sqrt(dx * dx + dy * dy + dz * dz) or 1.0
        dx, dy, dz = dx / dlen, dy / dlen, dz / dlen
        down_dot = -dy

        category = _infer_light_category(obj, light_data, py, down_dot)
        color, kelvin = _extract_light_color_and_kelvin(light_data)

        energy = float(getattr(light_data, "energy", 50.0) or 50.0)
        # Map Blender Watts / radiant flux to perceptual architectural lumens.
        if ltype == "AREA":
            lumens = max(250.0, min(4800.0, energy * 16.0))
        elif ltype == "SPOT":
            lumens = max(200.0, min(4500.0, energy * 14.0))
        else:
            lumens = max(200.0, min(4500.0, energy * 18.0))

        cutoff = float(getattr(light_data, "cutoff_distance", 0.0) or 0.0)
        use_custom_dist = bool(getattr(light_data, "use_custom_distance", False))
        light_range = cutoff * meters_per_unit if (use_custom_dist and cutoff > 0.1) else (7.5 if category in {"chandelier", "linear"} else 6.0)
        light_range = round(max(2.2, min(18.0, light_range)), 3)

        if ltype == "SPOT":
            outer = float(getattr(light_data, "spot_size", math.radians(65.0)) or math.radians(65.0))
            blend = float(getattr(light_data, "spot_blend", 0.25) or 0.25)
            outer = max(0.25, min(math.pi * 0.48, outer * 0.5))
            inner = max(0.05, outer * (1.0 - min(0.95, max(0.05, blend))))
            out_type = "spot"
        elif ltype == "AREA":
            outer = math.radians(58.0)
            inner = math.radians(22.0)
            out_type = "area"
        else:
            outer = math.radians(64.0)
            inner = math.radians(20.0)
            out_type = "point"

        cast_shadows = bool(getattr(light_data, "use_shadow", True))
        if category in {"table_lamp", "linear"}:
            cast_shadows = False

        collected.append({
            "id": f"blender_{idx}_{obj.name}",
            "name": obj.name,
            "source": "blender",
            "type": out_type,
            "category": category,
            "position": [px, py, pz],
            "direction": [round(dx, 5), round(dy, 5), round(dz, 5)],
            "color": color,
            "kelvin": kelvin,
            "lumens": round(lumens, 1),
            "range": light_range,
            "innerConeRad": round(inner, 4),
            "outerConeRad": round(outer, 4),
            "castShadows": cast_shadows,
        })
    return collected


def _inject_glb_lumen_lights(glb_path: Path, lights: list[dict]) -> None:
    if not lights or not glb_path.is_file():
        return
    raw = glb_path.read_bytes()
    if len(raw) < 28:
        return
    magic, version, _ = struct.unpack_from("<III", raw, 0)
    if magic != 0x46546C67 or version != 2:
        return
    json_len, json_type = struct.unpack_from("<II", raw, 12)
    if json_type != 0x4E4F534A or 20 + json_len > len(raw):
        return
    root = json.loads(raw[20 : 20 + json_len].decode("utf-8").rstrip("\x00 "))
    extras = root.get("extras")
    if not isinstance(extras, dict):
        extras = {}
    extras["lumenLights"] = lights
    root["extras"] = extras

    bin_tail = raw[20 + ((json_len + 3) & ~3) :]
    json_bytes = json.dumps(root, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    pad = (4 - (len(json_bytes) & 3)) & 3
    padded_json = json_bytes + (b" " * pad)
    total_len = 12 + 8 + len(padded_json) + len(bin_tail)
    header = struct.pack("<IIIII", magic, version, total_len, len(padded_json), 0x4E4F534A)
    tmp = glb_path.with_name(f".{glb_path.name}.lpatch")
    tmp.write_bytes(header + padded_json + bin_tail)
    os.replace(tmp, glb_path)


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
        "export_lights": bool(settings.export_lights),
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


def _manifest(
    scene: bpy.types.Scene,
    objects: list[bpy.types.Object],
    materials: list[dict],
    warnings: list[str],
    lights: list[dict] | None = None,
) -> dict:
    meters_per_unit = _unit_scale(scene)
    light_list = lights or []
    return {
        "format": PACKAGE_FORMAT,
        "version": PACKAGE_VERSION,
        "generator": "Lumen Blender Exporter 1.1",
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
        "lightCount": len(light_list),
        "lights": light_list,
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

        meters_per_unit = _unit_scale(scene)
        lights = _collect_lights(scene, settings.use_selection, meters_per_unit) if settings.export_lights else []
        output.parent.mkdir(parents=True, exist_ok=True)
        material_restore = _prepare_materials_for_export(objects)
        # The Blender exporter appends .glb whenever the supplied path does
        # not already end in .glb.  Keep the staging file's final suffix .glb
        # so it never becomes the invalid .glb.part.glb.
        temporary_glb = output if self.mode == "GLB" else output.with_name(f".{output.stem}.export.glb")
        try:
            materials, warnings = _material_report(objects)
            options = _export_options(settings)
            options["filepath"] = str(temporary_glb)
            bpy.ops.export_scene.gltf(**options)
            if not temporary_glb.is_file() or temporary_glb.stat().st_size < 20:
                raise RuntimeError("Blender glTF exporter GLB faylini yaratmadi.")

            if lights:
                _inject_glb_lumen_lights(temporary_glb, lights)

            manifest = _manifest(scene, objects, materials, warnings, lights=lights)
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
            _restore_materials_after_export(material_restore)

        message = f"Lumen eksport qilindi: {output.name} ({len(objects)} obyekt, {len(materials)} material, {len(lights)} chiroq)"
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
        meters_per_unit = _unit_scale(scene)
        lights = _collect_lights(scene, settings.use_selection, meters_per_unit) if settings.export_lights else []
        bounds = _bounds(objects, meters_per_unit)
        dimensions = bounds["dimensionsMeters"]
        if not objects:
            self.report({"ERROR"}, "Eksport qilinadigan ko‘rinadigan mesh topilmadi.")
            return {"CANCELLED"}
        message = (
            f"Lumen tekshiruv: {len(objects)} obyekt, {len(materials)} material, {len(lights)} chiroq, "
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
        layout.prop(settings, "export_lights")
        layout.prop(settings, "export_animations")
        layout.prop(settings, "export_custom_properties")
        active = getattr(context, "active_object", None)
        if active is not None and active.type == "LIGHT":
            lbox = layout.box()
            lbox.label(text=f"Tanlangan chiroq: {active.name}", icon="LIGHT")
            lbox.prop(settings, "active_light_category")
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
