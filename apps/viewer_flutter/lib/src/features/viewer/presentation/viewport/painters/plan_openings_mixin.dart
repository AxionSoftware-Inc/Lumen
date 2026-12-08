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


mixin PlanOpeningsMixin on PlanSceneMixin {
  void drawPlanOpeningSymbols(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter
      ..color = const Color(0xFF111827);
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(60.0);
    for (final opening in objects) {
      if (opening.kindKey != 'door' && opening.kindKey != 'window' && opening.kindKey != 'opening') continue;
      if (selectedLevelId != null &&
          opening.levelId != null &&
          opening.levelId != selectedLevelId) {
        continue;
      }

      // Fast bounds screen culling
      final pMin = projection.project(opening.bounds.min).screen;
      final pMax = projection.project(opening.bounds.max).screen;
      final screenAabb = Rect.fromPoints(pMin, pMax);
      if (!screenAabb.overlaps(visibleBounds)) continue;

      final hostId = int.tryParse(
          '${opening.metadata['host_wall_id'] ?? opening.metadata['hostWallId'] ?? opening.metadata['property.host_wall_id'] ?? ''}');
      RenderSceneObject? host = hostId == null ? null : scene.objectById(hostId);
      if (host == null && opening.bounds.isFinite) {
        for (final candidate in objects) {
          if (candidate.kindKey == 'wall' &&
              candidate.bounds.isFinite &&
              candidate.bounds.min.x <= opening.bounds.max.x + 0.15 &&
              candidate.bounds.max.x >= opening.bounds.min.x - 0.15 &&
              candidate.bounds.min.y <= opening.bounds.max.y + 0.15 &&
              candidate.bounds.max.y >= opening.bounds.min.y - 0.15) {
            host = candidate;
            break;
          }
        }
      }
      if (host == null) continue;
      final geom = resolveOpeningPlanGeometry(opening, host);
      if (geom == null) continue;

      final cutScreen = geom.cutCorners
          .map((point) => projection.project(point).screen)
          .toList(growable: false);
      final cutPath = Path()
        ..moveTo(cutScreen[0].dx, cutScreen[0].dy)
        ..lineTo(cutScreen[1].dx, cutScreen[1].dy)
        ..lineTo(cutScreen[2].dx, cutScreen[2].dy)
        ..lineTo(cutScreen[3].dx, cutScreen[3].dy)
        ..close();
      // Openings are not rendered as a second full wall prism in plan. Paint
      // a small background-coloured cut first, then keep the existing Revit-
      // style door/window symbol above it.
      canvas.drawPath(
        cutPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xFFF5F8F6),
      );
      final p0 = projection.project(geom.first).screen;
      final p1 = projection.project(geom.second).screen;
      final po = projection.project(geom.openEnd).screen;
      // Do not leave the cut as a blank white rectangle. The jamb strokes
      // make the opening visibly part of its host wall even when the native
      // wall material is very light or the plan is zoomed out.
      final firstOuter = projection.project(geom.firstOuter).screen;
      final firstInner = projection.project(geom.firstInner).screen;
      final secondOuter = projection.project(geom.secondOuter).screen;
      final secondInner = projection.project(geom.secondInner).screen;
      canvas.drawLine(firstOuter, firstInner, paint);
      canvas.drawLine(secondOuter, secondInner, paint);
      final isSelected = opening.elementId != null &&
          selectedElementIds.contains(opening.elementId.toString());
      final isHighlighted = opening.elementId != null &&
          opening.elementId.toString() == highlightedElementId;
      final openingOutlineColor = isSelected
          ? const Color(0xFF2563EB)
          : isHighlighted
              ? const Color(0xFFDC2626)
              : const Color(0xFF0F172A);

      final openingName = opening.metadata['name']?.toString() ??
          opening.metadata['property.name']?.toString();
      final isWallOpening = opening.kindKey == 'opening' ||
          opening.kind.trim().toLowerCase() == 'opening' ||
          openingName == 'Wall Opening' ||
          opening.metadata['opening_role'] == 'wall_opening' ||
          opening.metadata['is_wall_opening'] == true;
      if (isWallOpening) {
        final openingPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.15
          ..color = openingOutlineColor;
        canvas.drawLine(firstOuter, firstInner, openingPaint);
        canvas.drawLine(secondOuter, secondInner, openingPaint);
        final guidePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.4 : 0.9
          ..color = openingOutlineColor.withValues(alpha: 0.45);
        canvas.drawLine(firstOuter, secondOuter, guidePaint);
        canvas.drawLine(firstInner, secondInner, guidePaint);
        continue;
      }

      if (geom.isWindow) {
        // Architectural Window Representation:
        // 1. Exterior & interior sill projection lines
        final sillPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.15
          ..color = openingOutlineColor;
        if (geom.sillOuterStart != null && geom.sillOuterEnd != null) {
          final sOuterStart = projection.project(geom.sillOuterStart!).screen;
          final sOuterEnd = projection.project(geom.sillOuterEnd!).screen;
          canvas.drawLine(sOuterStart, sOuterEnd, sillPaint);
        }
        if (geom.sillInnerStart != null && geom.sillInnerEnd != null) {
          final sInnerStart = projection.project(geom.sillInnerStart!).screen;
          final sInnerEnd = projection.project(geom.sillInnerEnd!).screen;
          canvas.drawLine(sInnerStart, sInnerEnd, sillPaint);
        }

        // 2. Window jamb frame boxes
        final framePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.2
          ..color = openingOutlineColor;
        for (final frameCorners in geom.frameRectCorners) {
          if (frameCorners.length == 4) {
            final fPoints = frameCorners
                .map((pt) => projection.project(pt).screen)
                .toList(growable: false);
            final framePath = Path()
              ..moveTo(fPoints[0].dx, fPoints[0].dy)
              ..lineTo(fPoints[1].dx, fPoints[1].dy)
              ..lineTo(fPoints[2].dx, fPoints[2].dy)
              ..lineTo(fPoints[3].dx, fPoints[3].dy)
              ..close();
            canvas.drawPath(
              framePath,
              Paint()
                ..style = PaintingStyle.fill
                ..color = Colors.white,
            );
            canvas.drawPath(framePath, framePaint);
          }
        }

        // 3. Glazing panes (tinted architectural glass fill & double glass lines)
        if (geom.glassPolygon.length >= 4) {
          final gPoints = geom.glassPolygon
              .map((pt) => projection.project(pt).screen)
              .toList(growable: false);
          final gPath = Path()..moveTo(gPoints[0].dx, gPoints[0].dy);
          for (var i = 1; i < gPoints.length; i++) {
            gPath.lineTo(gPoints[i].dx, gPoints[i].dy);
          }
          gPath.close();
          canvas.drawPath(
            gPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = isSelected ? const Color(0x352563EB) : const Color(0x250284C7),
          );
        }

        final glassColor = isSelected
            ? const Color(0xFF2563EB)
            : const Color(0xFF0284C7);
        final glassPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.6 : 1.15
          ..color = glassColor;
        for (final line in geom.glassLines) {
          final gStart = projection.project(line.$1).screen;
          final gEnd = projection.project(line.$2).screen;
          canvas.drawLine(gStart, gEnd, glassPaint);
        }

        // 4. Mullion divider bars
        for (final mLine in geom.mullionLines) {
          final mStart = projection.project(mLine.$1).screen;
          final mEnd = projection.project(mLine.$2).screen;
          canvas.drawLine(mStart, mEnd, framePaint);
        }

        // 5. Sliding window sashes & direction arrows
        if (geom.slidingPanels.isNotEmpty) {
          final sashFill = Paint()
            ..style = PaintingStyle.fill
            ..color = Colors.white.withValues(alpha: 0.9);
          final sashStroke = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? 1.8 : 1.2
            ..color = openingOutlineColor;
          for (final panel in geom.slidingPanels) {
            if (panel.length == 4) {
              final pts = panel.map((pt) => projection.project(pt).screen).toList(growable: false);
              final pPath = Path()
                ..moveTo(pts[0].dx, pts[0].dy)
                ..lineTo(pts[1].dx, pts[1].dy)
                ..lineTo(pts[2].dx, pts[2].dy)
                ..lineTo(pts[3].dx, pts[3].dy)
                ..close();
              canvas.drawPath(pPath, sashFill);
              canvas.drawPath(pPath, sashStroke);
            }
          }
          final arrowPaint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..strokeCap = StrokeCap.round
            ..color = openingOutlineColor;
          for (final arrow in geom.slidingArrows) {
            final aStart = projection.project(arrow.$1).screen;
            final aEnd = projection.project(arrow.$2).screen;
            _drawPlanSlideArrow(canvas, aStart, aEnd, arrowPaint);
          }
        }

        // 6. Outward-opening casement window sashes & swing arcs (analogous to doors)
        final sashPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.3
          ..strokeCap = StrokeCap.round
          ..color = openingOutlineColor;
        for (final sash in geom.windowCasementSashes) {
          final sHinge = projection.project(sash.$1).screen;
          final sTip = projection.project(sash.$2).screen;
          canvas.drawLine(sHinge, sTip, sashPaint);
        }

        final arcPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.4 : 0.95
          ..color = openingOutlineColor.withValues(alpha: 0.7);
        for (final arc in geom.windowCasementArcs) {
          final h = projection.project(arc.$1).screen;
          final c = projection.project(arc.$2).screen;
          final t = projection.project(arc.$3).screen;
          final r = (c - h).distance;
          if (r > 1.0) {
            final aStart = math.atan2(c.dy - h.dy, c.dx - h.dx);
            final aEnd = math.atan2(t.dy - h.dy, t.dx - h.dx);
            var sweep = aEnd - aStart;
            while (sweep > math.pi) {
              sweep -= math.pi * 2;
            }
            while (sweep < -math.pi) {
              sweep += math.pi * 2;
            }
            canvas.drawArc(
              Rect.fromCircle(center: h, radius: r),
              aStart,
              sweep,
              false,
              arcPaint,
            );
          }
        }
        continue;
      }

      // Architectural Door Representation:
      if (geom.slidingPanels.isNotEmpty) {
        // Sliding / Pocket door panels
        final panelFill = Paint()
          ..style = PaintingStyle.fill
          ..color = Colors.white;
        final panelStroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.3
          ..color = openingOutlineColor;
        for (final panel in geom.slidingPanels) {
          if (panel.length == 4) {
            final pts = panel.map((pt) => projection.project(pt).screen).toList(growable: false);
            final pPath = Path()
              ..moveTo(pts[0].dx, pts[0].dy)
              ..lineTo(pts[1].dx, pts[1].dy)
              ..lineTo(pts[2].dx, pts[2].dy)
              ..lineTo(pts[3].dx, pts[3].dy)
              ..close();
            canvas.drawPath(pPath, panelFill);
            canvas.drawPath(pPath, panelStroke);
          }
        }
        final arrowPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round
          ..color = openingOutlineColor;
        for (final arrow in geom.slidingArrows) {
          final aStart = projection.project(arrow.$1).screen;
          final aEnd = projection.project(arrow.$2).screen;
          _drawPlanSlideArrow(canvas, aStart, aEnd, arrowPaint);
        }
      } else if (geom.doorLeaves.isNotEmpty) {
        // Double swing or single swing doors
        final doorPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.25
          ..strokeCap = StrokeCap.round
          ..color = openingOutlineColor;

        for (final leaf in geom.doorLeaves) {
          final lHinge = projection.project(leaf.$1).screen;
          final lTip = projection.project(leaf.$2).screen;
          canvas.drawLine(lHinge, lTip, doorPaint);
        }

        if (settings.doorSwingStyle != 'straight') {
          final arcPaint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? 1.4 : 1.05
            ..color = openingOutlineColor;

          for (final arc in geom.doorArcs) {
            final h = projection.project(arc.$1).screen;
            final c = projection.project(arc.$2).screen;
            final t = projection.project(arc.$3).screen;
            final radius = (c - h).distance;
            if (radius > 1.0) {
              final startAngle = math.atan2(c.dy - h.dy, c.dx - h.dx);
              final endAngle = math.atan2(t.dy - h.dy, t.dx - h.dx);
              var sweep = endAngle - startAngle;
              while (sweep > math.pi) {
                sweep -= math.pi * 2;
              }
              while (sweep < -math.pi) {
                sweep += math.pi * 2;
              }
              if (sweep.abs() < 0.08) {
                sweep = sweep < 0 ? -math.pi / 2 : math.pi / 2;
              }
              if (settings.doorSwingStyle == 'arc45') {
                sweep = sweep.sign * (math.pi / 4.0);
              }
              canvas.drawArc(
                Rect.fromCircle(center: h, radius: radius),
                startAngle,
                sweep,
                false,
                arcPaint,
              );
            }
          }
        }
      } else {
        // Fallback simple single door
        canvas.drawLine(p0, po, paint);
      }
    }
  }

  void drawPlanOpeningTags(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(60.0);
    for (final opening in objects) {
      if (opening.kindKey != 'door' && opening.kindKey != 'window') continue;
      if (selectedLevelId != null &&
          opening.levelId != null &&
          opening.levelId != selectedLevelId) {
        continue;
      }

      // Fast bounds screen culling
      final pMin = projection.project(opening.bounds.min).screen;
      final pMax = projection.project(opening.bounds.max).screen;
      final screenAabb = Rect.fromPoints(pMin, pMax);
      if (!screenAabb.overlaps(visibleBounds)) continue;

      final hostId = int.tryParse(
          '${opening.metadata['host_wall_id'] ?? opening.metadata['hostWallId'] ?? opening.metadata['property.host_wall_id'] ?? ''}');
      RenderSceneObject? host = hostId == null ? null : scene.objectById(hostId);
      if (host == null && opening.bounds.isFinite) {
        for (final candidate in objects) {
          if (candidate.kindKey == 'wall' &&
              candidate.bounds.isFinite &&
              candidate.bounds.min.x <= opening.bounds.max.x + 0.15 &&
              candidate.bounds.max.x >= opening.bounds.min.x - 0.15 &&
              candidate.bounds.min.y <= opening.bounds.max.y + 0.15 &&
              candidate.bounds.max.y >= opening.bounds.min.y - 0.15) {
            host = candidate;
            break;
          }
        }
      }
      if (host == null) continue;
      final geom = resolveOpeningPlanGeometry(opening, host);
      if (geom == null) continue;

      final p0 = projection.project(geom.first).screen;
      final p1 = projection.project(geom.second).screen;
      final screenWidth = (p1 - p0).distance;
      if (screenWidth < 14.0) continue;

      final isDoor = !geom.isWindow;
      final idStr = opening.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;

      final customMark = opening.metadata['mark']?.toString().trim();
      final fallbackNum = opening.elementId != null
          ? (opening.elementId!.abs() > 9999
              ? opening.elementId!.abs() % 1000
              : opening.elementId!)
          : 1;
      final tagText = (customMark != null && customMark.isNotEmpty)
          ? customMark
          : (isDoor ? 'D-$fallbackNum' : 'W-$fallbackNum');

      final textPainter = getOpeningTagTextPainter(
        tagText,
        isDoor: isDoor,
        isSelected: isSelected || isHighlighted,
      );

      final pCenter = (p0 + p1) * 0.5;
      final dx = p1.dx - p0.dx;
      final dy = p1.dy - p0.dy;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len <= 1e-4) continue;
      var nx = -dy / len;
      var ny = dx / len;

      if (isDoor) {
        final po = projection.project(geom.openEnd).screen;
        final dot = (po.dx - pCenter.dx) * nx + (po.dy - pCenter.dy) * ny;
        if (dot < 0) {
          nx = -nx;
          ny = -ny;
        }
      }

      final tagOffsetDistance = isDoor ? 15.0 : 13.0;
      final tagCenter = pCenter + Offset(nx, ny) * tagOffsetDistance;

      final badgeWidth = math.max(textPainter.width + 10.0, isDoor ? 26.0 : 28.0);
      final badgeHeight = math.max(textPainter.height + 4.0, 16.0);
      final badgeRect = Rect.fromCenter(
        center: tagCenter,
        width: badgeWidth,
        height: badgeHeight,
      );

      final badgeBorderColor = isSelected
          ? const Color(0xFF2563EB)
          : (isHighlighted
              ? const Color(0xFFDC2626)
              : (isDoor ? const Color(0xFF0F766E) : const Color(0xFF0284C7)));

      final badgeBgColor = isSelected
          ? const Color(0xFFEFF6FF)
          : const Color(0xF9FFFFFF);

      final rrect = RRect.fromRectAndRadius(
        badgeRect,
        Radius.circular(isDoor ? 8.0 : 4.0),
      );

      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.fill
          ..color = badgeBgColor,
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.5 : 0.95
          ..color = badgeBorderColor,
      );

      textPainter.paint(
        canvas,
        Offset(
          tagCenter.dx - textPainter.width * 0.5,
          tagCenter.dy - textPainter.height * 0.5,
        ),
      );
    }
  }

  void _drawPlanSlideArrow(Canvas canvas, Offset start, Offset end, Paint strokePaint) {
    canvas.drawLine(start, end, strokePaint);
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 2.0) return;
    final ux = dx / len;
    final uy = dy / len;
    const arrowHead = 4.5;
    final p1 = Offset(end.dx - ux * arrowHead - uy * (arrowHead * 0.65), end.dy - uy * arrowHead + ux * (arrowHead * 0.65));
    final p2 = Offset(end.dx - ux * arrowHead + uy * (arrowHead * 0.65), end.dy - uy * arrowHead - ux * (arrowHead * 0.65));
    canvas.drawLine(end, p1, strokePaint);
    canvas.drawLine(end, p2, strokePaint);
  }
}

