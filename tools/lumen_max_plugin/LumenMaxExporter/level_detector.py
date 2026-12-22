"""Smart architectural level & basement detector for 3ds Max scenes.

Produces `extras.lumenLevels` entries compatible with Lumen Tablet's `GroundLevelDetector`
and `VisualizationBuildingExplorer` (Revit/Unreal/3ds Max unified level schema).
"""

from __future__ import annotations

import re
from typing import Dict, List, Optional, Sequence, Tuple

_FLOOR_PATTERNS = [
    (re.compile(r"(?i)(?:basement|podval|подвал|yerto|b\s*[-]?\s*(\d+))"), -1),
    (re.compile(r"(?i)(?:ground\s*floor|ground|gf|level\s*0|lvl\s*0|l\s*0|0\s*[-_]?\s*qavat|0\s*этаж)"), 0),
    (re.compile(r"(?i)(?:floor|level|lvl|storey|story|qavat|etaj|этаж|l|f)\s*[-_.]?\s*(\d{1,2})\b"), 1),
    (re.compile(r"(?i)^(\d{1,2})\s*[-_]?\s*(?:qavat|etaj|этаж|fl)\b"), 1),
]

_BASEMENT_KEYWORDS = (
    "basement", "podval", "подвал", "yerto", "parking", "паркинг", "garage", "b1", "b2", "ug", "foundation", "poydevor",
)

_DOOR_WINDOW_TOKENS = (
    "door", "eshik", "dver", "porta", "window", "oyna", "deraza", "okno", "rom",
    "curtain", "mullion", "transom", "glass", "glaz", "shisha", "vitraj", "storefront",
    "railing", "balust", "frame", "sash", "louver", "shutter", "skylight", "handrail",
    "окно", "дверь", "витраж",
)

_INTERIOR_TOKENS = (
    "chair", "sofa", "couch", "table", "desk", "bed", "cabinet", "wardrobe", "shelf",
    "book", "lamp", "chandelier", "sconce", "pendant", "light_fixture", "lighting",
    "toilet", "wc", "sink", "basin", "bath", "shower", "kitchen", "fridge", "oven",
    "tv", "monitor", "rug", "carpet", "pillow", "cushion", "plant", "vase", "decor",
    "furnit", "equipment", "mebel", "stul", "divan", "stol", "shkaf", "krovat", "kreslo",
    "tumba", "appliance", "casework",
)


def classify_node_role(node_name: str, layer_name: str, mat_names: str = "") -> str:
    """Returns one of: 'opening', 'interior', 'shell'."""
    combined = f"{node_name} {layer_name} {mat_names}".lower()
    # Always protect doors, windows, glass, curtains, railings BEFORE checking interior keywords.
    for kw in _DOOR_WINDOW_TOKENS:
        if kw in combined:
            return "opening"
    if "_int_" in combined or "interior_" in combined or "_interior" in combined:
        return "interior"
    for kw in _INTERIOR_TOKENS:
        if kw in combined:
            return "interior"
    return "shell"


def extract_category_tag(node_name: str, layer_name: str) -> str:
    combined = f"{node_name} {layer_name}".lower()
    if any(k in combined for k in ("door", "eshik", "dver", "дверь")):
        return "Doors"
    if any(k in combined for k in ("window", "oyna", "deraza", "okno", "rom", "окно")):
        return "Windows"
    if any(k in combined for k in ("curtain", "vitraj", "витраж", "mullion")):
        return "CurtainGlass"
    if any(k in combined for k in ("railing", "balust", "handrail")):
        return "Railings"
    if any(k in combined for k in ("wall", "devor", "стена", "facade", "fasad")):
        return "Walls"
    if any(k in combined for k in ("floor", "slab", "plita", "перекрытие")):
        return "Floors"
    if any(k in combined for k in ("roof", "tom", "кровля")):
        return "Roofs"
    if any(k in combined for k in ("stair", "zina", "лестница")):
        return "Stairs"
    if any(k in combined for k in ("column", "kolon", "колонна")):
        return "Columns"
    if any(k in combined for k in ("site", "terrain", "ground", "road", "paving")):
        return "Site"
    if any(k in combined for k in _INTERIOR_TOKENS):
        return "Furniture"
    return "Model"


def detect_levels_from_layers(
    layer_y_bounds: Dict[str, Tuple[float, float]],
) -> List[dict]:
    """Detects ordered architectural levels from 3ds Max layer names + world Y bounds."""
    found: List[Tuple[float, str]] = []
    for layer_name, (min_y, _max_y) in layer_y_bounds.items():
        if not layer_name or layer_name == "0":
            continue
        low = layer_name.strip().lower()
        is_level = any(
            pat.search(low) for pat, _ in _FLOOR_PATTERNS
        ) or any(kw in low for kw in _BASEMENT_KEYWORDS)
        if is_level:
            found.append((float(min_y), layer_name.strip()))

    if not found:
        return []

    found.sort(key=lambda x: x[0])
    # Cluster layers whose bottom elevations sit within 2.0m of each other.
    clusters: List[List[Tuple[float, str]]] = []
    for elev, name in found:
        if not clusters or (elev - clusters[-1][0][0]) >= 2.0:
            clusters.append([(elev, name)])
        else:
            clusters[-1].append((elev, name))

    levels: List[dict] = []
    for i, grp in enumerate(clusters):
        elev = round(grp[0][0], 4)
        rep = min(grp, key=lambda item: len(item[1]))[1]
        levels.append(
            {
                "index": i + 1,
                "tag": f"Floor_{i + 1:02d}",
                "name": rep,
                "elevation": elev,
            }
        )
    return levels


def match_elevation_to_floor(levels: Sequence[dict], y_value: float) -> int:
    """Returns 1-based floor index matching `y_value` against detected levels."""
    if not levels:
        return 1
    best_idx = int(levels[0]["index"])
    for lv in levels:
        if y_value + 0.5 >= float(lv["elevation"]):
            best_idx = int(lv["index"])
    return best_idx


def infer_levels_from_scene_height(min_y: float, max_y: float) -> List[dict]:
    """If the scene has no level-named layers but clearly spans below zero (basement),
    emit clean datum levels so Lumen Tablet automatically anchors Y=0 as Ground Floor.
    """
    if min_y < -0.60 and max_y > 1.80:
        return [
            {
                "index": 1,
                "tag": "Floor_01",
                "name": "Basement",
                "elevation": round(float(min_y), 4),
            },
            {
                "index": 2,
                "tag": "Floor_02",
                "name": "Ground Floor",
                "elevation": 0.0,
            },
        ]
    return []
