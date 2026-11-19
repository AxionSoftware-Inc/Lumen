part of 'render_scene_viewport_painter.dart';

mixin _FallbackScenePlanOpeningsMixin on _FallbackScenePlanPainterMixin {
  void _drawPlanOpeningSymbols(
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

      final hostId = int.tryParse('${opening.metadata['host_wall_id'] ?? ''}');
      final host = hostId == null ? null : scene.objectById(hostId);
      if (host == null) continue;
      final geom = _resolveOpeningPlanGeometry(opening, host);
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

      if (geom.isWindow) {
        // Professional Revit-grade architectural window:
        // 1. Exterior & interior sill projection lines
        final sillPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.1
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

        // 3. Glazing panes (subtle crisp blue-tinted lines)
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

        // 4. Revit-style double casement sashes & swing arcs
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
      if (settings.doorSwingStyle == 'straight') {
        canvas.drawLine(p0, po, paint);
      } else {
        canvas.drawLine(p0, po, paint);
        final radius = (p1 - p0).distance;
        if (radius > 1.0) {
          final startAngle = math.atan2(p1.dy - p0.dy, p1.dx - p0.dx);
          final endAngle = math.atan2(po.dy - p0.dy, po.dx - p0.dx);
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
            Rect.fromCircle(center: p0, radius: radius),
            startAngle,
            sweep,
            false,
            paint,
          );
        }
      }
    }
  }

  void _drawPlanOpeningTags(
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

      final hostId = int.tryParse('${opening.metadata['host_wall_id'] ?? ''}');
      final host = hostId == null ? null : scene.objectById(hostId);
      if (host == null) continue;
      final geom = _resolveOpeningPlanGeometry(opening, host);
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
      final tagText = (customMark != null && customMark.isNotEmpty)
          ? customMark
          : (isDoor ? 'D-${opening.elementId ?? 1}' : 'W-${opening.elementId ?? 1}');

      final textPainter = _getOpeningTagTextPainter(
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

}
