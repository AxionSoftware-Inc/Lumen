"""Fast binary mesh reader & glTF builder consuming `mesh_dump.ms` output (`LMX1`).

Computes smoothing-group-aware corner normals in pure Python (razor-sharp 90-degree walls,
smooth curved columns/furniture), splits Multi/Sub-Object faces by material ID, preserves
GPU instancing across shared `baseObject` handles, and tags nodes for Lumen streaming.
"""

from __future__ import annotations

import array
import math
import re
import struct
from typing import Dict, List, Optional, Sequence, Tuple

from .glb_writer import GlbWriter
from .level_detector import (
    classify_node_role,
    detect_levels_from_layers,
    extract_category_tag,
    infer_levels_from_scene_height,
    match_elevation_to_floor,
)
from .material_converter import UniversalMaterialConverter


def _sanitize_token(raw: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9_]+", "", raw or "").strip("_")
    return cleaned[:40] or "Model"


def _compute_corner_normals(
    pos: array.array,
    fv: array.array,
    sgs: array.array,
    face_count: int,
) -> array.array:
    """Computes area-weighted smoothing-group-aware corner normals for `face_count * 3` corners."""
    # Pass 1: compute face normals (unnormalized = area-weighted)
    fn_x = array.array("f", [0.0]) * face_count
    fn_y = array.array("f", [0.0]) * face_count
    fn_z = array.array("f", [0.0]) * face_count

    for f in range(face_count):
        f3 = f * 3
        a = fv[f3] * 3
        b = fv[f3 + 1] * 3
        c = fv[f3 + 2] * 3
        ax, ay, az = pos[a], pos[a + 1], pos[a + 2]
        ux, uy, uz = pos[b] - ax, pos[b + 1] - ay, pos[b + 2] - az
        vx, vy, vz = pos[c] - ax, pos[c + 1] - ay, pos[c + 2] - az
        fn_x[f] = uy * vz - uz * vy
        fn_y[f] = uz * vx - ux * vz
        fn_z[f] = ux * vy - uy * vx

    # Pass 2: accumulate per (vertex, smooth_group) only when smooth_group != 0
    accum: Dict[Tuple[int, int], List[float]] = {}
    for f in range(face_count):
        sg = sgs[f]
        if sg == 0:
            continue
        nx, ny, nz = fn_x[f], fn_y[f], fn_z[f]
        f3 = f * 3
        for k in range(3):
            key = (fv[f3 + k], sg)
            acc = accum.get(key)
            if acc is None:
                accum[key] = [nx, ny, nz]
            else:
                acc[0] += nx
                acc[1] += ny
                acc[2] += nz

    # Pass 3: normalize per corner
    out_n = array.array("f", [0.0]) * (face_count * 9)
    for f in range(face_count):
        sg = sgs[f]
        f3 = f * 3
        o9 = f * 9
        if sg == 0:
            nx, ny, nz = fn_x[f], fn_y[f], fn_z[f]
            ln = math.sqrt(nx * nx + ny * ny + nz * nz)
            if ln > 1e-8:
                nx /= ln
                ny /= ln
                nz /= ln
            else:
                nx, ny, nz = 0.0, 1.0, 0.0
            out_n[o9] = out_n[o9 + 3] = out_n[o9 + 6] = nx
            out_n[o9 + 1] = out_n[o9 + 4] = out_n[o9 + 7] = ny
            out_n[o9 + 2] = out_n[o9 + 5] = out_n[o9 + 8] = nz
        else:
            for k in range(3):
                acc = accum.get((fv[f3 + k], sg))
                if acc is not None:
                    nx, ny, nz = acc[0], acc[1], acc[2]
                else:
                    nx, ny, nz = fn_x[f], fn_y[f], fn_z[f]
                ln = math.sqrt(nx * nx + ny * ny + nz * nz)
                if ln > 1e-8:
                    nx /= ln
                    ny /= ln
                    nz /= ln
                else:
                    nx, ny, nz = 0.0, 1.0, 0.0
                ok = o9 + k * 3
                out_n[ok] = nx
                out_n[ok + 1] = ny
                out_n[ok + 2] = nz
    return out_n


