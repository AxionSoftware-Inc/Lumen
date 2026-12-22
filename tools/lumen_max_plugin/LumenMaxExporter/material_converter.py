"""Universal 3ds Max material & texture converter for Lumen glTF 2.0 / .lumenpkg.

Supports Corona, V-Ray, Physical Material, OpenPBR, Arnold, Standard, Arch & Design,
glTF Material, FStorm, Octane, Redshift, Multi/Sub-Object, Blend/Layered, Shell,
Override/RaySwitch, 2-Sided, Select/Switch, and arbitrary unknown materials via
recursive unwrapping + fuzzy property introspection.

Zero external Python dependencies (uses 3ds Max `openBitMap`, `renderMap`, `save`).
"""

from __future__ import annotations

import hashlib
import math
import os
import re
import tempfile
from typing import Dict, List, Optional, Sequence, Tuple

from .glb_writer import GlbWriter

_TOKEN_RE = re.compile(r"[^\W\d_]+", re.UNICODE)

_GLASS_WORDS = {
    "glass", "glazing", "windowglass", "verre", "shisha", "oyna", "стекло", "vitraj", "mirror_glass",
}
_GLASS_EXCLUSIONS = {
    "fiber", "fibre", "fiberglass", "wool", "brick", "tile", "block", "concrete",
    "gfrc", "frame", "mullion", "sill", "trim", "handle", "paint", "glazed", "ceramic",
}
_BARE_METAL_WORDS = {
    "steel", "stainless", "aluminum", "aluminium", "chrome", "chromium", "brass",
    "bronze", "copper", "iron", "titanium", "zinc", "nickel", "galvanized", "metal",
    "metallic", "metall", "polat", "temir", "xrom", "сталь", "металл", "хром", "алюминий",
    "gold", "silver", "inox",
}
_DIELECTRIC_SUBSTRATES = {
    "wall", "devor", "стена", "plaster", "stucco", "gypsum", "drywall", "suvoq", "штукатурка",
    "concrete", "cement", "beton", "бетон", "цемент", "screed", "render", "mortar",
    "brick", "masonry", "block", "cmu", "gisht", "кирпич", "stone", "granite", "marble",
    "travertine", "limestone", "slate", "terrazzo", "tosh", "marmar", "камень", "мрамор", "гранит",
    "asphalt", "asfalt", "tarmac", "paving", "paver", "sidewalk", "gravel", "sand", "soil", "earth",
    "grass", "lawn", "turf", "roof", "membrane", "insulation", "wool", "carpet", "rug", "fabric",
    "cloth", "linen", "velvet", "cotton", "leather", "wood", "oak", "walnut", "pine", "timber",
    "plywood", "laminate", "veneer", "parquet", "yogoch", "дерево", "ceramic", "porcelain", "tile",
    "kafel", "keramika", "плитка", "stud", "lath", "board", "backing", "sheathing", "ceiling",
    "shift", "потолок", "plastic", "pvc", "vinyl", "rubber", "gasket", "silicone", "sealant",
    "foliage", "leaf", "leaves", "bark", "tree", "plant", "curtain", "tulle", "sheer", "parda",
}
_WOOD_WORDS = {
    "wood", "oak", "walnut", "pine", "ash", "teak", "timber", "plywood", "laminate",
    "veneer", "parquet", "hardwood", "yogoch", "дерево", "дуб", "орех", "паркет", "ламинат",
}
_GLOSSY_MINERAL_WORDS = {
    "ceramic", "porcelain", "glazed", "marble", "polished", "terrazzo", "kafel", "keramika",
}
_PAINTED_WORDS = {
    "paint", "painted", "coat", "coated", "coating", "powder", "enamel", "primer",
    "finish", "matte", "flat", "eggshell", "satin", "boyoq", "краска",
}
_CLAD_PANEL_WORDS = {
    "clad", "cladding", "panel", "panels", "parapet", "facade", "fasad", "siding",
    "fascia", "soffit", "canopy", "spandrel", "door", "eshik", "brindle", "acm",
}
_COLOR_WORDS = {
    "white", "black", "grey", "gray", "brown", "orange", "red", "blue", "green",
    "yellow", "beige", "tan", "cream", "ivory", "charcoal", "dark", "light",
}
_FOLIAGE_CUTOUT_WORDS = {
    "leaf", "leaves", "foliage", "branch", "twig", "fern", "grass", "hedge", "ivy",
    "palm", "petal", "flower", "tree", "bush", "shrub", "curtain", "tulle", "sheer", "lace",
    "mesh", "fence", "grate", "perforat", "list", "barg", "vetka", "листва", "лист", "тюль",
}


def _srgb_to_linear(c: float) -> float:
    c = max(0.0, min(1.0, float(c)))
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _clamp(v: float, lo: float, hi: float) -> float:
    return lo if v < lo else (hi if v > hi else v)


def _class_name(rt, obj) -> str:
    if obj is None:
        return ""
    try:
        return str(rt.classOf(obj))
    except Exception:
        return ""


def _safe_prop(rt, obj, name: str, default=None):
    if obj is None:
        return default
    try:
        if rt.isProperty(obj, name):
            return rt.getProperty(obj, name)
    except Exception:
        pass
    return default


def _safe_prop_any(rt, obj, names: Sequence[str], default=None):
    for n in names:
        val = _safe_prop(rt, obj, n, _MISSING)
        if val is not _MISSING:
            return val
    return default


_MISSING = object()


def _to_float(val, default: float = 0.0) -> float:
    if val is None or val is _MISSING:
        return default
    if isinstance(val, bool):
        return 1.0 if val else 0.0
    try:
        return float(val)
    except Exception:
        return default


def _to_bool(val, default: bool = False) -> bool:
    if val is None or val is _MISSING:
        return default
    if isinstance(val, bool):
        return val
    try:
        return bool(val)
    except Exception:
        return default


def _to_rgb01(val) -> Optional[Tuple[float, float, float]]:
    if val is None or val is _MISSING:
        return None
    try:
        # 3ds Max `Color` has r,g,b in [0..255]
        r = getattr(val, "r", None)
        g = getattr(val, "g", None)
        b = getattr(val, "b", None)
        if r is not None and g is not None and b is not None:
            fr, fg, fb = float(r), float(g), float(b)
            if max(fr, fg, fb) > 1.001:
                return (_clamp(fr / 255.0, 0.0, 1.0), _clamp(fg / 255.0, 0.0, 1.0), _clamp(fb / 255.0, 0.0, 1.0))
            return (_clamp(fr, 0.0, 1.0), _clamp(fg, 0.0, 1.0), _clamp(fb, 0.0, 1.0))
        # Point3 / Point4 in [0..1]
        x = getattr(val, "x", None)
        y = getattr(val, "y", None)
        z = getattr(val, "z", None)
        if x is not None and y is not None and z is not None:
            return (_clamp(float(x), 0.0, 1.0), _clamp(float(y), 0.0, 1.0), _clamp(float(z), 0.0, 1.0))
    except Exception:
        pass
    return None


def _luminance(rgb: Sequence[float]) -> float:
    return 0.2126 * float(rgb[0]) + 0.7152 * float(rgb[1]) + 0.0722 * float(rgb[2])


