"""
Headless Blender 5.x High-Poly -> Low-Poly Asset Factory for Lumen (.lumenasset).

Converts million-polygon 3ds Max / FBX / OBJ / GLB furniture & props (or builds
studio sculpted starter presets) into ultra-lightweight 3-LOD PBR `.glb` assets
with high-to-low baked BaseColor, Tangent-Space Normal, and ORM (AO/Roughness/Metallic)
maps so every asset renders in 1 GPU instanced draw call at 100,000+ scale.
"""

import argparse
import json
import math
import os
import sys
import time

import bpy
from mathutils import Vector


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Lumen Asset Factory Baker")
    parser.add_argument("--input", default="", help="Input 3D file (.glb/.fbx/.obj/.dae/.ply)")
    parser.add_argument("--preset", default="", help="Optional built-in sculpted starter preset")
    parser.add_argument("--output-dir", required=True, help="Staging output folder")
    parser.add_argument("--id", required=True, help="Unique asset ID")
    parser.add_argument("--title", default="", help="Display title")
    parser.add_argument("--category", default="decor", help="Category ID")
    parser.add_argument("--target-tris", type=int, default=3500, help="LOD0 triangle budget")
    parser.add_argument("--tex-size", type=int, default=512, help="Baked texture resolution")
    parser.add_argument("--scale", type=float, default=1.0, help="Optional uniform scale")
    return parser.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def set_cycles_bake(scene, samples=16):
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 2
    scene.cycles.diffuse_bounces = 1
    scene.cycles.glossy_bounces = 1
    scene.render.bake.use_selected_to_active = True
    scene.render.bake.cage_extrusion = 0.024
    scene.render.bake.max_ray_distance = 0.048
    scene.render.bake.margin = 16
    scene.render.bake.margin_type = "EXTEND"


