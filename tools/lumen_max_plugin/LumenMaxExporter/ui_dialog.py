"""Sleek dark Qt export dialog for Lumen 3ds Max Exporter (PySide6 / PySide2)."""

from __future__ import annotations

import os
from typing import Optional

try:
    from PySide6 import QtCore, QtWidgets  # type: ignore
except ImportError:
    from PySide2 import QtCore, QtWidgets  # type: ignore

from .exporter import LumenMaxExportOptions, find_adb, find_prebake_cli, run_export_headless

_DARK_STYLE = """
QDialog {
    background-color: #14161B;
    color: #ECEFF4;
    font-family: "Segoe UI", sans-serif;
    font-size: 12px;
}
QLabel {
    color: #D8DEE9;
}
QLabel#Header {
    font-size: 16px;
    font-weight: 600;
    color: #7DD3FC;
}
QLabel#SubHeader {
    font-size: 11px;
    color: #9CA3AF;
}
QComboBox, QLineEdit {
    background-color: #1E222A;
    color: #ECEFF4;
    border: 1px solid #2E3440;
    border-radius: 6px;
    padding: 5px 8px;
}
QCheckBox {
    color: #E5E7EB;
    spacing: 8px;
}
QProgressBar {
    background-color: #1E222A;
    border: 1px solid #2E3440;
    border-radius: 5px;
    height: 12px;
    text-align: center;
    color: #F8FAFC;
    font-size: 10px;
}
QProgressBar::chunk {
    background-color: #0EA5E9;
    border-radius: 4px;
}
QTextEdit {
    background-color: #0F1115;
    color: #9CA3AF;
    border: 1px solid #262B35;
    border-radius: 6px;
    font-family: Consolas, monospace;
    font-size: 10.5px;
}
QPushButton {
    background-color: #262B35;
    color: #ECEFF4;
    border: 1px solid #353B48;
    border-radius: 6px;
    padding: 6px 14px;
    font-weight: 500;
}
QPushButton:hover {
    background-color: #323846;
}
QPushButton#Primary {
    background-color: #0EA5E9;
    color: #FFFFFF;
    border: none;
    font-weight: 600;
}
QPushButton#Primary:hover {
    background-color: #38BDF8;
}
QPushButton:disabled {
    opacity: 0.5;
}
"""


def _max_parent_window() -> Optional[QtWidgets.QWidget]:
    try:
        import qtmax  # type: ignore
        return qtmax.GetQMaxMainWindow()
    except Exception:
        return None


