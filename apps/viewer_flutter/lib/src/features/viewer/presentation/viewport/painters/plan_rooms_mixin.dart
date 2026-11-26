import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../app/settings/app_settings_model.dart';
import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../../core/domain/units/project_unit_settings.dart';
import '../../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../../annotations/domain/annotative_scale.dart';
import '../../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../elements/domain/types/opening_type_catalog.dart';
import '../../../../families/application/representation/family_plan_symbol.dart';
import '../../../../families/domain/document/family_document.dart';
import '../../../../families/presentation/runtime/family_runtime_scene_cache.dart';
import '../render_scene_level_overlay.dart';
import '../render_scene_native_overlay_painter.dart';
import '../render_scene_viewport_planar.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import '../room_plan_renderer.dart';
import '../underlay_image_cache.dart';
import 'plan_scene_mixin.dart';
import 'viewport_painter_models.dart';


mixin PlanRoomsMixin on PlanSceneMixin {
  Iterable<RenderSceneObject> _effectivePlanRooms(Iterable<RenderSceneObject> objects) =>
      RoomPlanRenderer.effectivePlanRooms(scene, objects);

  void drawPlanRooms(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    RoomPlanRenderer.drawPlanRooms(
      canvas: canvas,
      projection: projection,
      scene: scene,
      objects: objects,
      selectedLevelId: selectedLevelId,
      selectedElementIds: selectedElementIds,
      highlightedElementId: highlightedElementId,
    );
  }

  void drawPlanRoomTags(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    RoomPlanRenderer.drawPlanRoomTags(
      canvas: canvas,
      projection: projection,
      scene: scene,
      objects: objects,
      selectedLevelId: selectedLevelId,
      selectedElementIds: selectedElementIds,
      highlightedElementId: highlightedElementId,
      scaleDenominator: scaleDenominator,
    );
  }

  void drawPlanUnderlays(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    for (final object in objects) {
      if (object.kindKey != 'proxy') continue;
      final format = object.metadata['source_format']?.toString().toLowerCase() ?? '';
      final imagePath = object.metadata['image_path']?.toString() ?? '';
      final isImage = format == 'image' ||
          imagePath.isNotEmpty ||
          object.metadata['ifc_entity'] == 'IMAGE_MODEL';

      if (isImage && imagePath.isNotEmpty) {
        final img = UnderlayImageCache.getImage(imagePath);
        final p1 = projection.project(RenderScenePoint(x: object.bounds.min.x, y: object.bounds.max.y, z: object.bounds.min.z)).screen;
        final p2 = projection.project(RenderScenePoint(x: object.bounds.max.x, y: object.bounds.min.y, z: object.bounds.min.z)).screen;
        final rect = Rect.fromPoints(p1, p2);

        if (img != null) {
          final srcRect = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
          canvas.drawImageRect(
            img,
            srcRect,
            rect,
            Paint()..filterQuality = FilterQuality.medium,
          );
        } else {
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0x1A64748B),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color = const Color(0xFF64748B),
          );
        }

        final id = object.elementId?.toString();
        if (id != null && selectedElementIds.contains(id)) {
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0
              ..color = const Color(0xFF2563EB),
          );
        }
      }
    }
  }

}
