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


mixin PlanSurfacesMixin on PlanSceneMixin {
  List<RenderScenePoint> _surfaceFootprint(RenderSceneObject object) {
    final cached = floorFootprintCache[object];
    if (cached != null) return cached;

    final raw = object.metadata['footprint_points'];
    if (raw is List) {
      final points = raw
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (points.length >= 3) {
        floorFootprintCache[object] = points;
        return points;
      }
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final points = raw
          .split(';')
          .map((token) {
            final coordinates = token.split(',');
            if (coordinates.length != 2) return null;
            final x = double.tryParse(coordinates[0].trim());
            final y = double.tryParse(coordinates[1].trim());
            if (x == null || y == null || !x.isFinite || !y.isFinite) {
              return null;
            }
            return RenderScenePoint(x: x, y: y, z: 0.0);
          })
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (points.length >= 3) {
        floorFootprintCache[object] = points;
        return points;
      }
    }
    final fallback = <RenderScenePoint>[
      RenderScenePoint(x: object.bounds.min.x, y: object.bounds.min.y, z: 0.0),
      RenderScenePoint(x: object.bounds.max.x, y: object.bounds.min.y, z: 0.0),
      RenderScenePoint(x: object.bounds.max.x, y: object.bounds.max.y, z: 0.0),
      RenderScenePoint(x: object.bounds.min.x, y: object.bounds.max.y, z: 0.0),
    ];
    floorFootprintCache[object] = fallback;
    return fallback;
  }

  Path projectedSurfacePath(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    final points = _surfaceFootprint(object);
    final path = Path();
    if (points.isEmpty) return path;
    path.moveTo(projection.project(points.first).screen.dx,
        projection.project(points.first).screen.dy);
    for (final point in points.skip(1)) {
      final screen = projection.project(point).screen;
      path.lineTo(screen.dx, screen.dy);
    }
    path.close();
    return path;
  }

  void drawPlanSurfaceOutlines(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = Offset.zero & projection.canvasSize;
    for (final object in objects) {
      if (object.kindKey != 'floor' &&
          object.kindKey != 'slab' &&
          object.kindKey != 'ceiling' &&
          object.kindKey != 'roof') {
        continue;
      }
      if (selectedLevelId != null &&
          object.levelId != null &&
          object.levelId != selectedLevelId) {
        continue;
      }
      final footprintPath = projectedSurfacePath(object, projection);
      final rect = footprintPath.getBounds();
      if (rect.width <= 1.0 || rect.height <= 1.0) continue;
      if (!rect.overlaps(visibleBounds)) continue;

      if (object.kindKey == 'ceiling') {
        if (displayStyle != RenderSceneDisplayStyle.wireframe) {
          canvas.drawPath(
            footprintPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0xFF94A3B8).withValues(alpha: 0.08),
          );
        }
        canvas.drawPath(
          footprintPath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.15
            ..color = const Color(0xFF64748B).withValues(alpha: 0.72),
        );
      } else if (object.kindKey == 'roof') {
        if (displayStyle != RenderSceneDisplayStyle.wireframe) {
          canvas.drawPath(
            footprintPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0xFFD97706).withValues(alpha: 0.07),
          );
        }
        canvas.drawPath(
          footprintPath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = const Color(0xFF92400E).withValues(alpha: 0.78),
        );
      } else {
        // Floor / slab crisp boundary outline (especially visible in wireframe).
        canvas.drawPath(
          footprintPath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0
            ..color = const Color(0xFF475569).withValues(alpha: 0.55),
        );
      }
    }
  }

  void drawFloorSurfacePatterns(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    if (displayStyle == RenderSceneDisplayStyle.wireframe) return;
    final visibleBounds = Offset.zero & projection.canvasSize;
    for (final floor in objects.where(
      (object) => object.kindKey == 'floor' || object.kindKey == 'slab',
    )) {
      if (selectedLevelId != null &&
          floor.levelId != null &&
          floor.levelId != selectedLevelId) {
        continue;
      }
      final footprintPath = projectedSurfacePath(floor, projection);
      final rect = footprintPath.getBounds();
      if (rect.width <= 1.0 || rect.height <= 1.0) continue;
      if (!rect.overlaps(visibleBounds)) continue;
      var customStyle = effectiveStyleRegistry?.getEffectiveStyle(
        elementId: floor.elementId?.toString(),
        kindKey: floor.kindKey,
      );
      if (customStyle == null || (!customStyle.hasPattern && customStyle.fillColor == null)) {
        final patternName = floor.metadata['pattern_type']?.toString();
        if (patternName != null && patternName.isNotEmpty) {
          final patternType = ArchitecturalPatternType.values.where(
            (p) => p.name.toLowerCase() == patternName.toLowerCase(),
          ).firstOrNull;
          if (patternType != null && patternType != ArchitecturalPatternType.none) {
            final colorHex = floor.metadata['material_color']?.toString();
            Color? matColor;
            if (colorHex != null && colorHex.startsWith('#')) {
              final hex = colorHex.replaceAll('#', '');
              final val = int.tryParse(hex, radix: 16);
              if (val != null) matColor = Color(hex.length <= 6 ? (0xFF000000 | val) : val);
            }
            customStyle = ObjectPatternStyle(
              fillColor: matColor,
              patternType: patternType,
            );
          }
        }
      }
      final anchor = projection.project(
        RenderScenePoint(x: floor.bounds.min.x, y: floor.bounds.min.y, z: 0.0),
      ).screen;
      if (customStyle != null &&
          (customStyle.fillColor != null || customStyle.hasPattern)) {
        const ArchitecturalPatternRasterizer().drawStyledSurface(
          canvas: canvas,
          path: footprintPath,
          style: customStyle,
          explicitBounds: rect,
          zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
          anchor: anchor,
        );
        continue;
      }
      final key =
          '${floor.metadata['floor_type'] ?? ''} ${floor.metadata['floor_type_name'] ?? ''}'
              .toLowerCase();
      final isWood = key.contains('wood') ||
          key.contains('timber') ||
          key.contains('laminate') ||
          key.contains('parquet');
      final isAsphalt = key.contains('asphalt') || key.contains('bitumen');
      final isGrass = key.contains('grass') ||
          key.contains('lawn') ||
          key.contains('landscape');
      final isPaving = key.contains('paving') ||
          key.contains('walkway') ||
          key.contains('sidewalk') ||
          key.contains('paver');
      final lineColor = displayStyle == RenderSceneDisplayStyle.solid
          ? const Color(0x66515B66)
          : floorSurfaceColor(floor).withValues(alpha: 0.34);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth =
            displayStyle == RenderSceneDisplayStyle.solid ? 0.75 : 0.9
        ..color = lineColor;
      canvas.save();
      canvas.clipPath(footprintPath);
      final maxSpan = math.max(rect.width, rect.height);
      final minDynamicSpacing = maxSpan / 36.0;
      final patternPath = Path();
      if (isWood) {
        final plankSpacing = math.max(14.0, math.max(minDynamicSpacing, rect.height / 8.0));
        final startY = math.max(rect.top, visibleBounds.top - plankSpacing);
        final endY = math.min(rect.bottom, visibleBounds.bottom + plankSpacing);
        final alignedStartY = anchor.dy + ((startY - anchor.dy) / plankSpacing).floor() * plankSpacing;
        final minX = math.max(rect.left, visibleBounds.left);
        final maxX = math.min(rect.right, visibleBounds.right);
        for (var y = alignedStartY; y <= endY; y += plankSpacing) {
          if (y < rect.top) continue;
          patternPath.moveTo(minX, y);
          patternPath.lineTo(maxX, y);
          final seamOffset = ((y - anchor.dy) / plankSpacing).floor().isEven
              ? anchor.dx + ((rect.left - anchor.dx) / (plankSpacing * 3)).floor() * (plankSpacing * 3) + plankSpacing * 1.5
              : anchor.dx + ((rect.left - anchor.dx) / (plankSpacing * 3)).floor() * (plankSpacing * 3) + plankSpacing * 0.75;
          if (seamOffset >= minX && seamOffset <= maxX) {
            patternPath.moveTo(seamOffset, y);
            patternPath.lineTo(seamOffset, y + plankSpacing);
          }
        }
      } else if (isAsphalt) {
        final spacing = math.max(16.0, math.max(minDynamicSpacing, rect.shortestSide / 7.0));
        final minX = math.max(rect.left - rect.height, visibleBounds.left - math.min(rect.height, visibleBounds.height * 2) - spacing);
        final maxX = math.min(rect.right + rect.height, visibleBounds.right + spacing);
        final alignedStartX = anchor.dx + ((minX - anchor.dx) / spacing).floor() * spacing;
        for (var x = alignedStartX; x <= maxX; x += spacing) {
          patternPath.moveTo(x, rect.bottom);
          patternPath.lineTo(x + rect.height, rect.top);
        }
      } else if (isGrass) {
        final spacing = math.max(14.0, math.max(minDynamicSpacing, rect.shortestSide / 7.0));
        final minX = math.max(rect.left - rect.height, visibleBounds.left - math.min(rect.height, visibleBounds.height * 2) - spacing);
        final maxX = math.min(rect.right + rect.height, visibleBounds.right + spacing);
        final alignedStartX = anchor.dx + ((minX - anchor.dx) / spacing).floor() * spacing;
        for (var x = alignedStartX; x <= maxX; x += spacing) {
          patternPath.moveTo(x, rect.bottom);
          patternPath.lineTo(x + rect.height * 0.28, rect.top);
        }
      } else if (isPaving) {
        final spacing = math.max(16.0, math.max(minDynamicSpacing, rect.shortestSide / 5.0));
        final startX = math.max(rect.left, visibleBounds.left - spacing);
        final endX = math.min(rect.right, visibleBounds.right + spacing);
        final alignedStartX = anchor.dx + ((startX - anchor.dx) / spacing).floor() * spacing;
        final minY = math.max(rect.top, visibleBounds.top);
        final maxY = math.min(rect.bottom, visibleBounds.bottom);
        for (var x = alignedStartX; x <= endX; x += spacing) {
          if (x < rect.left) continue;
          patternPath.moveTo(x, minY);
          patternPath.lineTo(x, maxY);
        }
        final startY = math.max(rect.top, visibleBounds.top - spacing);
        final endY = math.min(rect.bottom, visibleBounds.bottom + spacing);
        final alignedStartY = anchor.dy + ((startY - anchor.dy) / spacing).floor() * spacing;
        final minX = math.max(rect.left, visibleBounds.left);
        final maxX = math.min(rect.right, visibleBounds.right);
        for (var y = alignedStartY; y <= endY; y += spacing) {
          if (y < rect.top) continue;
          patternPath.moveTo(minX, y);
          patternPath.lineTo(maxX, y);
        }
      } else {
        final spacing = math.max(18.0, math.max(minDynamicSpacing, rect.shortestSide / 6.0));
        final startX = math.max(rect.left, visibleBounds.left - spacing);
        final endX = math.min(rect.right, visibleBounds.right + spacing);
        final alignedStartX = anchor.dx + ((startX - anchor.dx) / spacing).floor() * spacing;
        final minY = math.max(rect.top, visibleBounds.top);
        final maxY = math.min(rect.bottom, visibleBounds.bottom);
        for (var x = alignedStartX; x <= endX; x += spacing) {
          if (x < rect.left) continue;
          patternPath.moveTo(x, minY);
          patternPath.lineTo(x, maxY);
        }
        final startY = math.max(rect.top, visibleBounds.top - spacing);
        final endY = math.min(rect.bottom, visibleBounds.bottom + spacing);
        final alignedStartY = anchor.dy + ((startY - anchor.dy) / spacing).floor() * spacing;
        final minX = math.max(rect.left, visibleBounds.left);
        final maxX = math.min(rect.right, visibleBounds.right);
        for (var y = alignedStartY; y <= endY; y += spacing) {
          if (y < rect.top) continue;
          patternPath.moveTo(minX, y);
          patternPath.lineTo(maxX, y);
        }
      }
      canvas.drawPath(patternPath, paint);
      canvas.restore();
    }
  }

  void drawCustomElementPatterns(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    if (displayStyle == RenderSceneDisplayStyle.wireframe) return;
    final registry = effectiveStyleRegistry;
    final hasOverrides = registry != null && registry.overrides.isNotEmpty;
    final hasMetaPatterns = objects.any((o) => o.metadata['pattern_type'] != null);
    if (!hasOverrides && !hasMetaPatterns) return;

    final visibleBounds = Offset.zero & projection.canvasSize;
    for (final object in objects) {
      if (object.kindKey == 'floor' ||
          object.kindKey == 'slab' ||
          object.kindKey == 'wall') {
        continue;
      }
      final elementId = object.elementId?.toString();
      var style = registry?.getEffectiveStyle(
        elementId: elementId,
        kindKey: object.kindKey,
      );
      if (style == null || (!style.hasPattern && style.fillColor == null)) {
        final patternName = object.metadata['pattern_type']?.toString();
        if (patternName != null && patternName.isNotEmpty) {
          final patternType = ArchitecturalPatternType.values.where(
            (p) => p.name.toLowerCase() == patternName.toLowerCase(),
          ).firstOrNull;
          if (patternType != null && patternType != ArchitecturalPatternType.none) {
            final colorHex = object.metadata['material_color']?.toString();
            Color? matColor;
            if (colorHex != null && colorHex.startsWith('#')) {
              final hex = colorHex.replaceAll('#', '');
              final val = int.tryParse(hex, radix: 16);
              if (val != null) matColor = Color(hex.length <= 6 ? (0xFF000000 | val) : val);
            }
            style = ObjectPatternStyle(
              fillColor: matColor,
              patternType: patternType,
            );
          }
        }
      }
      if (style == null || (!style.hasPattern && style.fillColor == null)) {
        continue;
      }

      final footprintPath = projectedSurfacePath(object, projection);
      final rect = footprintPath.getBounds();
      if (rect.width <= 1.0 || rect.height <= 1.0) continue;
      if (!rect.overlaps(visibleBounds)) continue;

      final anchor = projection.project(
        RenderScenePoint(x: object.bounds.min.x, y: object.bounds.min.y, z: 0.0),
      ).screen;
      const ArchitecturalPatternRasterizer().drawStyledSurface(
        canvas: canvas,
        path: footprintPath,
        style: style,
        explicitBounds: rect,
        zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
        anchor: anchor,
      );
    }
  }

  void drawSectionLayerSeparators(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    // Section scenes emit one wall object per assembly layer. Outline each
    // emitted layer so the cut remains readable even when two adjacent
    // materials have similar colours or the display is set to solid.
    final sectionWalls = objects.where(
      (object) =>
          object.kindKey == 'wall' &&
          object.metadata['section_kind'] != null &&
          object.metadata['section_layer_index'] != null,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0xFF475569).withValues(alpha: 0.72);
    for (final wall in sectionWalls) {
      final rect = projectBoundsRect(wall.bounds, projection);
      final layerIndex = int.tryParse(
            '${wall.metadata['section_layer_index'] ?? 0}',
          ) ??
          0;
      drawHatchPattern(
        canvas,
        Path()..addRect(rect),
        rect,
        layerIndex,
        const Color(0xFF475569).withValues(alpha: 0.18),
      );
      if (rect.width > 0.01 && rect.height > 0.01) {
        canvas.drawRect(rect, paint);
      }
    }
  }

  void drawRoofSlopeLines(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    // A footprint roof is a set of slope planes.  Draw the non-horizontal
    // shared edges explicitly: generic mesh-outline suppression otherwise
    // hides the hip/valley lines that connect every eave corner to its raised
    // ridge loop.  This works for L, U and arbitrary simple footprints; it
    // deliberately does not assume a single centre apex.
    for (final roof in objects.where(
      (object) =>
          object.kindKey == 'roof' &&
          object.metadata['roof_type'] == 'AutoFootprint',
    )) {
      if (selectedLevelId != null &&
          roof.levelId != null &&
          roof.levelId != selectedLevelId) {
        continue;
      }
      final positions = roof.mesh.positions;
      final indices = roof.mesh.indices;
      if (positions.length < 4 || indices.length < 3) continue;

      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF7C2D12).withValues(alpha: 0.82);
      final baseZ = positions.map((point) => point.z).reduce(math.min);
      final ridgeZ = positions.map((point) => point.z).reduce(math.max);
      final drawnEdges = <String>{};
      for (var index = 0; index + 2 < indices.length; index += 3) {
        final i0 = indices[index];
        final i1 = indices[index + 1];
        final i2 = indices[index + 2];
        for (final edge in <(int, int)>[(i0, i1), (i1, i2), (i2, i0)]) {
          final firstIndex = edge.$1;
          final secondIndex = edge.$2;
          if (firstIndex < 0 ||
              secondIndex < 0 ||
              firstIndex >= positions.length ||
              secondIndex >= positions.length) {
            continue;
          }
          final first = positions[firstIndex];
          final second = positions[secondIndex];
          if (!first.x.isFinite ||
              !first.y.isFinite ||
              !first.z.isFinite ||
              !second.x.isFinite ||
              !second.y.isFinite ||
              !second.z.isFinite) {
            continue;
          }
          final isRidgeEdge = (first.z - ridgeZ).abs() <= 1e-6 &&
              (second.z - ridgeZ).abs() <= 1e-6;
          if (first.z <= baseZ + 1e-6 ||
              second.z <= baseZ + 1e-6 ||
              ((first.z - second.z).abs() <= 1e-6 && !isRidgeEdge)) {
            continue;
          }
          final low = math.min(firstIndex, secondIndex);
          final high = math.max(firstIndex, secondIndex);
          if (!drawnEdges.add('$low-$high')) continue;
          final p1 = projection.project(first).screen;
          final p2 = projection.project(second).screen;
          if (!p1.dx.isFinite ||
              !p1.dy.isFinite ||
              !p2.dx.isFinite ||
              !p2.dy.isFinite) {
            continue;
          }
          canvas.drawLine(p1, p2, paint);
        }
      }
    }
  }
}
