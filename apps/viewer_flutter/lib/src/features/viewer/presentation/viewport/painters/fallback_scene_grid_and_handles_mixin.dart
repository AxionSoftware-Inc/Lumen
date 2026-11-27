import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../authoring/application/scene/render_scene_editor.dart';
import '../render_scene_level_overlay.dart';
import '../render_scene_native_overlay_painter.dart';
import '../render_scene_viewport_planar.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import 'fallback_scene_overlay_mixin.dart';

mixin FallbackSceneGridAndHandlesMixin on FallbackSceneOverlayMixin {
  void drawLabels(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> objects,
  ) {
    if (objects.length > 220) {
      return;
    }

    for (final object in objects) {
      final elementId = object.elementId?.toString();
      final isSelected =
          elementId != null && selectedElementIds.contains(elementId);
      final isHighlighted =
          elementId == highlightedElementId && highlightedElementId != null;
      if (!isSelected && !isHighlighted) {
        continue;
      }

      final anchor = projectionMode.useBoundsCenterLabelAnchor
          ? object.bounds.center
          : object.bounds.max;
      final projected = projection.project(anchor);
      final label = '${prettySceneKind(object.kind)} ${object.elementId ?? ''}';
      if (projectionMode.isElevation && !isSelected && !isHighlighted) {
        continue;
      }
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: isSelected || isHighlighted
                ? const Color(0xFF111827)
                : const Color(0xFF374151),
            fontSize: isSelected || isHighlighted ? 11 : 9,
            fontWeight:
                isSelected || isHighlighted ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 160);
      painter.paint(canvas, projected.screen + const Offset(5, -16));
    }
  }

  void drawGrid(Canvas canvas, RenderSceneProjection projection) {
    if (!projectionMode.showGrid) {
      return;
    }
    final bounds = scene.bounds;
    final descriptor = projectionMode.planarDescriptor;
    final primaryExtent = descriptor != null
        ? math.max(descriptor.boundsWidth(bounds), 0.001)
        : math.max(bounds.width, 0.001);
    final secondaryExtent = descriptor != null
        ? math.max(descriptor.boundsHeight(bounds), 0.001)
        : math.max(bounds.depth, 0.001);
    final maxExtent = math.max(primaryExtent, secondaryExtent);

    final spacing = niceGridSpacing(maxExtent);

    final paint = Paint()
      ..color = (viewportTheme == RenderSceneViewportTheme.light
              ? const Color(0xFFD1D5DB)
              : const Color(0xFFCBD5E1))
          .withValues(
        alpha: viewportTheme == RenderSceneViewportTheme.light
            ? (projectionMode.isElevation ? 0.42 : 0.75)
            : (projectionMode.isElevation ? 0.18 : 0.28),
      )
      ..strokeWidth = 0.7;

    if (descriptor == null) {
      return;
    }

    final pTopLeft = projection.unprojectPlan(Offset.zero);
    final pBottomRight = projection.unprojectPlan(
      Offset(projection.canvasSize.width, projection.canvasSize.height),
    );

    double visMinH = double.negativeInfinity;
    double visMaxH = double.infinity;
    double visMinV = double.negativeInfinity;
    double visMaxV = double.infinity;

    if (pTopLeft != null && pBottomRight != null) {
      final h0 = descriptor.axisValue(pTopLeft, descriptor.horizontalAxis);
      final h1 = descriptor.axisValue(pBottomRight, descriptor.horizontalAxis);
      final v0 = descriptor.axisValue(pTopLeft, descriptor.verticalAxis);
      final v1 = descriptor.axisValue(pBottomRight, descriptor.verticalAxis);
      visMinH = math.min(h0, h1);
      visMaxH = math.max(h0, h1);
      visMinV = math.min(v0, v1);
      visMaxV = math.max(v0, v1);
    }

    final modelMinH = descriptor.minAxis(bounds, descriptor.horizontalAxis);
    final modelMaxH = descriptor.maxAxis(bounds, descriptor.horizontalAxis);
    final modelMinV = descriptor.minAxis(bounds, descriptor.verticalAxis);
    final modelMaxV = descriptor.maxAxis(bounds, descriptor.verticalAxis);

    final margin = spacing * 2.0;
    final clampedMinH = math.max(modelMinH, visMinH - margin);
    final clampedMaxH = math.min(modelMaxH, visMaxH + margin);
    final clampedMinV = math.max(modelMinV, visMinV - margin);
    final clampedMaxV = math.min(modelMaxV, visMaxV + margin);

    if (clampedMinH > clampedMaxH || clampedMinV > clampedMaxV) {
      return;
    }

    final minHorizontal =
        (clampedMinH / spacing).floor() * spacing;
    final maxHorizontal =
        (clampedMaxH / spacing).ceil() * spacing;
    final minVertical =
        (clampedMinV / spacing).floor() * spacing;
    final maxVertical =
        (clampedMaxV / spacing).ceil() * spacing;

    for (var h = minHorizontal; h <= maxHorizontal; h += spacing) {
      final a = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: h,
          verticalValue: minVertical,
        ),
      );
      final b = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: h,
          verticalValue: maxVertical,
        ),
      );
      canvas.drawLine(a.screen, b.screen, paint);
    }
    for (var v = minVertical; v <= maxVertical; v += spacing) {
      final a = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: minHorizontal,
          verticalValue: v,
        ),
      );
      final b = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: maxHorizontal,
          verticalValue: v,
        ),
      );
      canvas.drawLine(a.screen, b.screen, paint);
    }
  }

  void drawSelectedWallHandles(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    NativeDraftOverlayPainter.paintSelectedWallHandles(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      draftWallArc: draftWallArc,
      radius: 6.5,
    );
    NativeDraftOverlayPainter.paintSelectedWallDimensions(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      units: units,
    );
  }

  void drawActiveObjectGizmo(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final id = activeElementId;
    if (id == null || projectionMode == RenderSceneProjectionMode.topDown) {
      return;
    }
    final object = scene.objectByStableId(id);
    if (object == null) {
      return;
    }
    final center = projection.project(object.bounds.center).screen;
    const radius = 10.0;
    final halo = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0x332563EB);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = const Color(0xFF2563EB);
    canvas.drawCircle(center, radius, halo);
    canvas.drawCircle(center, radius, stroke);
    canvas.drawLine(
        center + const Offset(-16, 0), center + const Offset(16, 0), stroke);
    canvas.drawLine(
        center + const Offset(0, -16), center + const Offset(0, 16), stroke);
  }

  void drawAxes(Canvas canvas, RenderSceneProjection projection) {
    if (!projectionMode.showAxes) {
      return;
    }
    final origin = projection.project(const RenderScenePoint(x: 0, y: 0, z: 0));
    final xAxis = projection.project(const RenderScenePoint(x: 1, y: 0, z: 0));
    final yAxis = projection.project(const RenderScenePoint(x: 0, y: 1, z: 0));
    final zAxis = projection.project(const RenderScenePoint(x: 0, y: 0, z: 1));

    canvas.drawLine(
      origin.screen,
      xAxis.screen,
      Paint()
        ..color = const Color(0xFFDC2626)
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      origin.screen,
      yAxis.screen,
      Paint()
        ..color = const Color(0xFF16A34A)
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      origin.screen,
      zAxis.screen,
      Paint()
        ..color = const Color(0xFF2563EB)
        ..strokeWidth = 2,
    );
  }

  void drawLevels(Canvas canvas, RenderSceneProjection projection) {
    paintLevelOverlayEntries(
      canvas: canvas,
      scene: scene,
      projectionMode: projectionMode,
      projection: projection,
      selectedLevelId: selectedLevelId,
      units: units,
    );
  }

  double niceGridSpacing(double maxExtent) {
    if (maxExtent <= 10) return 1;
    if (maxExtent <= 30) return 2;
    if (maxExtent <= 80) return 5;
    if (maxExtent <= 180) return 10;
    if (maxExtent <= 400) return 20;
    return 50;
  }
}
