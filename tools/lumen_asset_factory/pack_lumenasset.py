"""
Packs staged Blender Asset Factory output (`manifest.json`, `lod*.glb`, textures, `preview.png`)
into an uncompressed `.lumenasset` archive for instant zero-CPU streaming in Lumen.
"""

import argparse
import json
import os
import sys
import zipfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage-dir", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    manifest_path = os.path.join(args.stage_dir, "manifest.json")
    if not os.path.isfile(manifest_path):
        raise FileNotFoundError(f"manifest.json not found in {args.stage_dir}")

    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    required = [
        "manifest.json",
        manifest.get("lod0", "lod0.glb"),
        manifest.get("lod1", "lod1.glb"),
        manifest.get("lod2", "lod2.glb"),
        manifest.get("preview", "preview.png"),
        "albedo.png",
        "normal.png",
        "orm.png",
    ]
    with zipfile.ZipFile(args.output, "w", compression=zipfile.ZIP_STORED) as zf:
        for rel in required:
            full = os.path.join(args.stage_dir, rel)
            if os.path.isfile(full):
                zf.write(full, arcname=rel)

    size_kb = os.path.getsize(args.output) // 1024
    print(f"Packed {args.output} ({size_kb} KB) - LOD0={manifest.get('trisLod0')} tris")


if __name__ == "__main__":
    main()
