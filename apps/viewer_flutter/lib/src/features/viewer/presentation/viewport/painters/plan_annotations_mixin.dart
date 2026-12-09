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


void paintPlanCameraDraft(
  Canvas canvas,
  RenderSceneProjection projection,
  RenderSceneCameraDraft draft,
  double z,
) {
  final eyeScreen = projection.project(
    RenderScenePoint(x: draft.eye.x, y: draft.eye.y, z: z),
  ).screen;

  const accentColor = Color(0xFF0284C7);
  final target = draft.target;
  if (target != null && draft.eye.distanceTo(target) >= 0.05) {
    final dx = target.x - draft.eye.x;
    final dy = target.y - draft.eye.y;
    final dist = math.sqrt(dx * dx + dy * dy);
    final dirAngle = math.atan2(dy, dx);
    final halfFovRad = (draft.fovDegrees.clamp(20.0, 90.0) * 0.5) * math.pi / 180.0;
    final rayLength = math.max(dist * 1.25, 2.5);

    final leftWorld = RenderScenePoint(
      x: draft.eye.x + rayLength * math.cos(dirAngle + halfFovRad),
      y: draft.eye.y + rayLength * math.sin(dirAngle + halfFovRad),
      z: z,
    );
    final rightWorld = RenderScenePoint(
      x: draft.eye.x + rayLength * math.cos(dirAngle - halfFovRad),
      y: draft.eye.y + rayLength * math.sin(dirAngle - halfFovRad),
      z: z,
    );
    final targetScreen = projection
        .project(RenderScenePoint(x: target.x, y: target.y, z: z))
        .screen;
    final leftScreen = projection.project(leftWorld).screen;
    final rightScreen = projection.project(rightWorld).screen;

    final conePath = Path()
      ..moveTo(eyeScreen.dx, eyeScreen.dy)
      ..lineTo(leftScreen.dx, leftScreen.dy)
      ..lineTo(rightScreen.dx, rightScreen.dy)
      ..close();
    canvas.drawPath(
      conePath,
      Paint()
        ..color = accentColor.withValues(alpha: 0.14)
        ..style = PaintingStyle.fill,
    );

    final rayPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.85)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    canvas.drawLine(eyeScreen, leftScreen, rayPaint);
    canvas.drawLine(eyeScreen, rightScreen, rayPaint);

    // Center sightline
    final centerPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    final dirScreen = targetScreen - eyeScreen;
    final screenLen = dirScreen.distance;
    if (screenLen > 2.0) {
      final unit = dirScreen / screenLen;
      const dash = 8.0;
      const gap = 5.0;
      var cursor = 0.0;
      while (cursor < screenLen) {
        final next = math.min(cursor + dash, screenLen);
        canvas.drawLine(
          eyeScreen + unit * cursor,
          eyeScreen + unit * next,
          centerPaint,
        );
        cursor += dash + gap;
      }
    }

    // Target handle
    canvas.drawCircle(
      targetScreen,
      5.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      targetScreen,
      5.5,
      Paint()
        ..color = accentColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke,
    );

    // Distance + FOV badge
    final label = '${dist.toStringAsFixed(1)} m · ${draft.fovDegrees.round()}°';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final mid = Offset.lerp(eyeScreen, targetScreen, 0.5)! + const Offset(0, -18);
    final rect = Rect.fromCenter(
      center: mid,
      width: tp.width + 12,
      height: tp.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = accentColor.withValues(alpha: 0.92),
    );
    tp.paint(canvas, mid - Offset(tp.width * 0.5, tp.height * 0.5));
  }

  // Camera eye marker
  canvas.drawCircle(
    eyeScreen,
    9.0,
    Paint()..color = accentColor.withValues(alpha: 0.22),
  );
  canvas.drawCircle(
    eyeScreen,
    6.0,
    Paint()..color = accentColor,
  );
  canvas.drawCircle(
    eyeScreen,
    6.0,
    Paint()
      ..color = Colors.white
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke,
  );
}