def make_pbr_mat(name, color, roughness=0.55, metallic=0.0, coat=0.0, emission=None, emission_strength=0.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
    if emission is not None and "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def add_procedural_bump(mat, scale=18.0, strength=0.08):
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = scale
    noise.inputs["Detail"].default_value = 6.0
    noise.inputs["Roughness"].default_value = 0.6
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = strength
    bump.inputs["Distance"].default_value = 0.015
    nt.links.new(tex_coord.outputs["Object"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


def add_bevel_and_subsurf(obj, bevel_w=0.015, subdiv=2):
    if bevel_w > 0:
        bev = obj.modifiers.new("Bevel", "BEVEL")
        bev.width = bevel_w
        bev.segments = 2
        bev.limit_method = "ANGLE"
    if subdiv > 0:
        sub = obj.modifiers.new("Subsurf", "SUBSURF")
        sub.levels = subdiv
        sub.render_levels = subdiv
    for p in obj.data.polygons:
        p.use_smooth = True


def apply_all_modifiers(obj):
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    for mod in list(obj.modifiers):
        try:
            bpy.ops.object.modifier_apply(modifier=mod.name)
        except Exception:
            pass
    obj.select_set(False)


def join_objects(objs, name="HighPoly"):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        apply_all_modifiers(o)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    joined = bpy.context.active_object
    joined.name = name
    return joined


def make_box(name, loc, size, mat, bevel_w=0.012, subdiv=1, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.data.materials.append(mat)
    add_bevel_and_subsurf(obj, bevel_w=bevel_w, subdiv=subdiv)
    return obj


def make_cyl(name, loc, radius, depth, mat, verts=28, rot=(0, 0, 0), taper_top=1.0):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth, location=loc, rotation=rot)
    obj = bpy.context.active_object
    obj.name = name
    if abs(taper_top - 1.0) > 1e-4:
        for v in obj.data.vertices:
            if v.co.z > 0:
                v.co.x *= taper_top
                v.co.y *= taper_top
    obj.data.materials.append(mat)
    for p in obj.data.polygons:
        p.use_smooth = True
    return obj


def sculpt_cushion(obj, pinch=0.08):
    # Applies subtle pillow fullness & seam pinch to subdivided cushion geometry.
    apply_all_modifiers(obj)
    verts = obj.data.vertices
    if not verts:
        return
    xs = [v.co.x for v in verts]
    ys = [v.co.y for v in verts]
    zs = [v.co.z for v in verts]
    cx = (min(xs) + max(xs)) * 0.5
    cy = (min(ys) + max(ys)) * 0.5
    cz = (min(zs) + max(zs)) * 0.5
    hx = max((max(xs) - min(xs)) * 0.5, 1e-4)
    hy = max((max(ys) - min(ys)) * 0.5, 1e-4)
    hz = max((max(zs) - min(zs)) * 0.5, 1e-4)
    for v in verts:
        nx = (v.co.x - cx) / hx
        ny = (v.co.y - cy) / hy
        nz = (v.co.z - cz) / hz
        puff = max(0.0, 1.0 - (nx * nx * 0.45 + ny * ny * 0.45)) * (1.0 - nz * nz * 0.3)
        v.co.z += math.copysign(puff * pinch * hz, nz if abs(nz) > 0.05 else 1.0)
        # Button tuft dimple near center top/front
        r2 = nx * nx + ny * ny
        if r2 < 0.08 and nz > 0.2:
            v.co.z -= (0.08 - r2) * 0.16 * hz
    obj.data.update()


def build_preset(preset_id):
    parts = []
    if preset_id == "nordic_sofa":
        fabric = make_pbr_mat("BoucleFabric", (0.78, 0.75, 0.70), roughness=0.88)
        add_procedural_bump(fabric, scale=65.0, strength=0.14)
        pillow_mat = make_pbr_mat("AccentPillow", (0.34, 0.42, 0.37), roughness=0.82)
        add_procedural_bump(pillow_mat, scale=55.0, strength=0.12)
        oak = make_pbr_mat("WarmOak", (0.48, 0.33, 0.19), roughness=0.45)
        add_procedural_bump(oak, scale=18.0, strength=0.05)

        # Base plinth + frame
        parts.append(make_box("Base", (0, 0, 0.21), (2.14, 0.88, 0.14), oak, bevel_w=0.015, subdiv=1))
        parts.append(make_box("BackFrame", (0, 0.35, 0.54), (2.16, 0.16, 0.52), fabric, bevel_w=0.03, subdiv=2))
        for side in (-0.98, 0.98):
            parts.append(make_box("Arm", (side, 0.0, 0.45), (0.20, 0.88, 0.42), fabric, bevel_w=0.035, subdiv=2))
        # 3 seat cushions + 3 back cushions with sculpted puff & seams
        for i, sx in enumerate((-0.59, 0.0, 0.59)):
            seat = make_box(f"Seat{i}", (sx, -0.04, 0.35), (0.58, 0.76, 0.16), fabric, bevel_w=0.025, subdiv=3)
            sculpt_cushion(seat, pinch=0.22)
            parts.append(seat)
            back = make_box(f"Back{i}", (sx, 0.22, 0.62), (0.57, 0.18, 0.40), fabric, bevel_w=0.028, subdiv=3, rot=(0.14, 0, 0))
            sculpt_cushion(back, pinch=0.24)
            parts.append(back)
        for sx, rotz in ((-0.76, 0.26), (0.76, -0.22)):
            pil = make_box("Pillow", (sx, 0.12, 0.54), (0.34, 0.13, 0.34), pillow_mat, bevel_w=0.03, subdiv=3, rot=(0.24, 0.06, rotz))
            sculpt_cushion(pil, pinch=0.35)
            parts.append(pil)
        for lx in (-0.96, 0.96):
            for ly in (-0.34, 0.34):
                parts.append(make_cyl("Leg", (lx, ly, 0.075), 0.024, 0.15, oak, verts=20, taper_top=1.35))

    elif preset_id == "accent_chair":
        leather = make_pbr_mat("CognacLeather", (0.46, 0.22, 0.11), roughness=0.42, coat=0.15)
        add_procedural_bump(leather, scale=42.0, strength=0.08)
        walnut = make_pbr_mat("WalnutWood", (0.22, 0.13, 0.08), roughness=0.38)
        brass = make_pbr_mat("BrushedBrass", (0.78, 0.62, 0.32), roughness=0.28, metallic=0.95)

        seat = make_box("Seat", (0, -0.02, 0.39), (0.66, 0.64, 0.15), leather, bevel_w=0.03, subdiv=3)
        sculpt_cushion(seat, pinch=0.24)
        parts.append(seat)
        back = make_box("Back", (0, 0.26, 0.66), (0.64, 0.14, 0.44), leather, bevel_w=0.03, subdiv=3, rot=(0.22, 0, 0))
        sculpt_cushion(back, pinch=0.22)
        parts.append(back)
        for side in (-0.35, 0.35):
            parts.append(make_box("ArmWood", (side, 0.0, 0.56), (0.055, 0.62, 0.045), walnut, bevel_w=0.012, subdiv=2))
            parts.append(make_cyl("LegF", (side, -0.25, 0.28), 0.019, 0.56, walnut, verts=18))
            parts.append(make_cyl("LegB", (side, 0.25, 0.28), 0.019, 0.56, walnut, verts=18))
            parts.append(make_cyl("Foot", (side, -0.25, 0.02), 0.021, 0.04, brass, verts=16))
            parts.append(make_cyl("FootB", (side, 0.25, 0.02), 0.021, 0.04, brass, verts=16))

    elif preset_id == "dining_table":
        marble = make_pbr_mat("TravertineTop", (0.79, 0.75, 0.68), roughness=0.32, coat=0.20)
        add_procedural_bump(marble, scale=14.0, strength=0.04)
        walnut = make_pbr_mat("DarkOak", (0.26, 0.17, 0.11), roughness=0.46)
        add_procedural_bump(walnut, scale=22.0, strength=0.06)

        parts.append(make_cyl("Top", (0, 0, 0.74), 0.82, 0.045, marble, verts=56))
        parts.append(make_cyl("BevelRim", (0, 0, 0.715), 0.78, 0.02, walnut, verts=56))
        # Fluted sculptural pedestal base
        parts.append(make_cyl("Core", (0, 0, 0.36), 0.20, 0.70, walnut, verts=32))
        parts.append(make_cyl("Plinth", (0, 0, 0.025), 0.42, 0.05, marble, verts=48))
        for k in range(18):
            ang = k * (2 * math.pi / 18)
            parts.append(make_cyl(f"Flute{k}", (math.cos(ang) * 0.20, math.sin(ang) * 0.20, 0.36), 0.028, 0.66, walnut, verts=12))

    elif preset_id == "arc_floor_lamp":
        dark_metal = make_pbr_mat("MatteBlackSteel", (0.06, 0.06, 0.07), roughness=0.34, metallic=0.88)
        brass = make_pbr_mat("WarmBrass", (0.82, 0.65, 0.34), roughness=0.24, metallic=0.96)
        marble = make_pbr_mat("NeroMarble", (0.10, 0.10, 0.11), roughness=0.22, coat=0.3)
        shade = make_pbr_mat("WarmLinenShade", (0.95, 0.86, 0.70), roughness=0.65, emission=(1.0, 0.82, 0.55), emission_strength=2.2)

        parts.append(make_cyl("Base", (0, 0, 0.025), 0.22, 0.05, marble, verts=40))
        parts.append(make_cyl("Stem", (0, 0, 0.90), 0.016, 1.75, dark_metal, verts=18))
        parts.append(make_cyl("ArmNeck", (0.24, 0, 1.76), 0.013, 0.52, brass, verts=16, rot=(0, math.pi * 0.46, 0)))
        parts.append(make_cyl("Cap", (0.48, 0, 1.66), 0.032, 0.05, brass, verts=20))
        parts.append(make_cyl("Shade", (0.48, 0, 1.54), 0.22, 0.24, shade, verts=36, taper_top=0.68))

    elif preset_id == "ficus_planter":
        pot = make_pbr_mat("CeramicPlanter", (0.82, 0.80, 0.76), roughness=0.38, coat=0.15)
        soil = make_pbr_mat("PottingSoil", (0.12, 0.09, 0.06), roughness=0.95)
        wood = make_pbr_mat("FicusBark", (0.28, 0.22, 0.16), roughness=0.82)
        leaf = make_pbr_mat("FicusLeaf", (0.11, 0.28, 0.07), roughness=0.45)

        parts.append(make_cyl("Pot", (0, 0, 0.21), 0.23, 0.42, pot, verts=36, taper_top=1.18))
        parts.append(make_cyl("Soil", (0, 0, 0.39), 0.24, 0.04, soil, verts=24))
        for k in range(16):
            ang = k * (2 * math.pi / 16)
            parts.append(make_cyl(f"Rib{k}", (math.cos(ang) * 0.24, math.sin(ang) * 0.24, 0.21), 0.014, 0.38, pot, verts=10))
        # Stems + layered botanical foliage clusters
        stems = [
            ((0, 0, 0.68), 0.018, 0.62, (0.06, 0.04, 0)),
            ((0.08, 0.05, 0.82), 0.014, 0.46, (0.28, -0.18, 0)),
            ((-0.09, -0.04, 0.78), 0.014, 0.44, (-0.24, 0.22, 0)),
        ]
        for loc, r, d, rot in stems:
            parts.append(make_cyl("Stem", loc, r, d, wood, verts=12, rot=rot))
        canopy = [
            (0.0, 0.0, 1.18, 0.24),
            (0.18, 0.12, 1.04, 0.20),
            (-0.19, -0.08, 1.00, 0.21),
            (0.10, -0.18, 0.94, 0.18),
            (-0.12, 0.17, 1.08, 0.19),
            (0.02, 0.02, 1.34, 0.16),
        ]
        for idx, (lx, ly, lz, rad) in enumerate(canopy):
            for b in range(7):
                ba = b * 2.39996 + idx
                bx = lx + math.cos(ba) * rad * 0.48
                by = ly + math.sin(ba) * rad * 0.48
                bz = lz + ((b % 3) - 1) * 0.07
                parts.append(make_box(f"Leaf{idx}_{b}", (bx, by, bz), (rad * 0.72, rad * 0.44, 0.018), leaf, bevel_w=0.004, subdiv=2, rot=(0.25, -0.18, ba)))

    elif preset_id == "park_bench":
        teak = make_pbr_mat("OutdoorTeak", (0.52, 0.34, 0.17), roughness=0.58)
        add_procedural_bump(teak, scale=28.0, strength=0.07)
        iron = make_pbr_mat("CastIron", (0.09, 0.10, 0.11), roughness=0.45, metallic=0.82)

        # 5 seat slats + 4 backrest slats
        for s in range(5):
            parts.append(make_box(f"SeatSlat{s}", (0, -0.18 + s * 0.095, 0.44), (1.76, 0.078, 0.032), teak, bevel_w=0.006, subdiv=1))
        for b in range(4):
            parts.append(make_box(f"BackSlat{b}", (0, 0.27 + b * 0.025, 0.56 + b * 0.095), (1.76, 0.032, 0.078), teak, bevel_w=0.006, subdiv=1, rot=(-0.18, 0, 0)))
        for sx in (-0.72, 0.72):
            parts.append(make_box("FrameLeg", (sx, 0.02, 0.22), (0.05, 0.48, 0.42), iron, bevel_w=0.008, subdiv=1))
            parts.append(make_box("BackPost", (sx, 0.26, 0.66), (0.05, 0.05, 0.48), iron, bevel_w=0.008, subdiv=1, rot=(-0.18, 0, 0)))
            parts.append(make_box("Armrest", (sx, 0.02, 0.61), (0.06, 0.46, 0.038), iron, bevel_w=0.008, subdiv=1))

    return join_objects(parts, name=preset_id)


def import_external_model(path):
    ext = os.path.splitext(path)[1].lower()
    if ext in (".glb", ".gltf"):
        bpy.ops.import_scene.gltf(filepath=path)
    elif ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=path)
    elif ext == ".obj":
        bpy.ops.wm.obj_import(filepath=path)
    elif ext == ".dae":
        bpy.ops.wm.collada_import(filepath=path)
    elif ext == ".ply":
        bpy.ops.wm.ply_import(filepath=path)
    elif ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=path)
    else:
        raise RuntimeError(f"Unsupported format: {ext}")

    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH" and len(o.data.polygons) > 0]
    if not meshes:
        raise RuntimeError("No mesh objects found in input model")
    return join_objects(meshes, name="HighPolySource")


def normalize_transform(obj, scale=1.0):
    bpy.context.view_layer.update()
    corners = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    min_x = min(v.x for v in corners)
    max_x = max(v.x for v in corners)
    min_y = min(v.y for v in corners)
    max_y = max(v.y for v in corners)
    min_z = min(v.z for v in corners)
    cx = (min_x + max_x) * 0.5
    cy = (min_y + max_y) * 0.5
    obj.location.x -= cx
    obj.location.y -= cy
    obj.location.z -= min_z
    if abs(scale - 1.0) > 1e-5:
        obj.scale *= scale
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    dims = obj.dimensions
    # Return Blender X, Z(height), Y(depth) mapped cleanly for Y-up runtime [width, height, depth]
    return [round(dims.x, 3), round(dims.z, 3), round(dims.y, 3)]


def tri_count(obj):
    return sum(max(1, len(p.vertices) - 2) for p in obj.data.polygons)


def make_decimated_copy(src_obj, name, target_tris):
    copy_obj = src_obj.copy()
    copy_obj.data = src_obj.data.copy()
    bpy.context.collection.objects.link(copy_obj)
    copy_obj.name = name

    src_tris = tri_count(copy_obj)
    if src_tris > target_tris:
        dec = copy_obj.modifiers.new("Decimate", "DECIMATE")
        dec.ratio = max(0.02, min(1.0, float(target_tris) / float(src_tris)))
        dec.use_collapse_triangulate = True
        apply_all_modifiers(copy_obj)
    return copy_obj


def unwrap_uv(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    if not obj.data.uv_layers:
        obj.data.uv_layers.new(name="UVMap")
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.015)
    bpy.ops.object.mode_set(mode="OBJECT")


def bake_channel_images(scene, high_obj, low_obj, tex_size, out_dir):
    # Prepare unified bake material on low_obj
    bake_mat = bpy.data.materials.new("LumenBakedMat")
    bake_mat.use_nodes = True
    nt = bake_mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    albedo_img = bpy.data.images.new("albedo", width=tex_size, height=tex_size)
    albedo_img.colorspace_settings.name = "sRGB"
    normal_img = bpy.data.images.new("normal", width=tex_size, height=tex_size)
    normal_img.colorspace_settings.name = "Non-Color"
    ao_img = bpy.data.images.new("ao", width=tex_size, height=tex_size)
    ao_img.colorspace_settings.name = "Non-Color"
    rough_img = bpy.data.images.new("roughness", width=tex_size, height=tex_size)
    rough_img.colorspace_settings.name = "Non-Color"
    metal_img = bpy.data.images.new("metallic", width=tex_size, height=tex_size)
    metal_img.colorspace_settings.name = "Non-Color"

    low_obj.data.materials.clear()
    low_obj.data.materials.append(bake_mat)

    bake_tex_node = nt.nodes.new("ShaderNodeTexImage")
    for n in nt.nodes:
        n.select = False
    bake_tex_node.select = True
    nt.nodes.active = bake_tex_node

    def select_high_to_low():
        bpy.ops.object.select_all(action="DESELECT")
        high_obj.hide_render = False
        low_obj.hide_render = False
        high_obj.select_set(True)
        low_obj.select_set(True)
        bpy.context.view_layer.objects.active = low_obj

    # 1. Bake Normal
    scene.cycles.samples = 8
    bake_tex_node.image = normal_img
    select_high_to_low()
    bpy.ops.object.bake(type="NORMAL", use_selected_to_active=True, normal_space="TANGENT")

    # 2. Bake AO
    scene.cycles.samples = 16
    bake_tex_node.image = ao_img
    select_high_to_low()
    bpy.ops.object.bake(type="AO", use_selected_to_active=True)

    # 3. Bake exact BaseColor / Roughness / Metallic via temporary Emit override on high_obj materials
    orig_links = []
    for mat in high_obj.data.materials:
        if mat and mat.use_nodes:
            mnt = mat.node_tree
            mout = next((n for n in mnt.nodes if n.type == "OUTPUT_MATERIAL"), None)
            mbsdf = next((n for n in mnt.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if mout and mbsdf:
                orig_links.append((mat, mnt, mout, mbsdf))

    def bake_bsdf_input_to_emit(input_name, target_img, default_scalar=0.0):
        scene.cycles.samples = 1
        created = []
        for mat, mnt, mout, mbsdf in orig_links:
            emit = mnt.nodes.new("ShaderNodeEmission")
            inp = mbsdf.inputs.get(input_name)
            if inp and inp.is_linked:
                src_socket = inp.links[0].from_socket
                mnt.links.new(src_socket, emit.inputs["Color"])
            elif inp:
                val = inp.default_value
                if isinstance(val, (float, int)):
                    emit.inputs["Color"].default_value = (val, val, val, 1.0)
                else:
                    emit.inputs["Color"].default_value = (val[0], val[1], val[2], 1.0)
            else:
                emit.inputs["Color"].default_value = (default_scalar, default_scalar, default_scalar, 1.0)
            mnt.links.new(emit.outputs["Emission"], mout.inputs["Surface"])
            created.append((mnt, emit, mout, mbsdf))
        bake_tex_node.image = target_img
        select_high_to_low()
        bpy.ops.object.bake(type="EMIT", use_selected_to_active=True)
        for mnt, emit, mout, mbsdf in created:
            mnt.nodes.remove(emit)
            mnt.links.new(mbsdf.outputs["BSDF"], mout.inputs["Surface"])

    bake_bsdf_input_to_emit("Base Color", albedo_img, 0.7)
    bake_bsdf_input_to_emit("Roughness", rough_img, 0.5)
    bake_bsdf_input_to_emit("Metallic", metal_img, 0.0)

    # Combine AO (R), Roughness (G), Metallic (B) into one single ORM image
    n_px = tex_size * tex_size
    ao_px = list(ao_img.pixels)
    rg_px = list(rough_img.pixels)
    mt_px = list(metal_img.pixels)
    orm_px = [1.0] * (n_px * 4)
    for idx in range(n_px):
        o = idx * 4
        orm_px[o] = ao_px[o]
        orm_px[o + 1] = rg_px[o]
        orm_px[o + 2] = mt_px[o]
        orm_px[o + 3] = 1.0
    orm_img = bpy.data.images.new("orm", width=tex_size, height=tex_size)
    orm_img.colorspace_settings.name = "Non-Color"
    orm_img.pixels.foreach_set(orm_px)

    albedo_path = os.path.join(out_dir, "albedo.png")
    normal_path = os.path.join(out_dir, "normal.png")
    orm_path = os.path.join(out_dir, "orm.png")
    albedo_img.filepath_raw = albedo_path; albedo_img.file_format = "PNG"; albedo_img.save()
    normal_img.filepath_raw = normal_path; normal_img.file_format = "PNG"; normal_img.save()
    orm_img.filepath_raw = orm_path; orm_img.file_format = "PNG"; orm_img.save()

    # Wire baked maps into Principled BSDF for clean glTF 2.0 export
    nt.nodes.remove(bake_tex_node)
    uv_node = nt.nodes.new("ShaderNodeTexCoord")

    alb_node = nt.nodes.new("ShaderNodeTexImage")
    alb_node.image = bpy.data.images.load(albedo_path)
    nt.links.new(uv_node.outputs["UV"], alb_node.inputs["Vector"])
    nt.links.new(alb_node.outputs["Color"], bsdf.inputs["Base Color"])

    orm_node = nt.nodes.new("ShaderNodeTexImage")
    orm_node.image = bpy.data.images.load(orm_path)
    orm_node.image.colorspace_settings.name = "Non-Color"
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(uv_node.outputs["UV"], orm_node.inputs["Vector"])
    nt.links.new(orm_node.outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])

    # Also wire Normal map
    norm_node = nt.nodes.new("ShaderNodeTexImage")
    norm_node.image = bpy.data.images.load(normal_path)
    norm_node.image.colorspace_settings.name = "Non-Color"
    norm_map = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(uv_node.outputs["UV"], norm_node.inputs["Vector"])
    nt.links.new(norm_node.outputs["Color"], norm_map.inputs["Color"])
    nt.links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

    return bake_mat


def render_thumbnail(scene, target_obj, out_path):
    corners = [target_obj.matrix_world @ Vector(c) for c in target_obj.bound_box]
    center = sum(corners, Vector((0, 0, 0))) / 8.0
    extent = max((max(v.x for v in corners) - min(v.x for v in corners)),
                 (max(v.y for v in corners) - min(v.y for v in corners)),
                 (max(v.z for v in corners) - min(v.z for v in corners)), 0.3)

    cam_data = bpy.data.cameras.new("ThumbCam")
    cam_data.lens = 45
    cam = bpy.data.objects.new("ThumbCam", cam_data)
    bpy.context.collection.objects.link(cam)
    dist = extent * 1.42
    cam.location = center + Vector((dist * 0.72, -dist * 0.85, dist * 0.38))
    direction = center - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    # 3-point studio lighting
    for lname, energy, loc in (
        ("KeyLight", 160.0 * extent * extent, center + Vector((extent * 2.2, -extent * 2.5, extent * 2.8))),
        ("FillLight", 80.0 * extent * extent, center + Vector((-extent * 2.4, -extent * 1.5, extent * 1.5))),
        ("RimLight", 110.0 * extent * extent, center + Vector((0.0, extent * 2.5, extent * 2.2))),
    ):
        ldata = bpy.data.lights.new(lname, type="POINT")
        ldata.energy = energy
        lobj = bpy.data.objects.new(lname, ldata)
        lobj.location = loc
        bpy.context.collection.objects.link(lobj)

    world = bpy.data.worlds.new("ThumbWorld")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.075, 0.09, 0.125, 1.0)
        bg.inputs["Strength"].default_value = 1.35

    scene.render.engine = "CYCLES"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = True
    scene.render.resolution_x = 256
    scene.render.resolution_y = 256
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = out_path
    bpy.ops.render.render(write_still=True)


def export_glb(obj, filepath):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_tangents=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_yup=True,
    )


