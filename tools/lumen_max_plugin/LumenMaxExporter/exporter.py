"""Main orchestration module for Lumen 3ds Max Exporter."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from dataclasses import dataclass
from typing import Callable, Optional

from .glb_writer import GlbWriter
from .material_converter import UniversalMaterialConverter
from .mesh_exporter import build_glb_from_dump

_PLUGIN_DIR = os.path.dirname(os.path.abspath(__file__))
_MESH_DUMP_MS = os.path.join(_PLUGIN_DIR, "mesh_dump.ms")

_PACK_ALPHA_MS = r"""
fn lumen_pack_alpha_bm colorBm opacityBm outBm = (
    local w = outBm.width
    local h = outBm.height
    for y = 0 to (h - 1) do (
        local cRow = getPixels colorBm [0, y] w
        local oRow = getPixels opacityBm [0, y] w
        local outRow = #()
        outRow.count = w
        for x = 1 to w do (
            local c = cRow[x]
            local o = oRow[x]
            local a = ((o.r * 0.299 + o.g * 0.587 + o.b * 0.114)) as integer
            if a < 0 do a = 0
            if a > 255 do a = 255
            outRow[x] = color c.r c.g c.b a
        )
        setPixels outBm [0, y] outRow
    )
    return true
)
"""


@dataclass
class LumenMaxExportOptions:
    output_path: str = ""
    export_selection_only: bool = False
    export_lumen_package: bool = True
    is_exterior: bool = True
    max_texture_size: int = 1024
    bake_procedural_maps: bool = True
    group_by_floor: bool = True
    skip_hidden: bool = True
    convert_bump_to_normal: bool = True
    push_to_tablet: bool = False


def find_prebake_cli() -> Optional[str]:
    candidates = [
        os.path.join(_PLUGIN_DIR, "bin", "LumenPreBakeCli.exe"),
        os.path.join(os.path.dirname(_PLUGIN_DIR), "LumenPreBakeCli", "bin", "Release", "net8.0-windows", "LumenPreBakeCli.exe"),
        os.path.join(os.path.dirname(_PLUGIN_DIR), "LumenPreBakeCli", "bin", "Debug", "net8.0-windows", "LumenPreBakeCli.exe"),
    ]
    for p in candidates:
        if os.path.isfile(p):
            return p
    return None


def find_adb() -> Optional[str]:
    on_path = shutil.which("adb")
    if on_path:
        return on_path
    local_app = os.environ.get("LOCALAPPDATA", "")
    candidates = [
        os.path.join(local_app, "Android", "Sdk", "platform-tools", "adb.exe"),
        r"C:\platform-tools\adb.exe",
    ]
    for p in candidates:
        if os.path.isfile(p):
            return p
    return None


def _get_unit_scale_to_meters(rt) -> float:
    """Returns multiplier converting 1 3ds Max system unit to 1 meter."""
    try:
        one_meter_in_sys = float(rt.units.decodeValue("1m"))
        if one_meter_in_sys > 1e-6:
            return 1.0 / one_meter_in_sys
    except Exception:
        pass
    try:
        t = str(rt.units.SystemType).lower()
        s = float(rt.units.SystemScale)
        base = {
            "millimeters": 0.001,
            "centimeters": 0.01,
            "meters": 1.0,
            "kilometers": 1000.0,
            "inches": 0.0254,
            "feet": 0.3048,
        }.get(t, 0.01)
        return base * s
    except Exception:
        return 0.01


def _collect_export_handles(rt, selection_only: bool, skip_hidden: bool) -> list[int]:
    src = list(rt.selection) if selection_only else list(rt.geometry)
    handles: list[int] = []
    for node in src:
        try:
            if not rt.isValidNode(node):
                continue
            if skip_hidden and bool(node.isHidden):
                continue
            if skip_hidden and node.layer is not None and bool(node.layer.isHidden):
                continue
            sc = str(rt.superClassOf(node))
            if sc != "GeometryClass":
                continue
            cls = str(rt.classOf(node)).lower()
            if cls in ("targetobject", "bonegeometry", "biped_object", "catsystem"):
                continue
            handles.append(int(rt.getHandleByAnim(node)))
        except Exception:
            continue
    return handles


def _run_prebake_cli(
    cli_path: str,
    raw_glb_path: str,
    output_path: str,
    options: LumenMaxExportOptions,
    log_fn: Callable[[str], None],
) -> dict:
    cmd = [
        cli_path,
        raw_glb_path,
        output_path,
        "--max-tex",
        str(options.max_texture_size),
    ]
    if not options.group_by_floor:
        cmd.append("--no-stream")
    if not options.is_exterior:
        cmd.append("--interior")

    log_fn("PC Pre-Bake ishga tushirildi (QEM + Bump→Normal + ETC2 .ltex)...")
    creationflags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        creationflags=creationflags,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"LumenPreBakeCli xatosi (code {proc.returncode}):\n{proc.stderr.strip()}")
    for line in proc.stdout.splitlines():
        if line.startswith("LUMEN_RESULT="):
            try:
                return json.loads(line[len("LUMEN_RESULT="):])
            except Exception:
                pass
        elif line.strip():
            log_fn(line.strip())
    return {"ok": True, "output": output_path}


def _push_via_adb(file_path: str, log_fn: Callable[[str], None]) -> str:
    adb = find_adb()
    if not adb:
        raise RuntimeError("adb.exe topilmadi (Android Platform Tools o‘rnatilmagan).")
    remote_dir = "/sdcard/Download/Lumen"
    creationflags = 0x08000000 if os.name == "nt" else 0
    subprocess.run([adb, "shell", "mkdir", "-p", remote_dir], check=True, capture_output=True, creationflags=creationflags)
    remote_path = f"{remote_dir}/{os.path.basename(file_path)}"
    log_fn(f"Planshetga yuborilmoqda: {remote_path}...")
    res = subprocess.run(
        [adb, "push", file_path, remote_path],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        creationflags=creationflags,
    )
    if res.returncode != 0:
        raise RuntimeError(f"ADB push xatosi: {res.stderr.strip() or res.stdout.strip()}")
    return remote_path


def run_export_headless(
    options: LumenMaxExportOptions,
    progress_fn: Optional[Callable[[float, str], None]] = None,
    log_fn: Optional[Callable[[str], None]] = None,
) -> dict:
    """Executes the full 3ds Max -> GLB / .lumenpkg export pipeline."""
    from pymxs import runtime as rt  # type: ignore

    progress = progress_fn or (lambda _p, _m: None)
    log = log_fn or (lambda _m: None)

    if not options.output_path:
        raise ValueError("Chiqish fayl manzili ko‘rsatilmagan.")

    progress(0.05, "Sahna tahlil qilinmoqda...")
    rt.fileIn(_MESH_DUMP_MS)
    rt.execute(_PACK_ALPHA_MS)

    unit_scale = _get_unit_scale_to_meters(rt)
    log(f"Sistema birligi masshtabi (1 birlik -> metr): {unit_scale:.6f}")

    handles = _collect_export_handles(rt, options.export_selection_only, options.skip_hidden)
    if not handles:
        raise RuntimeError("Eksport qilish uchun 3D geometriya obyektlari topilmadi.")
    log(f"Eksport qilinadigan obyektlar soni: {len(handles)}")

    temp_dir = tempfile.mkdtemp(prefix="lumen_max_exp_")
    dump_path = os.path.join(temp_dir, "scene.lmx1")
    raw_glb_path = os.path.join(temp_dir, "raw_scene.glb")

    glb = GlbWriter()
    mat_conv = UniversalMaterialConverter(
        rt=rt,
        glb=glb,
        max_texture_size=options.max_texture_size,
        bake_procedural_maps=options.bake_procedural_maps,
        log_fn=log,
    )

    try:
        progress(0.12, f"Geometriya yig‘ilmoqda ({len(handles)} ta obyekt)...")
        mxs_handles = rt.Array(*handles)
        ok = bool(rt.lumen_dump_nodes(dump_path, mxs_handles, float(unit_scale)))
        if not ok or not os.path.isfile(dump_path):
            raise RuntimeError("MaxScript mesh dump (LMX1) yaratib bo‘lmadi.")

        stats = build_glb_from_dump(
            rt=rt,
            dump_path=dump_path,
            glb=glb,
            mat_conv=mat_conv,
            group_by_floor=options.group_by_floor,
            progress_fn=progress,
        )

        # Clear bump flags if user disabled automatic bump->normal conversion.
        if not options.convert_bump_to_normal:
            glb._bump_images.clear()  # noqa: SLF001

        progress(0.84, "GLB fayl yozilmoqda...")
        target_path = options.output_path
        want_pkg = options.export_lumen_package or target_path.lower().endswith(".lumenpkg")
        if want_pkg and not target_path.lower().endswith(".lumenpkg"):
            target_path = os.path.splitext(target_path)[0] + ".lumenpkg"

        cli = find_prebake_cli()
        if cli is not None and (want_pkg or (options.convert_bump_to_normal and stats["bumpMapsFlagged"] > 0)):
            glb.write_file(raw_glb_path)
            progress(0.90, "PC Pre-Bake (.lumenpkg / ETC2 / Normal) bajarilmoqda...")
            prebake = _run_prebake_cli(cli, raw_glb_path, target_path, options, log)
            stats["preBake"] = prebake
            stats["outputPath"] = prebake.get("output", target_path)
        else:
            if want_pkg and cli is None:
                log("Ogohlantirish: LumenPreBakeCli.exe topilmadi, to‘g‘ridan-to‘g‘ri .glb sifatida saqlandi.")
                target_path = os.path.splitext(target_path)[0] + ".glb"
            os.makedirs(os.path.dirname(os.path.abspath(target_path)), exist_ok=True)
            glb.write_file(target_path)
            stats["outputPath"] = target_path

        stats["outputSizeBytes"] = os.path.getsize(stats["outputPath"])

        if options.push_to_tablet:
            progress(0.96, "Planshetga yuborilmoqda (ADB)...")
            stats["tabletPath"] = _push_via_adb(stats["outputPath"], log)

        progress(1.0, "Tayyor!")
        return stats
    finally:
        mat_conv.cleanup()
        shutil.rmtree(temp_dir, ignore_errors=True)


def launch_export_dialog() -> None:
    """Opens the sleek Lumen 3D Qt dialog inside 3ds Max."""
    from .ui_dialog import show_export_dialog

    show_export_dialog()