void paintPlanSectionGuide(
  Canvas canvas,
  RenderSceneProjection projection,
  RenderSceneSection section,
  double z, {
  bool isDraft = false,
  List<Offset>? drawnBubbleCenters,
}) {
  final start = RenderScenePoint(x: section.start.x, y: section.start.y, z: z);
  final end = RenderScenePoint(x: section.end.x, y: section.end.y, z: z);
  final pStart = projection.project(start).screen;
  final pEnd = projection.project(end).screen;
  final sDelta = pEnd - pStart;
  final sLen = sDelta.distance;

  final pxPerMeter = (projection
              .project(const RenderScenePoint(x: 1.0, y: 0.0, z: 0.0))
              .screen -
          projection.project(RenderScenePoint.zero()).screen)
      .distance;
  final zoomScale = isDraft ? 1.0 : (pxPerMeter / 16.0).clamp(0.32, 1.0);
  final bubbleRadius = (13.0 * zoomScale).clamp(4.2, 13.0);
  final arrowLength = (9.0 * zoomScale).clamp(3.2, 9.0);
  final arrowHalfBase = (6.0 * zoomScale).clamp(2.2, 6.0);
  final tailHalfWidth = (10.0 * zoomScale).clamp(3.5, 10.0);

  const sectionColor = Color(0xFF0284C7);
  if (sLen <= 8.0) {
    if (isDraft) {
      canvas.drawCircle(
        pStart,
        bubbleRadius,
        Paint()
          ..color = const Color(0xFFE0F2FE)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        pStart,
        bubbleRadius,
        Paint()
          ..color = sectionColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
    }
    return;
  }

  final sAlong = sDelta / sLen;
  final sInward = Offset(-sAlong.dy, sAlong.dx);

  final linePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = isDraft ? 2.4 : (2.0 * zoomScale).clamp(0.85, 2.0)
    ..color = isDraft
        ? const Color(0xFF0284C7)
        : sectionColor.withValues(alpha: zoomScale < 0.55 ? 0.65 : 0.92);

  final dash = (12.0 * zoomScale).clamp(5.0, 12.0);
  final gap = (5.0 * zoomScale).clamp(2.5, 5.0);
  final dot = (3.0 * zoomScale).clamp(1.5, 3.0);
  final lineInset = bubbleRadius + 2.0;
  var dist = lineInset;
  final maxDist = sLen - lineInset;
  while (dist < maxDist) {
    final d1 = math.min(dist + dash, maxDist);
    canvas.drawLine(
      pStart + sAlong * dist,
      pStart + sAlong * d1,
      linePaint,
    );
    dist += dash + gap;
    if (dist >= maxDist) break;
    final d2 = math.min(dist + dot, maxDist);
    canvas.drawLine(
      pStart + sAlong * dist,
      pStart + sAlong * d2,
      linePaint,
    );
    dist += dot + gap;
  }

  final bubbleCenter = pStart;
  final minDistSq = (bubbleRadius * 2.25) * (bubbleRadius * 2.25);
  final overlaps = !isDraft &&
      drawnBubbleCenters != null &&
      drawnBubbleCenters.any(
        (prev) => (prev - bubbleCenter).distanceSquared < minDistSq,
      );
  if (!overlaps) {
    drawnBubbleCenters?.add(bubbleCenter);
    canvas.drawCircle(
      bubbleCenter,
      bubbleRadius,
      Paint()
        ..color = isDraft ? const Color(0xFFE0F2FE) : Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      bubbleCenter,
      bubbleRadius,
      Paint()
        ..color = sectionColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = isDraft ? 2.5 : (2.0 * zoomScale).clamp(0.9, 2.0),
    );

    final arrowTip = bubbleCenter + sInward * (bubbleRadius + arrowLength);
    final arrowBase1 =
        bubbleCenter + sInward * bubbleRadius + sAlong * arrowHalfBase;
    final arrowBase2 =
        bubbleCenter + sInward * bubbleRadius - sAlong * arrowHalfBase;
    final arrowPath = Path()
      ..moveTo(arrowBase1.dx, arrowBase1.dy)
      ..lineTo(arrowTip.dx, arrowTip.dy)
      ..lineTo(arrowBase2.dx, arrowBase2.dy)
      ..close();
    canvas.drawPath(
      arrowPath,
      Paint()
        ..color = sectionColor
        ..style = PaintingStyle.fill,
    );

    if (bubbleRadius >= 5.5) {
      final labelSymbol = _sectionSymbol(section.name);
      final textPainter = getSectionGuideTextPainter(labelSymbol);
      final textScale = (bubbleRadius / 13.0).clamp(0.45, 1.0);
      canvas.save();
      canvas.translate(bubbleCenter.dx, bubbleCenter.dy);
      canvas.scale(textScale);
      textPainter.paint(
        canvas,
        Offset(-textPainter.width * 0.5, -textPainter.height * 0.5),
      );
      canvas.restore();
    }
  }

  canvas.drawLine(
    pEnd - sInward * tailHalfWidth,
    pEnd + sInward * tailHalfWidth,
    Paint()
      ..color = sectionColor
      ..strokeWidth = isDraft ? 2.8 : (2.4 * zoomScale).clamp(1.0, 2.4),
  );

  if (isDraft) {
    final midPoint = (pStart + pEnd) * 0.5 + sInward * 16.0;
    final lengthMeters = section.start.distanceTo(section.end);
    final lengthText = '${lengthMeters.toStringAsFixed(2)} m';
    final span = TextSpan(
      text: lengthText,
      style: const TextStyle(
        color: Color(0xFF0369A1),
        fontSize: 11,
        fontWeight: FontWeight.bold,
        backgroundColor: Color(0xEFFFFFFF),
      ),
    );
    final tp = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, midPoint - Offset(tp.width * 0.5, tp.height * 0.5));
  }
}

