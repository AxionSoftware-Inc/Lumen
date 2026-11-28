/// Architectural Style Renderer Plugin for BIM-Mobile.
///
/// An ultra-lightweight, decoupled rendering pipeline for tablets that provides:
/// - Clay rendering (architectural plaster / clay studio lighting)
/// - Hidden-line drafting (crisp monochrome paper with dark CAD ink lines)
/// - Shaded with Edges (vibrant material colors with enhanced edge contours & AO)
/// - Inspector settings card and floating viewport toolbar
library architectural_style_renderer;

export 'architectural_edge_extractor.dart';
export 'architectural_drawing_renderer.dart';
export 'architectural_render_dialog.dart';
export 'architectural_render_inspector_card.dart';
export 'architectural_render_mode.dart';
export 'architectural_render_output.dart';
export 'architectural_shader_engine.dart';
export 'architectural_style_controller.dart';
export 'architectural_style_painter.dart';
export 'architectural_style_toolbar.dart';
export 'architectural_style_viewport_adapter.dart';
export 'render_image_export_service.dart';
