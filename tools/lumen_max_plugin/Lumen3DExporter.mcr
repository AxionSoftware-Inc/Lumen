macroScript LumenExportGlb
category:"Lumen 3D"
buttonText:"Lumen Export"
toolTip:"Lumen 3D — Universal Corona/V-Ray/Physical -> GLB/.lumenpkg eksport"
(
    python.Execute "import sys, os; p = r'__LUMEN_SCRIPTS_DIR__'; (p not in sys.path) and sys.path.insert(0, p); import importlib, LumenMaxExporter; importlib.reload(LumenMaxExporter); LumenMaxExporter.launch_export_dialog()"
)
