"""Generates the bundled 6-asset ultra-lightweight Lumen Starter Library in apps/viewer_flutter/assets/library/."""

import json
import os
import shutil
import subprocess
import tempfile

ROOT = r"F:\Lumen"
FACTORY = os.path.join(ROOT, "tools", "lumen_asset_factory")
OUT_LIB = os.path.join(ROOT, "apps", "viewer_flutter", "assets", "library")
PREVIEWS_DIR = os.path.join(OUT_LIB, "previews")
BLENDER = r"C:\Program Files\Blender Foundation\Blender 5.3\blender.exe"

ASSETS = [
    ("nordic_sofa", "Skandinaviya divani", "sofas", 3200),
    ("accent_chair", "Zamonaviy kreslo", "chairs", 2400),
    ("dining_table", "Travertin stol", "tables", 2400),
    ("arc_floor_lamp", "Torli pol chirog‘i", "lighting", 1800),
    ("ficus_planter", "Interyer gultuvagi", "decor", 2600),
    ("park_bench", "Bog‘ skameykasi", "exterior", 2200),
]


def main():
    os.makedirs(OUT_LIB, exist_ok=True)
    os.makedirs(PREVIEWS_DIR, exist_ok=True)
    catalog = []

    with tempfile.TemporaryDirectory(prefix="lumen_starter_") as tmp_root:
        for asset_id, title, category, tris in ASSETS:
            stage = os.path.join(tmp_root, asset_id)
            cmd = [
                BLENDER, "--background", "--python",
                os.path.join(FACTORY, "blender_bake_asset.py"), "--",
                "--preset", asset_id,
                "--output-dir", stage,
                "--id", asset_id,
                "--title", title,
                "--category", category,
                "--target-tris", str(tris),
                "--tex-size", "512",
            ]
            subprocess.check_call(cmd)

            pkg_path = os.path.join(OUT_LIB, f"{asset_id}.lumenasset")
            subprocess.check_call([
                "python", os.path.join(FACTORY, "pack_lumenasset.py"),
                "--stage-dir", stage,
                "--output", pkg_path,
            ])

            preview_src = os.path.join(stage, "preview.png")
            preview_dst = os.path.join(PREVIEWS_DIR, f"{asset_id}.png")
            shutil.copyfile(preview_src, preview_dst)

            with open(os.path.join(stage, "manifest.json"), "r", encoding="utf-8") as mf:
                m = json.load(mf)
            catalog.append({
                "id": asset_id,
                "title": title,
                "category": category,
                "assetPath": f"assets/library/{asset_id}.lumenasset",
                "previewPath": f"assets/library/previews/{asset_id}.png",
                "dimensions": m["dimensions"],
                "sourceTris": m["sourceTris"],
                "trisLod0": m["trisLod0"],
                "trisLod1": m["trisLod1"],
                "trisLod2": m["trisLod2"],
                "sizeKb": max(1, os.path.getsize(pkg_path) // 1024),
            })

    with open(os.path.join(OUT_LIB, "catalog.json"), "w", encoding="utf-8") as cf:
        json.dump({"assets": catalog}, cf, ensure_ascii=False, indent=2)
    print(f"Generated starter catalog with {len(catalog)} assets in {OUT_LIB}")


if __name__ == "__main__":
    main()