def _read_str(buf: memoryview, off: int) -> Tuple[str, int]:
    (n,) = struct.unpack_from("<I", buf, off)
    off += 4
    s = bytes(buf[off : off + n]).decode("utf-8", errors="replace")
    return s, off + n


def build_glb_from_dump(
    rt,
    dump_path: str,
    glb: GlbWriter,
    mat_conv: UniversalMaterialConverter,
    group_by_floor: bool = True,
    progress_fn=None,
) -> dict:
    """Reads `LMX1` binary mesh dump, converts all materials & meshes, populates `glb`, returns stats."""
    with open(dump_path, "rb") as f:
        raw = f.read()
    buf = memoryview(raw)
    if len(buf) < 16:
        raise ValueError("LMX1 mesh dump bo‘sh yoki buzilgan.")
    magic, version, obj_count, _unit_scale = struct.unpack_from("<IIIf", buf, 0)
    if magic != 0x31584D4C or version != 1:
        raise ValueError(f"Noto‘g‘ri LMX1 sarlavha: {magic:#x} v{version}")

    # First pass: parse object headers & track global/layer Y bounds for smart level detection.
    parsed_objs: List[dict] = []
    off = 16
    global_min_y = float("inf")
    global_max_y = float("-inf")
    layer_y_bounds: Dict[str, List[float]] = {}
    base_local_y_bounds: Dict[int, Tuple[float, float]] = {}

    for _ in range(obj_count):
        if off + 12 > len(buf):
            break
        nh, base_h, is_inst = struct.unpack_from("<IIi", buf, off)
        off += 12
        if is_inst == -1:
            continue
        (has_mirror,) = struct.unpack_from("<i", buf, off)
        off += 4
        matrix = struct.unpack_from("<16f", buf, off)
        off += 64
        name, off = _read_str(buf, off)
        layer_name, off = _read_str(buf, off)

        entry: dict = {
            "nh": nh,
            "base_h": base_h,
            "is_inst": is_inst == 1,
            "has_mirror": has_mirror == 1,
            "matrix": matrix,
            "name": name,
            "layer": layer_name,
        }

        if not entry["is_inst"]:
            (nv,) = struct.unpack_from("<I", buf, off)
            off += 4
            if nv == 0:
                (nf,) = struct.unpack_from("<I", buf, off)
                off += 4
                (nuv,) = struct.unpack_from("<I", buf, off)
                off += 4
                continue

            pos_len = nv * 3
            pos = array.array("f")
            pos.frombytes(buf[off : off + pos_len * 4])
            off += pos_len * 4

            (nf,) = struct.unpack_from("<I", buf, off)
            off += 4
            fv_len = nf * 3
            fv = array.array("I")
            fv.frombytes(buf[off : off + fv_len * 4])
            off += fv_len * 4

            mids = array.array("I")
            mids.frombytes(buf[off : off + nf * 4])
            off += nf * 4

            sgs = array.array("I")
            sgs.frombytes(buf[off : off + nf * 4])
            off += nf * 4

            (nuv,) = struct.unpack_from("<I", buf, off)
            off += 4
            uvs = None
            tvf = None
            if nuv > 0:
                uvs = array.array("f")
                uvs.frombytes(buf[off : off + nuv * 8])
                off += nuv * 8
                tvf = array.array("I")
                tvf.frombytes(buf[off : off + fv_len * 4])
                off += fv_len * 4

            # Compute world Y bounds
            mn_y = float("inf")
            mx_y = float("-inf")
            if entry["has_mirror"]:
                for vi in range(1, pos_len, 3):
                    wy = pos[vi]
                    if wy < mn_y:
                        mn_y = wy
                    if wy > mx_y:
                        mx_y = wy
            else:
                m1, m5, m9, m13 = matrix[1], matrix[5], matrix[9], matrix[13]
                lmn = float("inf")
                lmx = float("-inf")
                for vi in range(0, pos_len, 3):
                    lx, ly, lz = pos[vi], pos[vi + 1], pos[vi + 2]
                    if ly < lmn:
                        lmn = ly
                    if ly > lmx:
                        lmx = ly
                    wy = m1 * lx + m5 * ly + m9 * lz + m13
                    if wy < mn_y:
                        mn_y = wy
                    if wy > mx_y:
                        mx_y = wy
                if base_h != 0:
                    base_local_y_bounds[base_h] = (lmn, lmx)

            entry.update(
                {
                    "nv": nv,
                    "pos": pos,
                    "nf": nf,
                    "fv": fv,
                    "mids": mids,
                    "sgs": sgs,
                    "uvs": uvs,
                    "tvf": tvf,
                    "min_y": mn_y,
                    "max_y": mx_y,
                }
            )
            global_min_y = min(global_min_y, mn_y)
            global_max_y = max(global_max_y, mx_y)
            lb = layer_y_bounds.get(layer_name)
            if lb is None:
                layer_y_bounds[layer_name] = [mn_y, mx_y]
            else:
                lb[0] = min(lb[0], mn_y)
                lb[1] = max(lb[1], mx_y)
        else:
            lbounds = base_local_y_bounds.get(base_h)
            if lbounds is not None:
                wy0 = matrix[5] * lbounds[0] + matrix[13]
                wy1 = matrix[5] * lbounds[1] + matrix[13]
                mn_y, mx_y = min(wy0, wy1), max(wy0, wy1)
            else:
                mn_y = mx_y = matrix[13]
            entry["min_y"] = mn_y
            entry["max_y"] = mx_y
            global_min_y = min(global_min_y, mn_y)
            global_max_y = max(global_max_y, mx_y)

        parsed_objs.append(entry)

    # Detect levels for Lumen `GroundLevelDetector` (automatic basement sink + ground cutout!).
    layer_tuples = {k: (v[0], v[1]) for k, v in layer_y_bounds.items()}
    levels = detect_levels_from_layers(layer_tuples) if group_by_floor else []
    if not levels and math.isfinite(global_min_y) and math.isfinite(global_max_y):
        levels = infer_levels_from_scene_height(global_min_y, global_max_y)
    if levels:
        glb.root_extras["lumenLevels"] = levels

    # Second pass: convert materials, compute corner normals, emit shared/instanced meshes & nodes.
    inst_mesh_cache: Dict[Tuple[int, int], int] = {}  # (base_h, mat_handle_key) -> mesh_idx
    total_tris = 0
    instanced_nodes = 0
    doors_windows_count = 0
    interior_nodes = 0
    total = max(1, len(parsed_objs))

    for i, entry in enumerate(parsed_objs):
        if progress_fn and (i % 15 == 0 or i == total - 1):
            progress_fn(0.25 + 0.55 * (i + 1) / total, f"Obyekt: {entry['name']} ({i + 1}/{total})")

        node_obj = None
        try:
            node_obj = rt.getAnimByHandle(entry["nh"])
        except Exception:
            node_obj = None
        node_mtl = None
        if node_obj is not None:
            try:
                node_mtl = node_obj.material
            except Exception:
                node_mtl = None

        mtl_handle_key = 0
        if node_mtl is not None:
            try:
                mtl_handle_key = int(rt.getHandleByAnim(node_mtl))
            except Exception:
                mtl_handle_key = id(node_mtl)

        # Build clean Lumen-compatible node name (protects doors/windows/glass & tags floors/interior).
        floor_num = match_elevation_to_floor(levels, float(entry["min_y"])) if levels else 1
        cat_tag = extract_category_tag(entry["name"], entry["layer"])
        role = classify_node_role(entry["name"], entry["layer"])
        safe_name = _sanitize_token(entry["name"])
        if role == "opening":
            doors_windows_count += 1
            node_name = f"F{floor_num:02d}_{cat_tag}_{safe_name}"
        elif role == "interior":
            interior_nodes += 1
            node_name = f"F{floor_num:02d}_Interior_{cat_tag}_{safe_name}"
        else:
            node_name = f"Floor_{floor_num:02d}_{cat_tag}_{safe_name}" if group_by_floor else f"{cat_tag}_{safe_name}"

        base_h = entry["base_h"]
        cache_key = (base_h, mtl_handle_key)

        if entry["is_inst"] and base_h != 0 and cache_key in inst_mesh_cache:
            glb.add_node(node_name, inst_mesh_cache[cache_key], entry["matrix"])
            instanced_nodes += 1
            continue

        # Need full geometry for this object (either non-instanced, first instance, or same baseObject with different material).
        if entry["is_inst"]:
            # Rare case: same baseObject but different material -> find original entry geometry.
            src = next((o for o in parsed_objs if o["base_h"] == base_h and not o["is_inst"]), None)
            if src is None:
                continue
            pos, fv, mids, sgs, uvs, tvf, nf = (
                src["pos"], src["fv"], src["mids"], src["sgs"], src["uvs"], src["tvf"], src["nf"],
            )
        else:
            pos, fv, mids, sgs, uvs, tvf, nf = (
                entry["pos"], entry["fv"], entry["mids"], entry["sgs"], entry["uvs"], entry["tvf"], entry["nf"],
            )

        corner_norms = _compute_corner_normals(pos, fv, sgs, nf)

        # Group face corners by resolved glTF material index (handles Multi/Sub-Object automatically!).
        prim_buckets: Dict[int, dict] = {}
        mat_id_cache: Dict[int, Tuple[int, str]] = {}
        has_uv = uvs is not None and tvf is not None

        for f in range(nf):
            mid = mids[f]
            resolved = mat_id_cache.get(mid)
            if resolved is None:
                resolved = mat_conv.resolve_material_for_face_id(node_mtl, mid)
                mat_id_cache[mid] = resolved
            g_mat_idx = resolved[0]

            b = prim_buckets.get(g_mat_idx)
            if b is None:
                b = {
                    "material": g_mat_idx,
                    "positions": array.array("f"),
                    "normals": array.array("f"),
                    "uvs": array.array("f") if has_uv else None,
                    "indices": array.array("I"),
                }
                prim_buckets[g_mat_idx] = b

            bp = b["positions"]
            bn = b["normals"]
            bu = b["uvs"]
            bi = b["indices"]
            base_v = len(bp) // 3
            f3 = f * 3
            o9 = f * 9
            for k in range(3):
                vi = fv[f3 + k] * 3
                bp.append(pos[vi])
                bp.append(pos[vi + 1])
                bp.append(pos[vi + 2])
                ok = o9 + k * 3
                bn.append(corner_norms[ok])
                bn.append(corner_norms[ok + 1])
                bn.append(corner_norms[ok + 2])
                if bu is not None:
                    tvi = tvf[f3 + k] * 2
                    bu.append(uvs[tvi])
                    bu.append(uvs[tvi + 1])
                bi.append(base_v + k)
            total_tris += 1

        mesh_idx = glb.add_mesh(node_name, list(prim_buckets.values()))
        if mesh_idx is None:
            continue

        if base_h != 0 and not entry["has_mirror"]:
            inst_mesh_cache[cache_key] = mesh_idx

        mat_out = None if entry["has_mirror"] else entry["matrix"]
        glb.add_node(node_name, mesh_idx, mat_out)

    return {
        "objects": len(parsed_objs),
        "triangles": total_tris,
        "meshes": glb.mesh_count,
        "instancedNodes": instanced_nodes,
        "doorsWindows": doors_windows_count,
        "interiorNodes": interior_nodes,
        "materials": mat_conv.converted_materials,
        "textures": mat_conv.embedded_textures,
        "bakedProcedural": mat_conv.baked_procedural,
        "bumpMapsFlagged": mat_conv.bump_maps_flagged,
        "levelsDetected": len(levels),
    }
