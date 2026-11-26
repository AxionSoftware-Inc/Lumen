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


mixin PlanAnnotationsMixin on PlanSceneMixin {
  void drawSectionGuides(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final z = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
    final sections = scene.sections;

    for (final section in sections) {
      _drawSingleSectionGuide(canvas, projection, section, z, isDraft: false);
    }
    if (draftSection != null) {
      _drawSingleSectionGuide(
        canvas,
        projection,
        draftSection!,
        z,
        isDraft: true,
      );
    }
  }

  void _drawSingleSectionGuide(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneSection section,
    double z, {
    bool isDraft = false,
  }) {
    final start =
        RenderScenePoint(x: section.start.x, y: section.start.y, z: z);
    final end = RenderScenePoint(x: section.end.x, y: section.end.y, z: z);
    final pStart = projection.project(start).screen;
    final pEnd = projection.project(end).screen;
    final sDelta = pEnd - pStart;
    final sLen = sDelta.distance;

    const sectionColor = Color(0xFF0284C7);
    if (sLen <= 8.0) {
      if (isDraft) {
        canvas.drawCircle(
          pStart,
          13.0,
          Paint()
            ..color = const Color(0xFFE0F2FE)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          pStart,
          13.0,
          Paint()
            ..color = sectionColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      }
      return;
    }

    final sAlong = sDelta / sLen;
    // Normal pointing to cut view direction (left of walk direction)
    final sInward = Offset(-sAlong.dy, sAlong.dx);

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isDraft ? 2.4 : 2.0
      ..color = isDraft
          ? const Color(0xFF0284C7)
          : sectionColor.withValues(alpha: 0.92);

    // 1. Dashed architectural cut line
    const dash = 12.0;
    const gap = 5.0;
    const dot = 3.0;
    var dist = 16.0;
    final maxDist = sLen - 16.0;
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

    // 2. Section Head (Bubble) at start
    const bubbleRadius = 13.0;
    final bubbleCenter = pStart;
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
        ..strokeWidth = isDraft ? 2.5 : 2.0,
    );

    // Direction pointer arrow on the bubble
    final arrowTip = bubbleCenter + sInward * (bubbleRadius + 9.0);
    final arrowBase1 =
        bubbleCenter + sInward * bubbleRadius + sAlong * 6.0;
    final arrowBase2 =
        bubbleCenter + sInward * bubbleRadius - sAlong * 6.0;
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

    // Symbol text inside bubble (e.g. "A", "B", "1")
    final labelSymbol = _sectionSymbol(section.name);
    final textPainter = getSectionGuideTextPainter(labelSymbol);
    textPainter.paint(
      canvas,
      bubbleCenter -
          Offset(textPainter.width * 0.5, textPainter.height * 0.5),
    );

    // 3. Section Tail at end (perpendicular tick)
    const tailHalfWidth = 10.0;
    canvas.drawLine(
      pEnd - sInward * tailHalfWidth,
      pEnd + sInward * tailHalfWidth,
      Paint()
        ..color = sectionColor
        ..strokeWidth = isDraft ? 2.8 : 2.4,
    );

    // 4. Draft length label badge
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

  static String _sectionSymbol(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'S';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length > 1) {
      return parts.last;
    }
    return trimmed.length > 3 ? trimmed.substring(0, 2) : trimmed;
  }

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
    const radius = 12.0;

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
          ..strokeWidth = 1.8,
      );

      // Pointing triangle toward building
      final tip = center + arrowDir * (radius + 8.0);
      final perp = Offset(-arrowDir.dy, arrowDir.dx);
      final b1 = center + arrowDir * radius + perp * 5.5;
      final b2 = center + arrowDir * radius - perp * 5.5;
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
      textPainter.paint(
        canvas,
        center - Offset(textPainter.width * 0.5, textPainter.height * 0.5),
      );
    }
  }
}

