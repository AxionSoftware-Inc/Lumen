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


mixin PlanGridsMixin on PlanSceneMixin {
  void _drawDashedGridLine(
    Canvas canvas,
    Offset p1,
    Offset p2,
    Paint paint, {
    Rect? visibleBounds,
  }) {
    var start = p1;
    var end = p2;

    // Clip segment to visible screen bounds with small margin so we never iterate
    // over tens of thousands of pixels offscreen when zoomed in.
    if (visibleBounds != null) {
      final bounds = visibleBounds.inflate(20.0);
      final clipped = _clipSegmentToRect(start, end, bounds);
      if (clipped == null) return;
      start = clipped.$1;
      end = clipped.$2;
    }

    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final distance = math.sqrt(dx * dx + dy * dy);
    if (distance <= 1.0) return;
    const dashLength = 14.0;
    const gapLength = 6.0;
    const dotLength = 2.0;
    final unitX = dx / distance;
    final unitY = dy / distance;
    var cursor = 0.0;
    while (cursor < distance) {
      final segEnd = math.min(cursor + dashLength, distance);
      canvas.drawLine(
        Offset(start.dx + unitX * cursor, start.dy + unitY * cursor),
        Offset(start.dx + unitX * segEnd, start.dy + unitY * segEnd),
        paint,
      );
      cursor += dashLength + gapLength;
      if (cursor < distance) {
        final dotEnd = math.min(cursor + dotLength, distance);
        canvas.drawLine(
          Offset(start.dx + unitX * cursor, start.dy + unitY * cursor),
          Offset(start.dx + unitX * dotEnd, start.dy + unitY * dotEnd),
          paint,
        );
        cursor += dotLength + gapLength;
      }
    }
  }

  /// Cohen-Sutherland style segment clipping to a rectangle.
  (Offset, Offset)? _clipSegmentToRect(Offset p0, Offset p1, Rect rect) {
    var x0 = p0.dx;
    var y0 = p0.dy;
    var x1 = p1.dx;
    var y1 = p1.dy;

    const inside = 0; // 0000
    const left = 1;   // 0001
    const right = 2;  // 0010
    const bottom = 4; // 0100
    const top = 8;    // 1000

    int computeCode(double x, double y) {
      var code = inside;
      if (x < rect.left) {
        code |= left;
      } else if (x > rect.right) {
        code |= right;
      }
      if (y < rect.top) {
        code |= top;
      } else if (y > rect.bottom) {
        code |= bottom;
      }
      return code;
    }

    var code0 = computeCode(x0, y0);
    var code1 = computeCode(x1, y1);

    while (true) {
      if ((code0 | code1) == 0) {
        // Bitwise OR is 0: both points inside rect
        return (Offset(x0, y0), Offset(x1, y1));
      } else if ((code0 & code1) != 0) {
        // Bitwise AND is not 0: both points share an outside zone, line is completely outside
        return null;
      } else {
        // Failed both tests, calculate line clip to one of the rect borders
        final codeOut = code0 != 0 ? code0 : code1;
        double x = 0;
        double y = 0;

        if ((codeOut & top) != 0) {
          x = x0 + (x1 - x0) * (rect.top - y0) / (y1 - y0);
          y = rect.top;
        } else if ((codeOut & bottom) != 0) {
          x = x0 + (x1 - x0) * (rect.bottom - y0) / (y1 - y0);
          y = rect.bottom;
        } else if ((codeOut & right) != 0) {
          y = y0 + (y1 - y0) * (rect.right - x0) / (x1 - x0);
          x = rect.right;
        } else if ((codeOut & left) != 0) {
          y = y0 + (y1 - y0) * (rect.left - x0) / (x1 - x0);
          x = rect.left;
        }

        if (codeOut == code0) {
          x0 = x;
          y0 = y;
          code0 = computeCode(x0, y0);
        } else {
          x1 = x;
          y1 = y;
          code1 = computeCode(x1, y1);
        }
      }
    }
  }

  void _drawGridDimTick(Canvas canvas, Offset point, Paint tickPaint) {
    const tickLen = 4.0;
    canvas.drawLine(
      point + const Offset(-tickLen, tickLen),
      point + const Offset(tickLen, -tickLen),
      tickPaint,
    );
  }

  void drawPlanBackgroundGrid(
    Canvas canvas,
    RenderSceneProjection projection,
    Size size,
  ) {
    if (!settings.showGrid) return;
    final spacing = settings.gridSpacing.clamp(0.05, 10.0);
    final majorStep = settings.majorGridDivisions.clamp(1, 20);
    final pTopLeft = projection.unprojectPlan(Offset.zero);
    final pBottomRight =
        projection.unprojectPlan(Offset(size.width, size.height));
    if (pTopLeft == null || pBottomRight == null) return;

    final minX = math.min(pTopLeft.x, pBottomRight.x);
    final maxX = math.max(pTopLeft.x, pBottomRight.x);
    final minY = math.min(pTopLeft.y, pBottomRight.y);
    final maxY = math.max(pTopLeft.y, pBottomRight.y);

    final startX = (minX / spacing).floor() * spacing;
    final endX = (maxX / spacing).ceil() * spacing;
    final startY = (minY / spacing).floor() * spacing;
    final endY = (maxY / spacing).ceil() * spacing;

    final countX = ((endX - startX) / spacing).round();
    final countY = ((endY - startY) / spacing).round();
    if (countX > 300 || countY > 300) return;

    final minorPaint = Paint()
      ..color = const Color(0xFF64748B).withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;
    final majorPaint = Paint()
      ..color = const Color(0xFF64748B).withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final minorPath = Path();
    final majorPath = Path();

    var idxX = (startX / spacing).round();
    for (var x = startX; x <= endX + (spacing * 0.1); x += spacing, idxX++) {
      final s = projection
          .project(RenderScenePoint(x: x, y: startY, z: 0))
          .screen;
      final e =
          projection.project(RenderScenePoint(x: x, y: endY, z: 0)).screen;
      final target = (idxX % majorStep) == 0 ? majorPath : minorPath;
      target.moveTo(s.dx, s.dy);
      target.lineTo(e.dx, e.dy);
    }

    var idxY = (startY / spacing).round();
    for (var y = startY; y <= endY + (spacing * 0.1); y += spacing, idxY++) {
      final s =
          projection.project(RenderScenePoint(x: startX, y: y, z: 0)).screen;
      final e =
          projection.project(RenderScenePoint(x: endX, y: y, z: 0)).screen;
      final target = (idxY % majorStep) == 0 ? majorPath : minorPath;
      target.moveTo(s.dx, s.dy);
      target.lineTo(e.dx, e.dy);
    }

    canvas.drawPath(minorPath, minorPaint);
    canvas.drawPath(majorPath, majorPaint);
  }

  void drawPlanBuildingGrids(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final grids = settings.autoGridsEnabled ? scene.effectiveGrids : scene.grids;
    if (grids.isEmpty) return;

    final visibleBounds = Offset.zero & projection.canvasSize;

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = const Color(0xFF94A3B8);

    final bubbleBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFF334155);

    final bubbleFillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white;

    final dimLinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF64748B);

    final tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF334155);

    final annotativeScale = AnnotativeScale.fromRatio(scaleDenominator);
    final baseBubbleRadius =
        (annotativeScale.computeScreenFontSize() * 1.05).clamp(8.0, 20.0);
    final pxPerMeter = (projection
                .project(const RenderScenePoint(x: 1.0, y: 0.0, z: 0.0))
                .screen -
            projection.project(RenderScenePoint.zero()).screen)
        .distance;
    // Zoom out qilganda kallakchalar ekranni to'sib qo'ymasligi uchun
    // ekran pikseli bo'yicha o'lchamni chegaralaymiz va ustma-ust tushganlarini yashiramiz.
    final bubbleRadius =
        (baseBubbleRadius * (pxPerMeter / 18.0).clamp(0.32, 1.0))
            .clamp(4.5, 20.0);
    final gridFontSize = (bubbleRadius * 0.82).clamp(5.2, 16.0);

    final uGrids = <(RenderSceneGridAxis, Offset, Offset)>[];
    final vGrids = <(RenderSceneGridAxis, Offset, Offset)>[];
    final drawnBubbles = <Offset>[];

    for (final axis in grids) {
      final p0 = projection.project(axis.start).screen;
      final p1 = projection.project(axis.end).screen;
      final isVertical = (p1.dx - p0.dx).abs() < (p1.dy - p0.dy).abs();
      if (isVertical) {
        uGrids.add((axis, p0, p1));
      } else {
        vGrids.add((axis, p0, p1));
      }

      _drawDashedGridLine(
        canvas,
        p0,
        p1,
        linePaint,
        visibleBounds: visibleBounds,
      );

      final bubbleCenter = isVertical
          ? (p0.dy < p1.dy ? p0 : p1)
          : (p0.dx < p1.dx ? p0 : p1);

      if (visibleBounds.inflate(bubbleRadius * 2).contains(bubbleCenter)) {
        final minBubbleDistSq = (bubbleRadius * 2.25) * (bubbleRadius * 2.25);
        final overlaps = drawnBubbles.any(
          (prev) => (prev - bubbleCenter).distanceSquared < minBubbleDistSq,
        );
        if (!overlaps) {
          drawnBubbles.add(bubbleCenter);
          canvas.drawCircle(bubbleCenter, bubbleRadius, bubbleFillPaint);
          canvas.drawCircle(bubbleCenter, bubbleRadius, bubbleBorderPaint);

          final textPainter = getGridTextPainter(axis.tag, gridFontSize);
          textPainter.paint(
            canvas,
            Offset(
              bubbleCenter.dx - textPainter.width * 0.5,
              bubbleCenter.dy - textPainter.height * 0.5,
            ),
          );
        }
      }
    }

    if (uGrids.length >= 2) {
      uGrids.sort((a, b) => a.$2.dx.compareTo(b.$2.dx));
      for (var i = 1; i < uGrids.length; i++) {
        final prev = uGrids[i - 1];
        final curr = uGrids[i];
        final distWorld = (curr.$1.start.x - prev.$1.start.x).abs();
        if (distWorld > 0.1) {
          final topY = math.min(prev.$2.dy, curr.$2.dy) - bubbleRadius - 8;
          final pA = Offset(prev.$2.dx, topY);
          final pB = Offset(curr.$2.dx, topY);
          if ((pB.dx - pA.dx).abs() > 42.0) {
            canvas.drawLine(pA, pB, dimLinePaint);
            _drawGridDimTick(canvas, pA, tickPaint);
            _drawGridDimTick(canvas, pB, tickPaint);

            final text = units.formatLength(distWorld);
            final lp = getGridDimTextPainter(text);
            final badgeRect = Rect.fromCenter(
              center: (pA + pB) * 0.5,
              width: lp.width + 8,
              height: lp.height + 4,
            );
            canvas.drawRRect(
              RRect.fromRectAndRadius(badgeRect, const Radius.circular(3)),
              Paint()..color = const Color(0xF6FFFFFF),
            );
            lp.paint(canvas, badgeRect.topLeft + const Offset(4, 2));
          }
        }
      }
    }

    if (vGrids.length >= 2) {
      vGrids.sort((a, b) => a.$2.dy.compareTo(b.$2.dy));
      for (var i = 1; i < vGrids.length; i++) {
        final prev = vGrids[i - 1];
        final curr = vGrids[i];
        final distWorld = (curr.$1.start.y - prev.$1.start.y).abs();
        if (distWorld > 0.1) {
          final leftX = math.min(prev.$2.dx, curr.$2.dx) - bubbleRadius - 8;
          final pA = Offset(leftX, prev.$2.dy);
          final pB = Offset(leftX, curr.$2.dy);
          if ((pB.dy - pA.dy).abs() > 42.0) {
            canvas.drawLine(pA, pB, dimLinePaint);
            _drawGridDimTick(canvas, pA, tickPaint);
            _drawGridDimTick(canvas, pB, tickPaint);

            final text = units.formatLength(distWorld);
            final lp = getGridDimTextPainter(text);
            final badgeRect = Rect.fromCenter(
              center: (pA + pB) * 0.5,
              width: lp.width + 8,
              height: lp.height + 4,
            );
            canvas.drawRRect(
              RRect.fromRectAndRadius(badgeRect, const Radius.circular(3)),
              Paint()..color = const Color(0xF6FFFFFF),
            );
            lp.paint(canvas, badgeRect.topLeft + const Offset(4, 2));
          }
        }
      }
    }
  }

}
