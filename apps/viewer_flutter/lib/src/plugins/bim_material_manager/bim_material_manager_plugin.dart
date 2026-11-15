/// Standalone BIM Material Management and Library Module.
///
/// Features:
/// - Independent material definition with procedural hatching, physics, thermal conductivity, and QTO cost.
/// - Live 2D vector surface preview (`BimMaterialPreviewWidget`).
/// - Full-screen modal manager dialog (`BimMaterialManagerDialog`).
/// - JSON import/export and global registry (`BimMaterialRegistry`).
library bim_material_manager_plugin;

export 'bim_material_models.dart';
export 'bim_material_preview.dart';
export 'bim_material_registry.dart';
export 'bim_material_service.dart';
export 'bim_material_manager_dialog.dart';