class LumenMaxExportDialog(QtWidgets.QDialog):
    def __init__(self, parent: Optional[QtWidgets.QWidget] = None) -> None:
        super().__init__(parent)
        self.setWindowTitle("Lumen 3D — Universal Exporter (3ds Max)")
        self.setMinimumWidth(520)
        self.setStyleSheet(_DARK_STYLE)

        from pymxs import runtime as rt  # type: ignore
        self._rt = rt

        raw_name = os.path.splitext(str(rt.maxFileName or "LumenModel"))[0] or "LumenModel"
        scene_dir = str(rt.maxFilePath or os.path.join(os.path.expanduser("~"), "Downloads"))
        self._default_name = raw_name
        self._default_dir = scene_dir if os.path.isdir(scene_dir) else os.path.expanduser("~")
        self._has_cli = find_prebake_cli() is not None
        self._has_adb = find_adb() is not None

        root = QtWidgets.QVBoxLayout(self)
        root.setContentsMargins(20, 18, 20, 18)
        root.setSpacing(10)

        header = QtWidgets.QLabel("3ds Max → Lumen Photorealistic GLB / .lumenpkg")
        header.setObjectName("Header")
        root.addWidget(header)

        sub = QtWidgets.QLabel("Corona • V-Ray • Physical • Arnold • Standard • FStorm • Octane • Redshift (avtomatik PBR)")
        sub.setObjectName("SubHeader")
        root.addWidget(sub)

        # Scope & Scene Type
        grid = QtWidgets.QGridLayout()
        grid.setHorizontalSpacing(12)
        grid.setVerticalSpacing(8)

        grid.addWidget(QtWidgets.QLabel("Eksport qamrovi:"), 0, 0)
        self._scope_combo = QtWidgets.QComboBox()
        self._scope_combo.addItems(["Butun sahna (ko‘rinib turganlar)", "Faqat tanlangan obyektlar"])
        grid.addWidget(self._scope_combo, 0, 1)

        grid.addWidget(QtWidgets.QLabel("Sahna turi:"), 1, 0)
        self._type_combo = QtWidgets.QComboBox()
        self._type_combo.addItems(["Eksteryer (bino / majmua / podval bilan)", "Interyer (xonadon / ofis)"])
        grid.addWidget(self._type_combo, 1, 1)

        grid.addWidget(QtWidgets.QLabel("Maksimal tekstura o‘lchami:"), 2, 0)
        self._tex_combo = QtWidgets.QComboBox()
        self._tex_combo.addItems([
            "512 px (Ultra yengil — katta majmualar)",
            "1024 px (Tavsiya etiladi — balans)",
            "2048 px (Yuqori detalizatsiya — interyer)",
        ])
        self._tex_combo.setCurrentIndex(1)
        grid.addWidget(self._tex_combo, 2, 1)

        root.addLayout(grid)

        # Options
        self._bake_proc_cb = QtWidgets.QCheckBox("Protsedural / ColorCorrect / Composite xaritalarni bake qilish (renderMap)")
        self._bake_proc_cb.setChecked(True)
        root.addWidget(self._bake_proc_cb)

        self._bump_cb = QtWidgets.QCheckBox("Bump xaritalarni tangent-space Normal xaritalarga aylantirish")
        self._bump_cb.setChecked(True)
        root.addWidget(self._bump_cb)

        self._floors_cb = QtWidgets.QCheckBox("Qavatma-qavat (Floor_XX), podval datumi va interyer streaming guruhlash")
        self._floors_cb.setChecked(True)
        root.addWidget(self._floors_cb)

        self._skip_hidden_cb = QtWidgets.QCheckBox("Yashirin obyekt va qatlamlarni o‘tkazib yuborish")
        self._skip_hidden_cb.setChecked(True)
        root.addWidget(self._skip_hidden_cb)

        self._pkg_cb = QtWidgets.QCheckBox(
            "PC Pre-Bake (.lumenpkg — QEM + HLOD + ETC2, planshetda 1–2 s)"
            if self._has_cli
            else "PC Pre-Bake (.lumenpkg — LumenPreBakeCli.exe topilmadi, .glb saqlanadi)"
        )
        self._pkg_cb.setChecked(self._has_cli)
        self._pkg_cb.setEnabled(self._has_cli)
        root.addWidget(self._pkg_cb)

        # Progress & Log
        self._status_lbl = QtWidgets.QLabel("Tayyor.")
        self._status_lbl.setObjectName("SubHeader")
        root.addWidget(self._status_lbl)

        self._progress = QtWidgets.QProgressBar()
        self._progress.setRange(0, 100)
        self._progress.setValue(0)
        root.addWidget(self._progress)

        self._log_box = QtWidgets.QTextEdit()
        self._log_box.setReadOnly(True)
        self._log_box.setFixedHeight(105)
        root.addWidget(self._log_box)

        # Buttons
        btn_row = QtWidgets.QHBoxLayout()
        btn_row.addStretch(1)

        self._cancel_btn = QtWidgets.QPushButton("Yopish")
        self._cancel_btn.clicked.connect(self.reject)
        btn_row.addWidget(self._cancel_btn)

        self._adb_btn = QtWidgets.QPushButton("Planshetga (ADB)")
        self._adb_btn.setEnabled(self._has_adb)
        self._adb_btn.setToolTip(
            "Eksport qilib ulangan Android planshetga yuborish"
            if self._has_adb
            else "adb.exe topilmadi"
        )
        self._adb_btn.clicked.connect(lambda: self._start_export(push_adb=True))
        btn_row.addWidget(self._adb_btn)

        self._export_btn = QtWidgets.QPushButton("Eksport Qilish")
        self._export_btn.setObjectName("Primary")
        self._export_btn.clicked.connect(lambda: self._start_export(push_adb=False))
        btn_row.addWidget(self._export_btn)

        root.addLayout(btn_row)

    def _append_log(self, msg: str) -> None:
        self._log_box.append(msg)
        QtWidgets.QApplication.processEvents()

    def _on_progress(self, frac: float, text: str) -> None:
        self._progress.setValue(int(max(0.0, min(1.0, frac)) * 100))
        self._status_lbl.setText(text)
        QtWidgets.QApplication.processEvents()

    def _start_export(self, push_adb: bool) -> None:
        as_pkg = self._pkg_cb.isChecked() and self._has_cli
        ext = ".lumenpkg" if as_pkg else ".glb"
        flt = (
            "Lumen Pre-Baked Package (*.lumenpkg);;glTF Binary (*.glb)"
            if as_pkg
            else "glTF Binary (*.glb);;Lumen Pre-Baked Package (*.lumenpkg)"
        )
        default_path = os.path.join(self._default_dir, self._default_name + ext)
        path, _ = QtWidgets.QFileDialog.getSaveFileName(self, "Lumen 3D — Faylni saqlash", default_path, flt)
        if not path:
            return

        tex_size = (512, 1024, 2048)[self._tex_combo.currentIndex()]
        opts = LumenMaxExportOptions(
            output_path=path,
            export_selection_only=(self._scope_combo.currentIndex() == 1),
            export_lumen_package=as_pkg,
            is_exterior=(self._type_combo.currentIndex() == 0),
            max_texture_size=tex_size,
            bake_procedural_maps=self._bake_proc_cb.isChecked(),
            group_by_floor=self._floors_cb.isChecked(),
            skip_hidden=self._skip_hidden_cb.isChecked(),
            convert_bump_to_normal=self._bump_cb.isChecked(),
            push_to_tablet=push_adb,
        )

        self._export_btn.setEnabled(False)
        self._adb_btn.setEnabled(False)
        self._log_box.clear()

        try:
            stats = run_export_headless(opts, progress_fn=self._on_progress, log_fn=self._append_log)
            size_mb = stats.get("outputSizeBytes", 0) / (1024.0 * 1024.0)
            summary = (
                f"Fayl: {stats.get('outputPath', path)} ({size_mb:.2f} MB)\n"
                f"Obyektlar: {stats.get('objects', 0):,}  |  Uchburchaklar: {stats.get('triangles', 0):,}\n"
                f"Mesh / Instancing: {stats.get('meshes', 0):,} unique / {stats.get('instancedNodes', 0):,} instance\n"
                f"Eshik / Deraza / Vitraj: {stats.get('doorsWindows', 0):,}\n"
                f"Materiallar: {stats.get('materials', 0):,}  |  Teksturalar: {stats.get('textures', 0):,}\n"
                f"Protsedural bake: {stats.get('bakedProcedural', 0):,}  |  Bump→Normal: {stats.get('bumpMapsFlagged', 0):,}\n"
                f"Aniqlangan qavatlar: {stats.get('levelsDetected', 0)}"
            )
            if "tabletPath" in stats:
                summary += f"\nPlanshetga yuborildi: {stats['tabletPath']}"
            self._append_log("\n--- EKSPORT MUVAFFAQIYATLI TUGADI ---")
            self._append_log(summary)
            QtWidgets.QMessageBox.information(self, "Lumen 3D — Eksport Tugadi", summary)
        except Exception as exc:
            self._append_log(f"XATO: {exc}")
            self._status_lbl.setText("Xatolik yuz berdi.")
            QtWidgets.QMessageBox.critical(self, "Lumen 3D Xato", str(exc))
        finally:
            self._export_btn.setEnabled(True)
            self._adb_btn.setEnabled(self._has_adb)


def show_export_dialog() -> None:
    dlg = LumenMaxExportDialog(parent=_max_parent_window())
    dlg.setWindowModality(QtCore.Qt.ApplicationModal)
    dlg.exec() if hasattr(dlg, "exec") else dlg.exec_()
