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


mixin PlanSymbolsMixin on PlanSceneMixin {
  bool isFamilyPlanObject(RenderSceneObject object) {
    if (object.kindKey != 'column' &&
        object.kindKey != 'proxy' &&
        object.kindKey != 'furniture' &&
        object.kindKey != 'fixture' &&
        object.kindKey != 'equipment' &&
        object.kindKey != 'generic') {
      return false;
    }
    final hasSvg = (object.metadata['family_plan_svg'] ??
            object.metadata['property.family_plan_svg'])
        ?.toString()
        .trim()
        .isNotEmpty ??
        false;
    if (hasSvg) return true;
    final assetId = object.metadata['family_asset_id'] ??
        object.metadata['property.family_asset_id'] ??
        object.metadata['asset_id'];
    if (assetId != null && assetId.toString().trim().isNotEmpty) return true;
    return object.kindKey == 'furniture' ||
        object.kindKey == 'fixture' ||
        object.kindKey == 'equipment';
  }

  void drawPlanFamilySymbols(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final movingId = draftObjectMove?.object.elementId;
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(40.0);
    for (final object in objects) {
      if (object.elementId == movingId) continue;
      if (selectedLevelId != null &&
          object.levelId != null &&
          object.levelId != selectedLevelId) {
        continue;
      }

      // Fast AABB screen culling
      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      final screenAabb = Rect.fromPoints(pMin, pMax);
      if (!screenAabb.overlaps(visibleBounds)) continue;

      if (isFamilyPlanObject(object)) {
        final runtimeStore = FamilyRuntimeSceneCache.forScene(scene).store;
        if (!runtimeStore.isEmpty) continue;
        _drawPlanFamilySymbol(canvas, projection, object);
      } else if (object.kindKey == 'proxy') {
        _drawPlanCadProxy(canvas, projection, object);
      }
    }
  }

  void _drawPlanCadProxy(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObject object,
  ) {
    final format = object.metadata['source_format']?.toString().toLowerCase() ?? '';
    if (format == 'image') return;

    final id = object.elementId?.toString();
    final isSelected = id != null && selectedElementIds.contains(id);
    final color = isSelected
        ? const Color(0xFF2563EB)
        : id != null && id == highlightedElementId
            ? const Color(0xFFDC2626)
            : const Color(0xFF475569);

    final positions = object.mesh.positions;
    final indices = object.mesh.indices;
    if (positions.isEmpty || indices.isEmpty) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isSelected ? 1.8 : 1.0
      ..color = color;

    for (var i = 0; i + 2 < indices.length; i += 3) {
      final i1 = indices[i];
      final i2 = indices[i + 1];
      final i3 = indices[i + 2];
      if (i1 >= positions.length || i2 >= positions.length || i3 >= positions.length) continue;

      final p1 = projection.project(positions[i1]).screen;
      final p2 = projection.project(positions[i2]).screen;
      final p3 = projection.project(positions[i3]).screen;

      final path = Path()
        ..moveTo(p1.dx, p1.dy)
        ..lineTo(p2.dx, p2.dy)
        ..lineTo(p3.dx, p3.dy)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  FamilyCategory _familyCategoryForKind(String kindKey) => switch (kindKey) {
        'furniture' => FamilyCategory.furniture,
        'fixture' || 'equipment' => FamilyCategory.casework,
        'column' => FamilyCategory.column,
        _ => FamilyCategory.genericModel,
      };

  void _drawPlanFamilySymbol(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObject object, {
    RenderScenePoint delta = const RenderScenePoint(x: 0, y: 0, z: 0),
  }) {
    final id = object.elementId?.toString();
    final color = id != null && selectedElementIds.contains(id)
        ? const Color(0xFF2563EB)
        : id != null && id == highlightedElementId
            ? const Color(0xFFDC2626)
            : const Color(0xFF475569);
    final center = object.bounds.center;

    // Fast screen-size evaluation for 2D LOD (Level of Detail)
    final pMin = projection.project(object.bounds.min).screen;
    final pMax = projection.project(object.bounds.max).screen;
    final screenSpan = math.max((pMax.dx - pMin.dx).abs(), (pMax.dy - pMin.dy).abs());
    final isCoarseLod = screenSpan < 16.0;

    var svg = object.metadata['family_plan_svg'] ??
        object.metadata['property.family_plan_svg'];
    if (svg == null || (svg is String && svg.trim().isEmpty)) {
      final name = object.metadata['name']?.toString() ??
          object.metadata['family_name']?.toString() ??
          object.kindKey;
      final width = (object.bounds.max.x - object.bounds.min.x).abs();
      final depth = (object.bounds.max.y - object.bounds.min.y).abs();
      final rawRad = double.tryParse(
          '${object.metadata['rotation_radians'] ?? object.metadata['rotationRadians'] ?? ''}');
      final rawDeg = double.tryParse(
          '${object.metadata['rotation_degrees'] ?? object.metadata['rotationDegrees'] ?? ''}');
      final rotationRadians = rawRad ??
          (rawDeg != null ? rawDeg * math.pi / 180.0 : 0.0);
      if (width > 0.05 && depth > 0.05) {
        svg = FamilyPlanSymbolGenerator.svgForDimensions(
          width: width,
          depth: depth,
          name: name,
          category: _familyCategoryForKind(object.kindKey),
          rotationRadians: rotationRadians,
          detailLevel: isCoarseLod
              ? FamilyPlanDetailLevel.coarse
              : FamilyPlanDetailLevel.fine,
        );
      }
    }

    final symbols = svg is String && svg.isNotEmpty
        ? (familyPlanSymbolCache[object] ??= FamilyPlanSymbolPath.parse(svg))
        : const <FamilyPlanSymbolPath>[];
    if (symbols.isNotEmpty) {
      final symbolList = isCoarseLod && symbols.length > 1
          ? symbols.take(1)
          : symbols;
      for (final symbol in symbolList) {
        final path = Path();
        final symbolPts = <Offset>[];
        for (final command in symbol.commands) {
          if (command.isClose) {
            path.close();
            continue;
          }
          final point = projection
              .project(
                RenderScenePoint(
                  x: center.x + command.x + delta.x,
                  y: center.y + command.y + delta.y,
                  z: object.bounds.min.z,
                ),
              )
              .screen;
          symbolPts.add(point);
          if (command.kind == 'M') {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        if (symbol.isClosed) {
          if (shadowsEnabled && displayStyle != RenderSceneDisplayStyle.wireframe) {
            final azRad = settings.sunAzimuthDegrees * math.pi / 180.0;
            final altRad = settings.sunAltitudeDegrees * math.pi / 180.0;
            final cotAlt =
                (math.cos(altRad) / math.max(math.sin(altRad), 0.15))
                    .clamp(0.25, 2.2);
            final fDist = (projection.planCamera.zoom * 0.14 * cotAlt)
                .clamp(2.0, 10.0);
            final fDelta = Offset(math.cos(azRad) * fDist, math.sin(azRad) * fDist);
            final fAlpha =
                (settings.shadowIntensity * 75).round().clamp(12, 58);
            final shadowPath = Path();
            if (symbolPts.length >= 3) {
              appendExtrudedPlanShadow(shadowPath, symbolPts, fDelta);
            } else {
              shadowPath.addPath(path, fDelta);
            }
            drawUniformPlanShadow(canvas, shadowPath, fAlpha);
          }
          final customStyle = effectiveStyleRegistry?.getEffectiveStyle(
            elementId: id,
            kindKey: object.kindKey,
          );
          if (customStyle != null && customStyle.hasPattern) {
            final anchor = projection.project(
              RenderScenePoint(
                x: center.x + delta.x,
                y: center.y + delta.y,
                z: object.bounds.min.z,
              ),
            ).screen;
            const ArchitecturalPatternRasterizer().drawStyledSurface(
              canvas: canvas,
              path: path,
              style: customStyle,
              defaultFillColor: color.withValues(alpha: 0.12),
              zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
              anchor: anchor,
            );
          } else {
            final fillColor = customStyle?.fillColor?.withValues(
                  alpha: math.min(1.0, (customStyle.opacity * 0.5) + 0.15),
                ) ??
                color.withValues(alpha: 0.12);
            canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.fill
                ..color = fillColor,
            );
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth =
                id != null && selectedElementIds.contains(id) ? 2.2 : 1.25
            ..strokeJoin = StrokeJoin.round
            ..color = color,
        );
      }
      return;
    }

    final corners = <RenderScenePoint>[
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
    ].map((point) => projection.project(point).screen).toList(growable: false);
    if (corners.length < 4) return;
    final path = Path()..moveTo(corners.first.dx, corners.first.dy);
    for (final point in corners.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..color = color,
    );
  }

}
