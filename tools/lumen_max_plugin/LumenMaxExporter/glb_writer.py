"""Compact, specification-compliant glTF 2.0 binary (.glb) writer.

Pure Python (no numpy/PIL required): uses `array` and `struct` for fast serialization,
SHA-256 texture deduplication, `KHR_texture_transform` support for UV tiling/offset,
and 4-byte aligned BIN chunks matching `GlbWriter.cs` in LumenRevitExporter.
"""

from __future__ import annotations

import array
import hashlib
import json
import struct
from typing import Dict, List, Optional, Sequence, Tuple


class GlbWriter:
    def __init__(self, generator: str = "Lumen 3ds Max Exporter 1.0") -> None:
        self._generator = generator
        self._bin = bytearray()
        self._buffer_views: List[dict] = []
        self._accessors: List[dict] = []
        self._images: List[dict] = []
        self._textures: List[dict] = []
        self._materials: List[dict] = []
        self._meshes: List[dict] = []
        self._nodes: List[dict] = []
        self._extensions_used: set[str] = set()
        self._image_by_hash: Dict[str, int] = {}
        self.root_extras: Dict[str, object] = {}
        self._bump_images: Dict[int, float] = {}

    @property
    def image_count(self) -> int:
        return len(self._images)

    @property
    def material_count(self) -> int:
        return len(self._materials)

    @property
    def mesh_count(self) -> int:
        return len(self._meshes)

    @property
    def node_count(self) -> int:
        return len(self._nodes)

    def _append_bin(self, data: bytes | bytearray | memoryview, target: Optional[int] = None) -> int:
        pad = (4 - (len(self._bin) & 3)) & 3
        if pad:
            self._bin.extend(b"\x00" * pad)
        offset = len(self._bin)
        self._bin.extend(data)
        bv: dict = {
            "buffer": 0,
            "byteOffset": offset,
            "byteLength": len(data),
        }
        if target is not None:
            bv["target"] = target
        idx = len(self._buffer_views)
        self._buffer_views.append(bv)
        return idx

    def flag_bump_image(self, tex_index: int, strength: float = 1.4) -> None:
        """Marks a glTF texture's underlying image as a grayscale height/bump map
        so `LumenPreBakeCli` converts it into an OpenGL Y-up tangent-space normal map.
        """
        if 0 <= tex_index < len(self._textures):
            img_idx = self._textures[tex_index]["source"]
            prev = self._bump_images.get(img_idx, 0.0)
            self._bump_images[img_idx] = max(prev, float(strength))

    def add_texture(self, encoded_bytes: bytes, mime_type: str, name: str = "tex") -> int:
        digest = hashlib.sha256(encoded_bytes).hexdigest() + "|" + mime_type
        if digest in self._image_by_hash:
            return self._image_by_hash[digest]
        bv = self._append_bin(encoded_bytes)
        img_idx = len(self._images)
        self._images.append(
            {
                "bufferView": bv,
                "mimeType": mime_type,
                "name": name[:64],
            }
        )
        tex_idx = len(self._textures)
        self._textures.append(
            {
                "sampler": 0,
                "source": img_idx,
            }
        )
        self._image_by_hash[digest] = tex_idx
        return tex_idx

    def _tex_info(
        self,
        tex_index: int,
        uv_transform: Optional[Tuple[float, float, float, float, float]] = None,
        normal_scale: Optional[float] = None,
    ) -> dict:
        info: dict = {"index": tex_index}
        if normal_scale is not None:
            info["scale"] = round(float(normal_scale), 4)
        if uv_transform is not None:
            ox, oy, sx, sy, rot = uv_transform
            is_identity = (
                abs(ox) < 1e-4
                and abs(oy) < 1e-4
                and abs(sx - 1.0) < 1e-4
                and abs(sy - 1.0) < 1e-4
                and abs(rot) < 1e-4
            )
            if not is_identity:
                self._extensions_used.add("KHR_texture_transform")
                tr: dict = {}
                if abs(ox) >= 1e-4 or abs(oy) >= 1e-4:
                    tr["offset"] = [round(float(ox), 5), round(float(oy), 5)]
                if abs(sx - 1.0) >= 1e-4 or abs(sy - 1.0) >= 1e-4:
                    tr["scale"] = [round(float(sx), 5), round(float(sy), 5)]
                if abs(rot) >= 1e-4:
                    tr["rotation"] = round(float(rot), 5)
                info["extensions"] = {"KHR_texture_transform": tr}
        return info

    def add_material(
        self,
        name: str,
        base_color_factor: Sequence[float] = (0.85, 0.85, 0.85, 1.0),
        metallic_factor: float = 0.0,
        roughness_factor: float = 0.78,
        base_color_tex: Optional[int] = None,
        base_color_uv: Optional[Tuple[float, float, float, float, float]] = None,
        metallic_roughness_tex: Optional[int] = None,
        metallic_roughness_uv: Optional[Tuple[float, float, float, float, float]] = None,
        normal_tex: Optional[int] = None,
        normal_uv: Optional[Tuple[float, float, float, float, float]] = None,
        normal_scale: float = 1.0,
        emissive_factor: Optional[Sequence[float]] = None,
        emissive_tex: Optional[int] = None,
        emissive_uv: Optional[Tuple[float, float, float, float, float]] = None,
        alpha_mode: str = "OPAQUE",
        alpha_cutoff: Optional[float] = None,
        double_sided: bool = False,
    ) -> int:
        pbr: dict = {
            "baseColorFactor": [round(float(c), 5) for c in base_color_factor],
            "metallicFactor": round(max(0.0, min(1.0, float(metallic_factor))), 4),
            "roughnessFactor": round(max(0.04, min(1.0, float(roughness_factor))), 4),
        }
        if base_color_tex is not None:
            pbr["baseColorTexture"] = self._tex_info(base_color_tex, base_color_uv)
        if metallic_roughness_tex is not None:
            pbr["metallicRoughnessTexture"] = self._tex_info(metallic_roughness_tex, metallic_roughness_uv)

        mat: dict = {
            "name": name[:96] or "Material",
            "pbrMetallicRoughness": pbr,
            "alphaMode": alpha_mode,
            "doubleSided": bool(double_sided),
        }
        if alpha_mode == "MASK" and alpha_cutoff is not None:
            mat["alphaCutoff"] = round(max(0.01, min(0.99, float(alpha_cutoff))), 3)
        if normal_tex is not None:
            mat["normalTexture"] = self._tex_info(normal_tex, normal_uv, normal_scale=normal_scale)
        if emissive_factor is not None:
            er, eg, eb = float(emissive_factor[0]), float(emissive_factor[1]), float(emissive_factor[2])
            if er > 0.001 or eg > 0.001 or eb > 0.001:
                mat["emissiveFactor"] = [round(er, 4), round(eg, 4), round(eb, 4)]
        if emissive_tex is not None:
            mat["emissiveTexture"] = self._tex_info(emissive_tex, emissive_uv)
            mat.setdefault("emissiveFactor", [1.0, 1.0, 1.0])

        idx = len(self._materials)
        self._materials.append(mat)
        return idx

    def add_mesh(
        self,
        name: str,
        primitives: Sequence[dict],
    ) -> Optional[int]:
        """Each primitive dict contains:
        - `material`: int material index
        - `positions`: array('f') of len 3*N
        - `normals`: optional array('f') of len 3*N
        - `uvs`: optional array('f') of len 2*N
        - `indices`: array('I') or array('H') of len 3*T
        """
        gltf_prims: List[dict] = []
        for prim in primitives:
            pos: array.array = prim["positions"]
            idx_arr: array.array = prim["indices"]
            vert_count = len(pos) // 3
            if vert_count <= 0 or len(idx_arr) < 3:
                continue

            min_x = min_y = min_z = float("inf")
            max_x = max_y = max_z = float("-inf")
            for i in range(0, vert_count * 3, 3):
                x, y, z = pos[i], pos[i + 1], pos[i + 2]
                if x < min_x:
                    min_x = x
                if y < min_y:
                    min_y = y
                if z < min_z:
                    min_z = z
                if x > max_x:
                    max_x = x
                if y > max_y:
                    max_y = y
                if z > max_z:
                    max_z = z

            pos_bv = self._append_bin(pos.tobytes(), target=34962)
            pos_acc = len(self._accessors)
            self._accessors.append(
                {
                    "bufferView": pos_bv,
                    "componentType": 5126,
                    "count": vert_count,
                    "type": "VEC3",
                    "min": [min_x, min_y, min_z],
                    "max": [max_x, max_y, max_z],
                }
            )
            attrs: dict = {"POSITION": pos_acc}

            norms: Optional[array.array] = prim.get("normals")
            if norms is not None and len(norms) == vert_count * 3:
                n_bv = self._append_bin(norms.tobytes(), target=34962)
                n_acc = len(self._accessors)
                self._accessors.append(
                    {
                        "bufferView": n_bv,
                        "componentType": 5126,
                        "count": vert_count,
                        "type": "VEC3",
                    }
                )
                attrs["NORMAL"] = n_acc

            uvs: Optional[array.array] = prim.get("uvs")
            if uvs is not None and len(uvs) == vert_count * 2:
                u_bv = self._append_bin(uvs.tobytes(), target=34962)
                u_acc = len(self._accessors)
                self._accessors.append(
                    {
                        "bufferView": u_bv,
                        "componentType": 5126,
                        "count": vert_count,
                        "type": "VEC2",
                    }
                )
                attrs["TEXCOORD_0"] = u_acc

            if vert_count <= 65535:
                i16 = idx_arr if idx_arr.typecode == "H" else array.array("H", idx_arr)
                i_bv = self._append_bin(i16.tobytes(), target=34963)
                comp_type = 5123
            else:
                i32 = idx_arr if idx_arr.typecode == "I" else array.array("I", idx_arr)
                i_bv = self._append_bin(i32.tobytes(), target=34963)
                comp_type = 5125

            i_acc = len(self._accessors)
            self._accessors.append(
                {
                    "bufferView": i_bv,
                    "componentType": comp_type,
                    "count": len(idx_arr),
                    "type": "SCALAR",
                }
            )

            gltf_prims.append(
                {
                    "attributes": attrs,
                    "indices": i_acc,
                    "material": int(prim["material"]),
                    "mode": 4,
                }
            )

        if not gltf_prims:
            return None
        mesh_idx = len(self._meshes)
        self._meshes.append({"name": name[:96], "primitives": gltf_prims})
        return mesh_idx

    def add_node(
        self,
        name: str,
        mesh_index: int,
        matrix_col_major: Optional[Sequence[float]] = None,
    ) -> int:
        node: dict = {"name": name[:120], "mesh": int(mesh_index)}
        if matrix_col_major is not None:
            node["matrix"] = [float(v) for v in matrix_col_major]
        idx = len(self._nodes)
        self._nodes.append(node)
        return idx

    def to_bytes(self) -> bytes:
        bin_pad = (4 - (len(self._bin) & 3)) & 3
        if bin_pad:
            self._bin.extend(b"\x00" * bin_pad)

        root: dict = {
            "asset": {
                "version": "2.0",
                "generator": self._generator,
            },
            "scene": 0,
            "scenes": [{"nodes": list(range(len(self._nodes)))}],
            "nodes": self._nodes,
            "meshes": self._meshes,
            "materials": self._materials,
            "accessors": self._accessors,
            "bufferViews": self._buffer_views,
            "buffers": [{"byteLength": len(self._bin)}],
        }

        if self._textures:
            root["samplers"] = [
                {
                    "magFilter": 9729,
                    "minFilter": 9987,
                    "wrapS": 10497,
                    "wrapT": 10497,
                }
            ]
            root["textures"] = self._textures
            root["images"] = self._images

        if self._extensions_used:
            root["extensionsUsed"] = sorted(self._extensions_used)

        extras = dict(self.root_extras)
        if self._bump_images:
            extras["lumenBumpImages"] = [
                {"index": int(k), "strength": round(float(v), 3)}
                for k, v in sorted(self._bump_images.items())
            ]
        if extras:
            root["extras"] = extras

        raw_json = json.dumps(root, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        json_pad = (4 - (len(raw_json) & 3)) & 3
        padded_json = raw_json + (b" " * json_pad)

        total_len = 12 + 8 + len(padded_json) + 8 + len(self._bin)
        out = bytearray(total_len)
        struct.pack_into("<III", out, 0, 0x46546C67, 2, total_len)
        struct.pack_into("<II", out, 12, len(padded_json), 0x4E4F534A)
        out[20 : 20 + len(padded_json)] = padded_json
        bin_hdr_off = 20 + len(padded_json)
        struct.pack_into("<II", out, bin_hdr_off, len(self._bin), 0x004E4942)
        out[bin_hdr_off + 8 : bin_hdr_off + 8 + len(self._bin)] = self._bin
        return bytes(out)

    def write_file(self, path: str) -> int:
        data = self.to_bytes()
        with open(path, "wb") as f:
            f.write(data)
        return len(data)