String _sectionSymbol(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return 'S';
  final parts = trimmed.split(RegExp(r'\s+'));
  if (parts.length > 1) {
    return parts.last;
  }
  return trimmed.length > 3 ? trimmed.substring(0, 2) : trimmed;
}

mixin PlanAnnotationsMixin on PlanSceneMixin {
  void drawSectionGuides(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final z = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
    final sections = scene.sections;
    final drawnBubbleCenters = <Offset>[];

    for (final section in sections) {
      paintPlanSectionGuide(
        canvas,
        projection,
        section,
        z,
        isDraft: false,
        drawnBubbleCenters: drawnBubbleCenters,
      );
    }
    if (draftSection != null) {
      paintPlanSectionGuide(
        canvas,
        projection,
        draftSection!,
        z,
        isDraft: true,
      );
    }
    if (draftCamera != null) {
      paintPlanCameraDraft(canvas, projection, draftCamera!, z);
    }
  }

  void _drawSingleSectionGuide(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneSection section,
    double z, {
    bool isDraft = false,
  }) =>
      paintPlanSectionGuide(canvas, projection, section, z, isDraft: isDraft);

  void drawElevationCallouts(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final bounds = scene.bounds;
    if (!bounds.isFinite || bounds.width <= 0.1 || bounds.depth <= 0.1) return;
    final z = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
    final margin = math.max(bounds.width, bounds.depth) * 0.10 + 2.0;
    final centerX = bounds.center.x;
    final centerY = bounds.center.y;

    final markers = <(RenderScenePoint, String, Offset)>[
      // North: pointing down (towards South / model)
      (
        RenderScenePoint(x: centerX, y: bounds.max.y + margin, z: z),
        'N',
        const Offset(0, 1),
      ),
      // South: pointing up (towards North / model)
      (
        RenderScenePoint(x: centerX, y: bounds.min.y - margin, z: z),
        'S',
        const Offset(0, -1),
      ),
      // East: pointing left (towards West / model)
      (
        RenderScenePoint(x: bounds.max.x + margin, y: centerY, z: z),
        'E',
        const Offset(-1, 0),
      ),
      // West: pointing right (towards East / model)
      (
        RenderScenePoint(x: bounds.min.x - margin, y: centerY, z: z),
        'W',
        const Offset(1, 0),
      ),
    ];

    const markerColor = Color(0xFF0F766E);
    final pxPerMeter = (projection
                .project(const RenderScenePoint(x: 1.0, y: 0.0, z: 0.0))
                .screen -
            projection.project(RenderScenePoint.zero()).screen)
        .distance;
    final zoomScale = (pxPerMeter / 16.0).clamp(0.35, 1.0);
    final radius = (12.0 * zoomScale).clamp(4.5, 12.0);
    final arrowLength = (8.0 * zoomScale).clamp(3.0, 8.0);
    final arrowHalfBase = (5.5 * zoomScale).clamp(2.0, 5.5);

    for (final (pt, label, arrowDir) in markers) {
      final center = projection.project(pt).screen;

      // Circle backing
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = markerColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = (1.8 * zoomScale).clamp(0.9, 1.8),
      );

      // Pointing triangle toward building
      final tip = center + arrowDir * (radius + arrowLength);
      final perp = Offset(-arrowDir.dy, arrowDir.dx);
      final b1 = center + arrowDir * radius + perp * arrowHalfBase;
      final b2 = center + arrowDir * radius - perp * arrowHalfBase;
      final arrowPath = Path()
        ..moveTo(b1.dx, b1.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(b2.dx, b2.dy)
        ..close();
      canvas.drawPath(
        arrowPath,
        Paint()
          ..color = markerColor
          ..style = PaintingStyle.fill,
      );

      // Letter text
      final textPainter = getElevationCalloutTextPainter(label);
      final textScale = (radius / 12.0).clamp(0.45, 1.0);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(textScale);
      textPainter.paint(
        canvas,
        Offset(-textPainter.width * 0.5, -textPainter.height * 0.5),
      );
      canvas.restore();
    }
  }
}