def main():
    t0 = time.time()
    args = parse_args()
    os.makedirs(args.output_dir, exist_ok=True)
    clear_scene()
    scene = bpy.context.scene
    set_cycles_bake(scene, samples=16)

    if args.preset:
        high_obj = build_preset(args.preset)
    elif args.input:
        high_obj = import_external_model(args.input)
    else:
        raise RuntimeError("Provide either --input or --preset")

    dims = normalize_transform(high_obj, scale=args.scale)
    src_tris = tri_count(high_obj)

    # Create LOD0, LOD1, LOD2 from high_obj BEFORE deleting high_obj
    lod0_target = max(300, args.target_tris)
    lod1_target = max(180, int(lod0_target * 0.28))
    lod2_target = max(80, int(lod0_target * 0.09))

    lod0_obj = make_decimated_copy(high_obj, "LOD0", lod0_target)
    unwrap_uv(lod0_obj)
    baked_mat = bake_channel_images(scene, high_obj, lod0_obj, args.tex_size, args.output_dir)

    # Render crisp studio thumbnail directly from the ultra-high-poly sculpted mesh!
    high_obj.hide_render = False
    lod0_obj.hide_render = True
    preview_path = os.path.join(args.output_dir, "preview.png")
    render_thumbnail(scene, high_obj, preview_path)
    lod0_obj.hide_render = False

    # Build LOD1 and LOD2 directly from already UV-mapped lod0_obj so baked PBR maps align smoothly!
    lod1_obj = make_decimated_copy(lod0_obj, "LOD1", lod1_target)
    lod2_obj = make_decimated_copy(lod0_obj, "LOD2", lod2_target)

    lod0_tris = tri_count(lod0_obj)
    lod1_tris = tri_count(lod1_obj)
    lod2_tris = tri_count(lod2_obj)

    # Clean up high_obj before GLB export
    bpy.data.objects.remove(high_obj, do_unlink=True)

    export_glb(lod0_obj, os.path.join(args.output_dir, "lod0.glb"))
    export_glb(lod1_obj, os.path.join(args.output_dir, "lod1.glb"))
    export_glb(lod2_obj, os.path.join(args.output_dir, "lod2.glb"))

    manifest = {
        "format": "lumenasset",
        "version": 1,
        "id": args.id,
        "title": args.title or args.id,
        "category": args.category,
        "dimensions": dims,
        "sourceTris": src_tris,
        "trisLod0": lod0_tris,
        "trisLod1": lod1_tris,
        "trisLod2": lod2_tris,
        "lod1Distance": 12.0,
        "lod2Distance": 28.0,
        "maxDistance": 160.0,
        "castShadows": True,
        "lod0": "lod0.glb",
        "lod1": "lod1.glb",
        "lod2": "lod2.glb",
        "preview": "preview.png",
        "textures": {
            "albedo": "albedo.png",
            "normal": "normal.png",
            "orm": "orm.png",
        },
    }
    with open(os.path.join(args.output_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    elapsed = round(time.time() - t0, 2)
    print(f"[LumenAssetFactory] {args.id}: {src_tris} -> LOD0={lod0_tris} / LOD1={lod1_tris} / LOD2={lod2_tris} tris in {elapsed}s")


if __name__ == "__main__":
    main()