def _tokenize(text: str) -> set[str]:
    if not text:
        return set()
    return {m.group(0).lower() for m in _TOKEN_RE.finditer(text)}


class UniversalMaterialConverter:
    """Converts ANY 3ds Max material tree into clean glTF 2.0 PBR materials + embedded textures."""

    def __init__(
        self,
        rt,
        glb: GlbWriter,
        max_texture_size: int = 1024,
        bake_procedural_maps: bool = True,
        log_fn=None,
    ) -> None:
        self._rt = rt
        self._glb = glb
        self._max_tex = max(256, min(4096, int(max_texture_size)))
        self._bake_procedural = bool(bake_procedural_maps)
        self._log = log_fn or (lambda _msg: None)

        self._temp_dir = tempfile.mkdtemp(prefix="lumen_max_tex_")
        self._search_roots = self._build_search_roots()
        self._file_index_cache: Optional[Dict[str, str]] = None

        self._mtl_cache: Dict[int, int] = {}
        self._tex_cache: Dict[str, Tuple[int, Optional[Tuple[float, float, float, float, float]]]] = {}
        self._default_mat_idx: Optional[int] = None

        self.converted_materials = 0
        self.embedded_textures = 0
        self.baked_procedural = 0
        self.bump_maps_flagged = 0

    def cleanup(self) -> None:
        try:
            import shutil
            shutil.rmtree(self._temp_dir, ignore_errors=True)
        except Exception:
            pass

    def _build_search_roots(self) -> List[str]:
        roots: List[str] = []
        rt = self._rt
        try:
            scene_dir = str(rt.maxFilePath or "").strip()
            if scene_dir and os.path.isdir(scene_dir):
                roots.append(scene_dir)
                for sub in ("maps", "textures", "tex", "images", "assets", os.path.join("sceneassets", "images")):
                    p = os.path.join(scene_dir, sub)
                    if os.path.isdir(p):
                        roots.append(p)
        except Exception:
            pass
        try:
            count = int(rt.mapPaths.count())
            for i in range(1, count + 1):
                p = str(rt.mapPaths.get(i) or "").strip()
                if p and os.path.isdir(p):
                    roots.append(p)
        except Exception:
            pass
        dedup: List[str] = []
        seen = set()
        for r in roots:
            norm = os.path.normcase(os.path.abspath(r))
            if norm not in seen:
                seen.add(norm)
                dedup.append(r)
        return dedup

    def default_material(self) -> int:
        if self._default_mat_idx is None:
            self._default_mat_idx = self._glb.add_material(
                name="Lumen_Default_Clay",
                base_color_factor=(0.68, 0.68, 0.66, 1.0),
                metallic_factor=0.0,
                roughness_factor=0.84,
            )
        return self._default_mat_idx

    def resolve_material_for_face_id(self, node_mtl, mat_id: int) -> Tuple[int, str]:
        """Returns `(glb_material_index, material_name)` for a node's material & 1-based face matID."""
        if node_mtl is None:
            return self.default_material(), "Lumen_Default_Clay"
        cls = _class_name(self._rt, node_mtl).lower()
        if cls in ("multimaterial", "multi_sub_object"):
            sub = self._lookup_multisub(node_mtl, mat_id)
            if sub is not None:
                return self.get_or_create_material(sub)
        return self.get_or_create_material(node_mtl)

    def _lookup_multisub(self, mm, mat_id: int):
        rt = self._rt
        try:
            id_list = _safe_prop(rt, mm, "materialIDList")
            mat_list = _safe_prop(rt, mm, "materialList")
            if mat_list is not None:
                count = int(mat_list.count)
                if count <= 0:
                    return None
                if id_list is not None:
                    for i in range(1, min(count, int(id_list.count)) + 1):
                        try:
                            if int(id_list[i - 1]) == int(mat_id):
                                sub = mat_list[i - 1]
                                if sub is not None:
                                    return sub
                        except Exception:
                            pass
                # Wrap fallback matching 3ds Max standard multi/sub indexing.
                slot = ((int(mat_id) - 1) % count)
                return mat_list[slot]
        except Exception:
            pass
        return None

    def get_or_create_material(self, raw_mtl) -> Tuple[int, str]:
        if raw_mtl is None:
            return self.default_material(), "Lumen_Default_Clay"

        mtl, forced_double_sided = self._unwrap_material(raw_mtl)
        if mtl is None:
            return self.default_material(), "Lumen_Default_Clay"

        rt = self._rt
        try:
            handle = int(rt.getHandleByAnim(mtl))
        except Exception:
            handle = id(mtl)

        name = self._safe_mtl_name(mtl)
        if handle in self._mtl_cache:
            return self._mtl_cache[handle], name

        props = self._extract_pbr_properties(mtl, name)
        if forced_double_sided:
            props["double_sided"] = True

        mat_idx = self._emit_gltf_material(name, props)
        self._mtl_cache[handle] = mat_idx
        self.converted_materials += 1
        return mat_idx, name

    def _safe_mtl_name(self, mtl) -> str:
        try:
            n = str(mtl.name or "").strip()
            if n:
                return n
        except Exception:
            pass
        return _class_name(self._rt, mtl) or "Material"

    def _unwrap_material(self, mtl, depth: int = 0) -> Tuple[object, bool]:
        """Recursively unwraps container/wrapper materials (Shell, Layered, Blend, 2-Sided, Override, Switch)."""
        if mtl is None or depth > 8:
            return mtl, False
        rt = self._rt
        cls = _class_name(rt, mtl).lower()
        ds = False

        if cls in ("vray2sidedmtl", "doublesided", "corona2sidedmtl", "twosidedmaterial"):
            ds = True
            inner = _safe_prop_any(rt, mtl, ("frontMtl", "material1", "baseMtl"))
            if inner is not None:
                res, inner_ds = self._unwrap_material(inner, depth + 1)
                return res, ds or inner_ds

        if cls == "shell_material":
            # Prefer baked/render material; fall back to viewport material.
            inner = _safe_prop(rt, mtl, "bakedMaterial") or _safe_prop(rt, mtl, "originalMaterial")
            if inner is not None:
                res, inner_ds = self._unwrap_material(inner, depth + 1)
                return res, ds or inner_ds

        if cls in ("vrayoverridemtl", "coronarayswitchmtl", "vraymtlwrapper"):
            inner = _safe_prop_any(
                rt,
                mtl,
                ("baseMtl", "directOverrideMtl", "giMtl", "reflectMtl", "refractMtl"),
            )
            if inner is not None:
                res, inner_ds = self._unwrap_material(inner, depth + 1)
                return res, ds or inner_ds

        if cls in ("coronalayeredmtl", "vrayblendmtl", "blend", "compositematerial"):
            inner = _safe_prop_any(rt, mtl, ("baseMtl", "map1", "material1"))
            if inner is not None:
                res, inner_ds = self._unwrap_material(inner, depth + 1)
                return res, ds or inner_ds

        if cls in ("coronaselectmtl", "vrayswitchmtl"):
            mtls = _safe_prop_any(rt, mtl, ("mtls", "materials"))
            sel = _safe_prop_any(rt, mtl, ("selected", "switch_value", "index"))
            if mtls is not None:
                try:
                    cnt = int(mtls.count)
                    if cnt > 0:
                        idx = int(sel) if sel is not None else 0
                        # CoronaSelectMtl `selected` is 0-based or 1-based depending on version
                        pick = max(0, min(cnt - 1, idx))
                        chosen = mtls[pick] or mtls[0]
                        if chosen is not None:
                            res, inner_ds = self._unwrap_material(chosen, depth + 1)
                            return res, ds or inner_ds
                except Exception:
                    pass

        if cls in ("multimaterial", "multi_sub_object"):
            first = self._lookup_multisub(mtl, 1)
            if first is not None:
                res, inner_ds = self._unwrap_material(first, depth + 1)
                return res, ds or inner_ds

        return mtl, ds

    def _extract_pbr_properties(self, mtl, mat_name: str) -> dict:
        rt = self._rt
        cls = _class_name(rt, mtl).lower()

        p: dict = {
            "color": (0.80, 0.80, 0.78),
            "color_map": None,
            "metallic": 0.0,
            "explicit_is_metal": None,
            "metallic_map": None,
            "roughness": 0.78,
            "roughness_map": None,
            "roughness_is_gloss_map": False,
            "bump_map": None,
            "bump_amount": 1.0,
            "opacity": 1.0,
            "opacity_map": None,
            "refraction": 0.0,
            "refraction_map": None,
            "refraction_color": None,
            "emissive_color": None,
            "emissive_strength": 0.0,
            "emissive_map": None,
            "double_sided": False,
        }

        def map_if_on(map_names: Sequence[str], on_names: Sequence[str] = ()):
            for on_n in on_names:
                on_val = _safe_prop(rt, mtl, on_n, _MISSING)
                if on_val is not _MISSING and not _to_bool(on_val, True):
                    return None
            return _safe_prop_any(rt, mtl, map_names)

        # ---- 1. CORONA PHYSICAL MTL ----
        if "coronaphysical" in cls:
            c = _to_rgb01(_safe_prop(rt, mtl, "baseColor"))
            if c:
                lvl = _to_float(_safe_prop(rt, mtl, "baseLevel"), 1.0)
                p["color"] = (_clamp(c[0] * lvl, 0.0, 1.0), _clamp(c[1] * lvl, 0.0, 1.0), _clamp(c[2] * lvl, 0.0, 1.0))
            p["color_map"] = map_if_on(("baseTexmap",), ("baseTexmapOn",))

            mm = _safe_prop(rt, mtl, "metalnessMode", _MISSING)
            if mm is not _MISSING:
                is_metal = int(_to_float(mm, 0)) == 1
                p["explicit_is_metal"] = is_metal
                p["metallic"] = 1.0 if is_metal else 0.0
            p["metallic_map"] = map_if_on(("metalnessTexmap",), ("metalnessTexmapOn",))

            rm = int(_to_float(_safe_prop(rt, mtl, "roughnessMode"), 0))  # 0=Roughness, 1=Glossiness
            rv = _to_float(_safe_prop(rt, mtl, "baseRoughness"), 0.55)
            p["roughness"] = _clamp(1.0 - rv if rm == 1 else rv, 0.04, 1.0)
            p["roughness_map"] = map_if_on(("roughnessTexmap",), ("roughnessTexmapOn",))
            p["roughness_is_gloss_map"] = rm == 1

            p["bump_map"] = map_if_on(("baseBumpTexmap",), ("baseBumpTexmapOn",))
            p["bump_amount"] = abs(_to_float(_safe_prop(rt, mtl, "baseBumpMapAmount"), 1.0))

            p["opacity"] = _clamp(_to_float(_safe_prop(rt, mtl, "opacityLevel"), 1.0), 0.0, 1.0)
            oc = _to_rgb01(_safe_prop(rt, mtl, "opacityColor"))
            if oc is not None:
                p["opacity"] = min(p["opacity"], _luminance(oc))
            p["opacity_map"] = map_if_on(("opacityTexmap",), ("opacityTexmapOn",))

            ref_amt = _to_float(_safe_prop(rt, mtl, "refractionAmount"), 0.0)
            p["refraction"] = _clamp(ref_amt, 0.0, 1.0)
            p["refraction_color"] = _to_rgb01(_safe_prop(rt, mtl, "refractionColor"))
            p["refraction_map"] = map_if_on(("refractionTexmap",), ("refractionTexmapOn",))
            if _to_bool(_safe_prop(rt, mtl, "thinShell"), False):
                p["double_sided"] = True

            em_lvl = _to_float(_safe_prop(rt, mtl, "selfIllumLevel"), 0.0)
            if em_lvl > 0.01:
                p["emissive_strength"] = min(em_lvl, 4.0)
                p["emissive_color"] = _to_rgb01(_safe_prop(rt, mtl, "selfIllumColor")) or (1.0, 0.95, 0.85)
                p["emissive_map"] = map_if_on(("selfIllumTexmap",), ("selfIllumTexmapOn",))

        # ---- 2. CORONA LEGACY / CORONA MTL ----
        elif "coronalegacy" in cls or cls == "coronamtl":
            c = _to_rgb01(_safe_prop(rt, mtl, "colorDiffuse"))
            if c:
                lvl = _to_float(_safe_prop(rt, mtl, "levelDiffuse"), 1.0)
                p["color"] = (_clamp(c[0] * lvl, 0.0, 1.0), _clamp(c[1] * lvl, 0.0, 1.0), _clamp(c[2] * lvl, 0.0, 1.0))
            p["color_map"] = map_if_on(("texmapDiffuse",), ("texmapOnDiffuse",))

            refl_lvl = _to_float(_safe_prop(rt, mtl, "levelReflect"), 0.0)
            refl_ior = _to_float(_safe_prop(rt, mtl, "fresnelIor"), 1.52)
            refl_col = _to_rgb01(_safe_prop(rt, mtl, "colorReflect")) or (0.0, 0.0, 0.0)
            if refl_ior >= 5.0 and refl_lvl >= 0.45 and _luminance(refl_col) >= 0.35:
                p["explicit_is_metal"] = True
                p["metallic"] = 0.92
                if _luminance(p["color"]) < 0.06:
                    p["color"] = refl_col

            gloss = _to_float(_safe_prop(rt, mtl, "reflectGlossiness"), 0.35)
            p["roughness"] = _clamp(1.0 - gloss, 0.06, 0.98)
            p["roughness_map"] = map_if_on(("texmapReflectGlossiness",), ("texmapOnReflectGlossiness",))
            p["roughness_is_gloss_map"] = True

            p["bump_map"] = map_if_on(("texmapBump",), ("texmapOnBump",))
            p["bump_amount"] = abs(_to_float(_safe_prop(rt, mtl, "mapamountBump"), 1.0))

            p["opacity"] = _clamp(_to_float(_safe_prop(rt, mtl, "opacityLevel"), 1.0), 0.0, 1.0)
            oc = _to_rgb01(_safe_prop(rt, mtl, "colorOpacity"))
            if oc is not None:
                p["opacity"] = min(p["opacity"], _luminance(oc))
            p["opacity_map"] = map_if_on(("texmapOpacity",), ("texmapOnOpacity",))

            ref_lvl = _to_float(_safe_prop(rt, mtl, "levelRefract"), 0.0)
            p["refraction"] = _clamp(ref_lvl, 0.0, 1.0)
            p["refraction_color"] = _to_rgb01(_safe_prop(rt, mtl, "colorRefract"))
            p["refraction_map"] = map_if_on(("texmapRefract",), ("texmapOnRefract",))

            em_lvl = _to_float(_safe_prop(rt, mtl, "levelSelfIllum"), 0.0)
            if em_lvl > 0.01:
                p["emissive_strength"] = min(em_lvl, 4.0)
                p["emissive_color"] = _to_rgb01(_safe_prop(rt, mtl, "colorSelfIllum")) or (1.0, 0.95, 0.85)
                p["emissive_map"] = map_if_on(("texmapSelfIllum",), ("texmapOnSelfIllum",))

        # ---- 3. CORONA / V-RAY LIGHT MTL ----
        elif "lightmtl" in cls:
            lc = _to_rgb01(_safe_prop_any(rt, mtl, ("color", "light_color"))) or (1.0, 0.95, 0.85)
            mult = _to_float(_safe_prop_any(rt, mtl, ("intensity", "multiplier")), 1.0)
            p["color"] = lc
            p["emissive_color"] = lc
            p["emissive_strength"] = max(1.0, min(mult, 4.0))
            p["emissive_map"] = map_if_on(("texmap",), ("texmapOn", "texmap_on"))
            p["color_map"] = p["emissive_map"]
            p["opacity_map"] = map_if_on(("opacityTexmap", "opacity_texmap"), ("opacityTexmapOn", "opacity_texmap_on"))
            p["roughness"] = 0.35

        # ---- 4. V-RAY MTL ----
        elif cls in ("vraymtl", "vrayfastsss2", "vraycarpaintmtl"):
            c = _to_rgb01(_safe_prop_any(rt, mtl, ("diffuse", "sub_surface_color", "base_color")))
            if c:
                p["color"] = c
            p["color_map"] = map_if_on(("texmap_diffuse",), ("texmap_diffuse_on",))

            met = _safe_prop(rt, mtl, "metalness", _MISSING)
            if met is not _MISSING:
                p["metallic"] = _clamp(_to_float(met, 0.0), 0.0, 1.0)
                p["explicit_is_metal"] = p["metallic"] >= 0.5
            p["metallic_map"] = map_if_on(("texmap_metalness",), ("texmap_metalness_on",))

            # Check Fresnel IOR for legacy non-metalness V-Ray metals (e.g. chrome/gold/steel).
            refl_col = _to_rgb01(_safe_prop(rt, mtl, "reflection"))
            refl_ior = _to_float(_safe_prop(rt, mtl, "reflection_ior"), 1.6)
            lock_ior = _to_bool(_safe_prop(rt, mtl, "reflection_lockIOR"), True)
            if p["metallic"] < 0.15 and not lock_ior and refl_ior >= 5.0 and refl_col and _luminance(refl_col) >= 0.35:
                p["explicit_is_metal"] = True
                p["metallic"] = 0.92
                if _luminance(p["color"]) < 0.06:
                    p["color"] = refl_col

            use_rough = _to_bool(_safe_prop(rt, mtl, "useRoughness"), False)
            rg = _to_float(_safe_prop_any(rt, mtl, ("reflection_glossiness", "base_glossiness")), 0.35)
            p["roughness"] = _clamp(rg if use_rough else (1.0 - rg), 0.06, 0.98)
            p["roughness_map"] = map_if_on(("texmap_reflectionGlossiness",), ("texmap_reflectionGlossiness_on",))
            p["roughness_is_gloss_map"] = not use_rough

            p["bump_map"] = map_if_on(("texmap_bump",), ("texmap_bump_on",))
            p["bump_amount"] = abs(_to_float(_safe_prop(rt, mtl, "texmap_bump_multiplier"), 30.0)) / 30.0

            op_col = _to_rgb01(_safe_prop(rt, mtl, "opacity"))
            if op_col is not None:
                p["opacity"] = _clamp(_luminance(op_col), 0.0, 1.0)
            p["opacity_map"] = map_if_on(("texmap_opacity",), ("texmap_opacity_on",))

            ref_col = _to_rgb01(_safe_prop(rt, mtl, "refraction"))
            if ref_col is not None:
                p["refraction"] = _clamp(_luminance(ref_col), 0.0, 1.0)
                p["refraction_color"] = ref_col
            p["refraction_map"] = map_if_on(("texmap_refraction",), ("texmap_refraction_on",))

            em_col = _to_rgb01(_safe_prop(rt, mtl, "selfIllumination"))
            em_mult = _to_float(_safe_prop(rt, mtl, "selfIllumination_multiplier"), 1.0)
            if em_col is not None and _luminance(em_col) * em_mult > 0.02:
                p["emissive_color"] = em_col
                p["emissive_strength"] = min(em_mult, 4.0)
            p["emissive_map"] = map_if_on(("texmap_self_illumination",), ("texmap_self_illumination_on",))

        # ---- 5. 3DS MAX PHYSICAL MATERIAL ----
        elif cls == "physicalmaterial":
            c = _to_rgb01(_safe_prop(rt, mtl, "base_color"))
            if c:
                bw = _to_float(_safe_prop(rt, mtl, "base_weight"), 1.0)
                p["color"] = (_clamp(c[0] * bw, 0.0, 1.0), _clamp(c[1] * bw, 0.0, 1.0), _clamp(c[2] * bw, 0.0, 1.0))
            p["color_map"] = map_if_on(("base_color_map",), ("base_color_map_on",))

            met = _to_float(_safe_prop(rt, mtl, "metalness"), 0.0)
            p["metallic"] = _clamp(met, 0.0, 1.0)
            p["explicit_is_metal"] = met >= 0.5
            p["metallic_map"] = map_if_on(("metalness_map",), ("metalness_map_on",))

            r_inv = _to_bool(_safe_prop(rt, mtl, "roughness_inv"), False)
            rv = _to_float(_safe_prop(rt, mtl, "roughness"), 0.65)
            p["roughness"] = _clamp(1.0 - rv if r_inv else rv, 0.04, 1.0)
            p["roughness_map"] = map_if_on(("roughness_map",), ("roughness_map_on",))
            p["roughness_is_gloss_map"] = r_inv

            p["bump_map"] = map_if_on(("bump_map",), ("bump_map_on",))
            p["bump_amount"] = abs(_to_float(_safe_prop(rt, mtl, "bump_map_amt"), 0.3)) * 3.0

            p["opacity_map"] = map_if_on(("cutout_map",), ("cutout_map_on",))
            tr = _to_float(_safe_prop(rt, mtl, "transparency"), 0.0)
            p["refraction"] = _clamp(tr, 0.0, 1.0)
            p["refraction_color"] = _to_rgb01(_safe_prop(rt, mtl, "trans_color"))
            p["refraction_map"] = map_if_on(("transparency_map",), ("transparency_map_on",))

            em = _to_float(_safe_prop(rt, mtl, "emission"), 0.0)
            if em > 0.01:
                p["emissive_strength"] = min(em, 4.0)
                p["emissive_color"] = _to_rgb01(_safe_prop(rt, mtl, "emit_color")) or (1.0, 0.95, 0.85)
                p["emissive_map"] = map_if_on(("emit_color_map",), ("emit_color_map_on",))

        # ---- 6. OPENPBR / ARNOLD / STANDARDSURFACE ----
        elif "standardsurface" in cls or "openpbr" in cls or cls == "ai_standard_surface":
            c = _to_rgb01(_safe_prop_any(rt, mtl, ("base_color", "baseColor")))
            if c:
                p["color"] = c
            p["color_map"] = _safe_prop_any(rt, mtl, ("base_color_shader", "base_color_map", "baseColorMap"))

            met = _to_float(_safe_prop_any(rt, mtl, ("metalness", "base_metalness")), 0.0)
            p["metallic"] = _clamp(met, 0.0, 1.0)
            p["explicit_is_metal"] = met >= 0.5
            p["metallic_map"] = _safe_prop_any(rt, mtl, ("metalness_shader", "metalness_map"))

            rv = _to_float(_safe_prop_any(rt, mtl, ("specular_roughness", "roughness")), 0.6)
            p["roughness"] = _clamp(rv, 0.04, 1.0)
            p["roughness_map"] = _safe_prop_any(rt, mtl, ("specular_roughness_shader", "roughness_map"))

            p["bump_map"] = _safe_prop_any(rt, mtl, ("normal_shader", "normal", "bump_map"))
            p["refraction"] = _clamp(_to_float(_safe_prop_any(rt, mtl, ("transmission", "transmission_weight")), 0.0), 0.0, 1.0)
            op = _to_rgb01(_safe_prop(rt, mtl, "opacity"))
            if op is not None:
                p["opacity"] = _clamp(_luminance(op), 0.0, 1.0)
            p["opacity_map"] = _safe_prop_any(rt, mtl, ("opacity_shader", "opacity_map", "geometry_opacity_map"))

            em = _to_float(_safe_prop_any(rt, mtl, ("emission", "emission_luminance")), 0.0)
            if em > 0.01:
                p["emissive_strength"] = min(em, 4.0)
                p["emissive_color"] = _to_rgb01(_safe_prop(rt, mtl, "emission_color")) or (1.0, 0.95, 0.85)
                p["emissive_map"] = _safe_prop_any(rt, mtl, ("emission_color_shader", "emission_color_map"))

        # ---- 7. STANDARD MATERIAL / glTF MATERIAL / ARCH & DESIGN ----
        elif "standardmaterial" in cls or cls == "gltf_material" or "arch___design" in cls:
            c = _to_rgb01(_safe_prop_any(rt, mtl, ("diffuse", "baseColor", "diff_color")))
            if c:
                p["color"] = c
            p["color_map"] = map_if_on(
                ("diffuseMap", "baseColorMap", "diff_color_map"),
                ("diffuseMapEnable", "baseColorMapEnable", "diff_color_map_on"),
            )
            met = _safe_prop_any(rt, mtl, ("metalness", "metallic"))
            if met is not _MISSING:
                p["metallic"] = _clamp(_to_float(met, 0.0), 0.0, 1.0)
            p["metallic_map"] = map_if_on(("metalnessMap",), ("metalnessMapEnable",))

            if _safe_prop(rt, mtl, "roughness", _MISSING) is not _MISSING:
                p["roughness"] = _clamp(_to_float(_safe_prop(rt, mtl, "roughness"), 0.72), 0.04, 1.0)
                p["roughness_map"] = map_if_on(("roughnessMap",), ("roughnessMapEnable",))
            else:
                gl = _to_float(_safe_prop_any(rt, mtl, ("refl_gloss", "glossiness")), 25.0)
                if gl > 1.0:
                    gl = gl / 100.0
                p["roughness"] = _clamp(1.0 - gl * 0.75, 0.14, 0.96)

            p["bump_map"] = map_if_on(("bumpMap", "normalMap", "bump_map"), ("bumpMapEnable", "normalMapEnable", "bump_map_on"))
            op = _safe_prop(rt, mtl, "opacity", _MISSING)
            if op is not _MISSING:
                fv = _to_float(op, 100.0)
                p["opacity"] = _clamp(fv / 100.0 if fv > 1.001 else fv, 0.0, 1.0)
            p["opacity_map"] = map_if_on(("opacityMap", "cutout_map"), ("opacityMapEnable", "cutout_map_on"))
            p["refraction"] = _clamp(_to_float(_safe_prop(rt, mtl, "refr_weight"), 0.0), 0.0, 1.0)

            em_amt = _to_float(_safe_prop(rt, mtl, "selfIllumAmount"), 0.0)
            if em_amt > 1.0:
                p["emissive_strength"] = min(em_amt / 100.0, 4.0)
                p["emissive_color"] = _to_rgb01(_safe_prop(rt, mtl, "selfIllumColor")) or p["color"]
                p["emissive_map"] = map_if_on(("selfIllumMap",), ("selfIllumMapEnable",))

        # ---- 8. UNIVERSAL FUZZY INTROSPECTION (FStorm, Octane, Redshift, ANY unknown renderer!) ----
        else:
            self._extract_generic_by_introspection(mtl, p)

        # Smart safety check: if an explicit extractor found no color/map at all, run fuzzy fallback.
        if p["color_map"] is None and p["color"] == (0.80, 0.80, 0.78):
            self._extract_generic_by_introspection(mtl, p, only_missing=True)

        # Apply Lumen architectural PBR semantics (matches RevitAppearanceMaterialExtractor.cs).
        self._apply_semantic_pbr_rules(mat_name, p)
        return p

    def _extract_generic_by_introspection(self, mtl, p: dict, only_missing: bool = False) -> None:
        rt = self._rt
        try:
            prop_names = [str(n) for n in rt.getPropNames(mtl)]
        except Exception:
            return

        def is_texmap(val) -> bool:
            if val is None:
                return False
            try:
                return bool(rt.superClassOf(val) == rt.textureMap)
            except Exception:
                return False

        for pn in prop_names:
            low = pn.lower()
            if low.endswith("_on") or low.endswith("enable") or low.endswith("texmapon"):
                continue
            val = _safe_prop(rt, mtl, pn)
            if val is None:
                continue

            if is_texmap(val):
                if p["color_map"] is None and any(k in low for k in ("diffuse", "albedo", "basecolor", "base_color", "basetex")):
                    p["color_map"] = val
                elif p["bump_map"] is None and any(k in low for k in ("normal", "bump")):
                    p["bump_map"] = val
                elif p["roughness_map"] is None and any(k in low for k in ("rough", "gloss")):
                    p["roughness_map"] = val
                    p["roughness_is_gloss_map"] = "gloss" in low
                elif p["metallic_map"] is None and "metal" in low:
                    p["metallic_map"] = val
                elif p["opacity_map"] is None and any(k in low for k in ("opacity", "cutout", "alpha")):
                    p["opacity_map"] = val
                elif p["emissive_map"] is None and any(k in low for k in ("emiss", "selfillum", "self_illum")):
                    p["emissive_map"] = val
                continue

            if only_missing and p["color"] != (0.80, 0.80, 0.78):
                continue

            rgb = _to_rgb01(val)
            if rgb is not None:
                if any(k in low for k in ("diffuse", "albedo", "basecolor", "base_color")):
                    p["color"] = rgb
                elif any(k in low for k in ("refract", "transmis")) and _luminance(rgb) > 0.25:
                    p["refraction"] = max(p["refraction"], _luminance(rgb))
                    p["refraction_color"] = rgb
                elif any(k in low for k in ("emiss", "selfillum", "self_illum")) and _luminance(rgb) > 0.05:
                    p["emissive_color"] = rgb
                    p["emissive_strength"] = max(p["emissive_strength"], 1.0)
                continue

            if isinstance(val, (int, float)) and not isinstance(val, bool):
                fv = float(val)
                if "metal" in low and 0.0 <= fv <= 1.0:
                    p["metallic"] = max(p["metallic"], fv)
                elif "rough" in low and 0.0 <= fv <= 1.0:
                    p["roughness"] = _clamp(fv, 0.04, 1.0)
                elif "gloss" in low and 0.0 <= fv <= 1.0:
                    p["roughness"] = _clamp(1.0 - fv, 0.06, 0.98)
                elif any(k in low for k in ("refract", "transmis", "transparency")) and 0.0 <= fv <= 1.0:
                    p["refraction"] = max(p["refraction"], fv)

    def _apply_semantic_pbr_rules(self, mat_name: str, p: dict) -> None:
        tokens = _tokenize(mat_name)
        has_dielectric = bool(tokens & _DIELECTRIC_SUBSTRATES)
        has_paint = bool(tokens & _PAINTED_WORDS)
        has_clad = bool(tokens & _CLAD_PANEL_WORDS) or (bool(tokens & _BARE_METAL_WORDS) and bool(tokens & _COLOR_WORDS))
        is_rusted = bool(tokens & {"rust", "rusted", "weathered", "corten"})
        is_anodized_rough = "anodized" in tokens and bool(tokens & {"rough", "matte", "satin"})
        has_glass_tok = bool(tokens & _GLASS_WORDS) and not bool(tokens & _GLASS_EXCLUSIONS)
        has_metal_tok = bool(tokens & _BARE_METAL_WORDS)

        is_transparent_glass = (
            p["refraction"] >= 0.30
            or (p["opacity"] < 0.96 and p["opacity_map"] is None)
            or (has_glass_tok and not has_dielectric)
        )

        if is_transparent_glass:
            alpha = _clamp(p["opacity"] if p["opacity"] < 0.96 else (1.0 - p["refraction"] * 0.72), 0.28, 0.48)
            p["opacity"] = alpha
            p["roughness"] = min(p["roughness"], 0.14)
            p["metallic"] = 0.0
            p["double_sided"] = True
            p["alpha_mode"] = "BLEND"
            if p["refraction_color"] is not None and _luminance(p["color"]) < 0.08:
                p["color"] = p["refraction_color"]
            return

        if p["opacity_map"] is not None:
            p["alpha_mode"] = "MASK"
            p["alpha_cutoff"] = 0.45
            p["double_sided"] = True
        else:
            p["alpha_mode"] = "OPAQUE"

        if is_rusted:
            p["metallic"] = 0.15
            p["roughness"] = max(p["roughness"], 0.86)
        elif is_anodized_rough:
            p["metallic"] = 0.28
            p["roughness"] = max(p["roughness"], 0.58)
        elif has_dielectric or has_paint or has_clad or p["explicit_is_metal"] is False:
            p["metallic"] = 0.0
            if has_dielectric:
                if tokens & _GLOSSY_MINERAL_WORDS:
                    p["roughness"] = _clamp(p["roughness"], 0.22, 0.65)
                elif tokens & _WOOD_WORDS:
                    p["roughness"] = _clamp(p["roughness"], 0.44, 0.86)
                else:
                    p["roughness"] = max(p["roughness"], 0.76)
            else:
                p["roughness"] = max(p["roughness"], 0.56)
        elif p["explicit_is_metal"] is not False and p["metallic"] < 0.15 and has_metal_tok:
            p["metallic"] = 0.86
            p["roughness"] = _clamp(p["roughness"], 0.22, 0.48)
        elif p["metallic"] >= 0.45:
            p["roughness"] = _clamp(p["roughness"], 0.18, 0.52)

    def _emit_gltf_material(self, name: str, p: dict) -> int:
        # Convert base sRGB color to glTF linear.
        cr, cg, cb = p["color"]
        lr, lg, lb = _srgb_to_linear(cr), _srgb_to_linear(cg), _srgb_to_linear(cb)
        alpha = float(p["opacity"])

        bc_tex: Optional[int] = None
        bc_uv = None
        if p["color_map"] is not None:
            bc_res = self._resolve_texmap(
                p["color_map"],
                force_png=(p["alpha_mode"] != "OPAQUE"),
                tag=f"{name}_col",
                opacity_map=p["opacity_map"] if p["alpha_mode"] == "MASK" else None,
            )
            if bc_res is not None:
                bc_tex, bc_uv = bc_res
                lr = lg = lb = 1.0  # let texture albedo dominate
                self.embedded_textures += 1
        elif p["opacity_map"] is not None:
            # Cutout material with solid color + opacity map: bake solid + alpha PNG
            bc_res = self._bake_solid_with_opacity(p["color"], p["opacity_map"], tag=f"{name}_cutout")
            if bc_res is not None:
                bc_tex, bc_uv = bc_res
                lr = lg = lb = 1.0
                self.embedded_textures += 1

        normal_tex: Optional[int] = None
        normal_uv = None
        normal_scale = 1.0
        if p["bump_map"] is not None:
            b_map, is_normal_map = self._unwrap_normal_map(p["bump_map"])
            if b_map is not None:
                b_res = self._resolve_texmap(b_map, force_png=True, tag=f"{name}_nrm")
                if b_res is not None:
                    normal_tex, normal_uv = b_res
                    normal_scale = _clamp(float(p["bump_amount"]), 0.35, 1.8)
                    if not is_normal_map:
                        self._glb.flag_bump_image(normal_tex, strength=max(1.0, normal_scale * 1.4))
                        self.bump_maps_flagged += 1
                    self.embedded_textures += 1

        em_tex: Optional[int] = None
        em_uv = None
        em_factor = None
        if p["emissive_strength"] > 0.01 or p["emissive_map"] is not None:
            ec = p["emissive_color"] or (1.0, 0.95, 0.85)
            es = max(0.25, float(p["emissive_strength"] or 1.0))
            em_factor = (_srgb_to_linear(ec[0]) * es, _srgb_to_linear(ec[1]) * es, _srgb_to_linear(ec[2]) * es)
            if p["emissive_map"] is not None:
                e_res = self._resolve_texmap(p["emissive_map"], force_png=False, tag=f"{name}_em")
                if e_res is not None:
                    em_tex, em_uv = e_res
                    em_factor = (es, es, es)
                    self.embedded_textures += 1

        return self._glb.add_material(
            name=name,
            base_color_factor=(lr, lg, lb, alpha),
            metallic_factor=p["metallic"],
            roughness_factor=p["roughness"],
            base_color_tex=bc_tex,
            base_color_uv=bc_uv,
            normal_tex=normal_tex,
            normal_uv=normal_uv,
            normal_scale=normal_scale,
            emissive_factor=em_factor,
            emissive_tex=em_tex,
            emissive_uv=em_uv,
            alpha_mode=p["alpha_mode"],
            alpha_cutoff=p.get("alpha_cutoff"),
            double_sided=p["double_sided"],
        )

    def _unwrap_normal_map(self, texmap):
        """Returns `(inner_map, is_tangent_space_normal)` for CoronaNormal / VRayNormalMap / Normal_Bump / bump."""
        rt = self._rt
        cls = _class_name(rt, texmap).lower()
        if cls in ("coronanormal", "vraynormalmap", "normal_bump", "ai_normal_map"):
            nm = _safe_prop_any(rt, texmap, ("normalMap", "normal_map", "input"))
            if nm is not None:
                return nm, True
            ab = _safe_prop_any(rt, texmap, ("additionalBump", "bump_map"))
            if ab is not None:
                return ab, False
        return texmap, False

    def _extract_uv_transform(self, texmap) -> Optional[Tuple[float, float, float, float, float]]:
        """Extracts `(offset_u, offset_v, scale_u, scale_v, rotation_rad)` for KHR_texture_transform."""
        rt = self._rt
        cls = _class_name(rt, texmap).lower()
        try:
            if "coronabitmap" in cls:
                tu = _to_float(_safe_prop(rt, texmap, "tilingU"), 1.0)
                tv = _to_float(_safe_prop(rt, texmap, "tilingV"), 1.0)
                ou = _to_float(_safe_prop(rt, texmap, "offsetU"), 0.0)
                ov = _to_float(_safe_prop(rt, texmap, "offsetV"), 0.0)
                rot = math.radians(_to_float(_safe_prop(rt, texmap, "wAngle"), 0.0))
                return (ou, ov, tu, tv, rot)
            coords = _safe_prop(rt, texmap, "coords")
            if coords is not None:
                tu = _to_float(_safe_prop(rt, coords, "U_Tiling"), 1.0)
                tv = _to_float(_safe_prop(rt, coords, "V_Tiling"), 1.0)
                ou = _to_float(_safe_prop(rt, coords, "U_Offset"), 0.0)
                ov = _to_float(_safe_prop(rt, coords, "V_Offset"), 0.0)
                rot = math.radians(_to_float(_safe_prop(rt, coords, "W_Angle"), 0.0))
                return (ou, ov, tu, tv, rot)
        except Exception:
            pass
        return None

    def _unwrap_simple_map(self, texmap, depth: int = 0):
        """Follows single-child color-correct/output wrappers down to a direct bitmap when possible."""
        if texmap is None or depth > 6:
            return texmap
        rt = self._rt
        cls = _class_name(rt, texmap).lower()
        if cls in ("bitmaptexture", "coronabitmap", "vraybitmap", "vrayhdri", "ai_image"):
            return texmap
        if cls in ("coronacolorcorrect", "colorcorrection", "output", "vraycolor2bump"):
            inner = _safe_prop_any(rt, texmap, ("inputTexmap", "map", "map1"))
            if inner is not None:
                return self._unwrap_simple_map(inner, depth + 1)
        if cls in ("coronatriplanar", "vraytriplanartex"):
            inner = _safe_prop_any(rt, texmap, ("texmapX", "texture_x", "texmap"))
            if inner is not None:
                return self._unwrap_simple_map(inner, depth + 1)
        if cls in ("mix", "coronamix", "falloff", "coronaao", "vraydirt"):
            inner = _safe_prop_any(rt, texmap, ("map1", "texmapTop", "texmapUnoccluded", "occluded_map", "texmap"))
            if inner is not None:
                return self._unwrap_simple_map(inner, depth + 1)
        return texmap

    def _bitmap_file_from_map(self, texmap) -> Optional[str]:
        rt = self._rt
        cls = _class_name(rt, texmap).lower()
        raw_path = None
        if cls in ("bitmaptexture", "coronabitmap", "vraybitmap", "vrayhdri", "ai_image"):
            raw_path = _safe_prop_any(rt, texmap, ("HDRIMapName", "filename", "fileName"))
        else:
            raw_path = _safe_prop_any(rt, texmap, ("filename", "HDRIMapName"))
        if raw_path is None:
            return None
        path_str = str(raw_path).strip().strip('"')
        if not path_str:
            return None
        return self._resolve_file_path(path_str)

    def _resolve_file_path(self, raw_path: str) -> Optional[str]:
        if os.path.isfile(raw_path):
            return raw_path
        cleaned = raw_path.replace("/", os.sep).replace("\\", os.sep)
        if os.path.isfile(cleaned):
            return cleaned
        base = os.path.basename(cleaned)
        for root in self._search_roots:
            cand = os.path.join(root, base)
            if os.path.isfile(cand):
                return cand
        # One-time shallow filename index across search roots (handles nested asset folders).
        if self._file_index_cache is None:
            idx: Dict[str, str] = {}
            for root in self._search_roots:
                try:
                    for dirpath, _dirnames, filenames in os.walk(root):
                        depth = dirpath[len(root):].count(os.sep)
                        if depth > 3:
                            continue
                        for fn in filenames:
                            idx.setdefault(fn.lower(), os.path.join(dirpath, fn))
                except Exception:
                    pass
            self._file_index_cache = idx
        return self._file_index_cache.get(base.lower())

    def _resolve_texmap(
        self,
        texmap,
        force_png: bool,
        tag: str,
        opacity_map=None,
    ) -> Optional[Tuple[int, Optional[Tuple[float, float, float, float, float]]]]:
        if texmap is None:
            return None
        rt = self._rt
        try:
            th = int(rt.getHandleByAnim(texmap))
        except Exception:
            th = id(texmap)
        oh = 0
        if opacity_map is not None:
            try:
                oh = int(rt.getHandleByAnim(opacity_map))
            except Exception:
                oh = id(opacity_map)
        cache_key = f"{th}|{oh}|png={force_png}|dim={self._max_tex}"
        if cache_key in self._tex_cache:
            return self._tex_cache[cache_key]

        # If we have a separate opacity map, bake color+alpha together into one PNG.
        if opacity_map is not None:
            merged = self._bake_color_with_opacity(texmap, opacity_map, tag)
            if merged is not None:
                self._tex_cache[cache_key] = merged
                return merged

        # Try direct bitmap extraction first (lossless speed & zero artifacts).
        direct_node = self._unwrap_simple_map(texmap)
        file_path = self._bitmap_file_from_map(direct_node) if direct_node is not None else None
        uv_tr = self._extract_uv_transform(direct_node) if direct_node is not None else None

        if file_path is not None:
            encoded = self._encode_image_file(file_path, force_png=force_png)
            if encoded is not None:
                raw_bytes, mime = encoded
                tex_idx = self._glb.add_texture(raw_bytes, mime, os.path.splitext(os.path.basename(file_path))[0])
                res = (tex_idx, uv_tr)
                self._tex_cache[cache_key] = res
                return res

        # Otherwise bake procedural / CoronaColorCorrect / MultiTexture / Composite / VRayDirt via renderMap.
        if self._bake_procedural:
            baked = self._bake_texmap_via_rendermap(texmap, force_png=force_png, tag=tag)
            if baked is not None:
                raw_bytes, mime = baked
                tex_idx = self._glb.add_texture(raw_bytes, mime, tag)
                res = (tex_idx, None)
                self._tex_cache[cache_key] = res
                self.baked_procedural += 1
                return res

        return None

    def _encode_image_file(self, src_path: str, force_png: bool) -> Optional[Tuple[bytes, str]]:
        """Loads any 3ds Max supported image (JPG/PNG/TIF/TGA/PSD/EXR/HDR/BMP/WEBP),
        resizes to max_tex, and encodes as JPEG (opaque) or PNG (alpha/normal/cutout).
        """
        rt = self._rt
        ext = os.path.splitext(src_path)[1].lower()
        target_ext = ".png" if force_png else ".jpg"
        mime = "image/png" if force_png else "image/jpeg"

        # Fast-path copy if already small JPG/PNG matching requested format.
        if ext in (".jpg", ".jpeg", ".png") and os.path.isfile(src_path):
            size_ok = os.path.getsize(src_path) <= 1_200_000
            if size_ok and ((force_png and ext == ".png") or (not force_png and ext in (".jpg", ".jpeg"))):
                try:
                    with open(src_path, "rb") as f:
                        return f.read(), ("image/png" if ext == ".png" else "image/jpeg")
                except Exception:
                    pass

        safe_hash = hashlib.sha1(f"{src_path}|{self._max_tex}|{target_ext}".encode("utf-8", "ignore")).hexdigest()[:16]
        out_file = os.path.join(self._temp_dir, f"img_{safe_hash}{target_ext}")
        if not os.path.isfile(out_file):
            src_bm = None
            dst_bm = None
            try:
                src_bm = rt.openBitMap(src_path)
                if src_bm is None:
                    return None
                w = int(src_bm.width)
                h = int(src_bm.height)
                if w <= 0 or h <= 0:
                    return None
                scale = min(1.0, float(self._max_tex) / float(max(w, h)))
                nw = max(4, int(round(w * scale)))
                nh = max(4, int(round(h * scale)))
                dst_bm = rt.bitmap(nw, nh, filename=out_file)
                rt.copy(src_bm, dst_bm)
                rt.save(dst_bm)
            except Exception as exc:
                self._log(f"Tekstura o‘tkazilmadi ({os.path.basename(src_path)}): {exc}")
                return None
            finally:
                try:
                    if src_bm is not None:
                        rt.close(src_bm)
                except Exception:
                    pass
                try:
                    if dst_bm is not None:
                        rt.close(dst_bm)
                except Exception:
                    pass

        if os.path.isfile(out_file) and os.path.getsize(out_file) > 0:
            with open(out_file, "rb") as f:
                return f.read(), mime
        return None

    def _bake_texmap_via_rendermap(self, texmap, force_png: bool, tag: str) -> Optional[Tuple[bytes, str]]:
        """Bakes ANY procedural/composite/Corona/V-Ray texmap into a flat image using 3ds Max renderMap."""
        rt = self._rt
        cls = _class_name(rt, texmap).lower()
        # Skip solid-color nodes (no point baking a constant 512px texture).
        if cls in ("vraycolor", "coronacolor"):
            return None
        dim = min(self._max_tex, 512)
        ext = ".png" if force_png else ".jpg"
        mime = "image/png" if force_png else "image/jpeg"
        safe_tag = re.sub(r"[^A-Za-z0-9_]+", "_", tag)[:24]
        out_file = os.path.join(self._temp_dir, f"bake_{safe_tag}_{abs(hash(str(id(texmap)))) & 0xFFFF:04x}{ext}")
        bm = None
        try:
            bm = rt.renderMap(texmap, size=rt.Point2(dim, dim), scale=1.0, filter=True, filename=out_file)
            if bm is None:
                return None
            rt.save(bm)
        except Exception:
            return None
        finally:
            try:
                if bm is not None:
                    rt.close(bm)
            except Exception:
                pass
        if os.path.isfile(out_file) and os.path.getsize(out_file) > 0:
            with open(out_file, "rb") as f:
                return f.read(), mime
        return None

    def _bake_color_with_opacity(self, color_map, opacity_map, tag: str) -> Optional[Tuple[int, None]]:
        """Combines RGB diffuse map + grayscale opacity/cutout map into a single RGBA PNG via MaxScript."""
        rt = self._rt
        dim = min(self._max_tex, 512)
        safe_tag = re.sub(r"[^A-Za-z0-9_]+", "_", tag)[:20]
        out_file = os.path.join(self._temp_dir, f"cut_{safe_tag}_{abs(id(color_map)) & 0xFFFF:04x}.png")
        try:
            c_bm = rt.renderMap(color_map, size=rt.Point2(dim, dim), scale=1.0, filter=True)
            o_bm = rt.renderMap(opacity_map, size=rt.Point2(dim, dim), scale=1.0, filter=True)
            out_bm = rt.bitmap(dim, dim, filename=out_file)
            rt.lumen_pack_alpha_bm(c_bm, o_bm, out_bm)
            rt.save(out_bm)
            rt.close(c_bm)
            rt.close(o_bm)
            rt.close(out_bm)
            if os.path.isfile(out_file) and os.path.getsize(out_file) > 0:
                with open(out_file, "rb") as f:
                    tex_idx = self._glb.add_texture(f.read(), "image/png", f"{safe_tag}_alpha")
                return (tex_idx, None)
        except Exception:
            pass
        return None

    def _bake_solid_with_opacity(self, rgb: Tuple[float, float, float], opacity_map, tag: str) -> Optional[Tuple[int, None]]:
        rt = self._rt
        dim = min(self._max_tex, 512)
        safe_tag = re.sub(r"[^A-Za-z0-9_]+", "_", tag)[:20]
        out_file = os.path.join(self._temp_dir, f"solcut_{safe_tag}_{abs(id(opacity_map)) & 0xFFFF:04x}.png")
        try:
            c_bm = rt.bitmap(dim, dim, color=rt.color(int(rgb[0] * 255), int(rgb[1] * 255), int(rgb[2] * 255)))
            o_bm = rt.renderMap(opacity_map, size=rt.Point2(dim, dim), scale=1.0, filter=True)
            out_bm = rt.bitmap(dim, dim, filename=out_file)
            rt.lumen_pack_alpha_bm(c_bm, o_bm, out_bm)
            rt.save(out_bm)
            rt.close(c_bm)
            rt.close(o_bm)
            rt.close(out_bm)
            if os.path.isfile(out_file) and os.path.getsize(out_file) > 0:
                with open(out_file, "rb") as f:
                    tex_idx = self._glb.add_texture(f.read(), "image/png", f"{safe_tag}_solalpha")
                return (tex_idx, None)
        except Exception:
            pass
        return None
