part of 'render_scene_viewport_painter.dart';

mixin _FallbackScenePlanAnnotationsMixin on _FallbackScenePlanPainterMixin {
  void _drawSectionGuides(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final z = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
    final sections = scene.sections.isNotEmpty
        ? scene.sections
        : (draftSection == null
            ? <RenderSceneSection>[
                RenderSceneSection(
                  name: 'Section A',
                  start: RenderScenePoint(
                    x: scene.bounds.min.x - 1.0,
                    y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                    z: 0,
                  ),
                  end: RenderScenePoint(
                    x: scene.bounds.max.x + 1.0,
                    y: (scene.bounds.min.y + scene.bounds.max.y) * 0.5,
                    z: 0,
                  ),
                ),
                RenderSceneSection(
                  name: 'Section B',
                  start: RenderScenePoint(
                    x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                    y: scene.bounds.min.y - 1.0,
                    z: 0,
                  ),
                  end: RenderScenePoint(
                    x: (scene.bounds.min.x + scene.bounds.max.x) * 0.5,
                    y: scene.bounds.max.y + 1.0,
                    z: 0,
                  ),
                ),
              ]
            : const <RenderSceneSection>[]);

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
    final textPainter = _getSectionGuideTextPainter(labelSymbol);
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

  void _drawElevationCallouts(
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
      final textPainter = _getElevationCalloutTextPainter(label);
      textPainter.paint(
        canvas,
        center - Offset(textPainter.width * 0.5, textPainter.height * 0.5),
      );
    }
  }

  @visibleForTesting
  _CachedStairPlanGeometry? resolveStairPlanGeometryForTest(RenderSceneObject stair) =>
      _resolveStairPlanGeometry(stair);

  _CachedStairPlanGeometry? _resolveStairPlanGeometry(RenderSceneObject stair) {
    final cached = _stairPlanGeometryCache[stair];
    if (cached != null) return cached;

    final width = double.tryParse(stair.metadata['width_meters']?.toString() ?? '') ??
        (stair.bounds.width > 0.05 ? math.min(stair.bounds.width, stair.bounds.depth) : 1.0);
    final totalRun = double.tryParse(stair.metadata['total_run_meters']?.toString() ?? '') ??
        (stair.bounds.width > 0.05 ? math.max(stair.bounds.width, stair.bounds.depth) : 2.5);
    final totalRise = double.tryParse(stair.metadata['total_rise_meters']?.toString() ?? '') ?? 3.0;
    final treadCountRaw = int.tryParse(stair.metadata['tread_count']?.toString() ?? '');
    final riserCountRaw = int.tryParse(stair.metadata['riser_count']?.toString() ?? '');
    final calculatedTreads = math.max(1, (totalRun / 0.28).round());
    final treadCount = treadCountRaw ??
        (riserCountRaw != null ? math.max(1, riserCountRaw) : calculatedTreads);
    final hasCutPlane = totalRise > 1.15 && treadCount > 5;

    final rawPath = stair.metadata['path_points']?.toString();
    final pathPoints = <RenderScenePoint>[];
    if (rawPath != null && rawPath.trim().isNotEmpty) {
      for (final token in rawPath.split(';')) {
        final coords = token.split(',');
        if (coords.length != 2) continue;
        final x = double.tryParse(coords[0].trim());
        final y = double.tryParse(coords[1].trim());
        if (x != null && y != null && x.isFinite && y.isFinite) {
          pathPoints.add(RenderScenePoint(x: x, y: y, z: stair.bounds.min.z));
        }
      }
    }

    final flights = <_CachedStairFlightPlanGeometry>[];
    final landings = <List<RenderScenePoint>>[];
    final halfWidth = width * 0.5;
    final cutBreakSegments = <(RenderScenePoint, RenderScenePoint)>[];

    if (pathPoints.length >= 2) {
      if (pathPoints.length == 2) {
        // Single straight flight
        final s = pathPoints[0];
        final e = pathPoints[1];
        final run = s.distanceTo(e);
        final cutIdx = hasCutPlane
            ? (treadCount * 0.45).round().clamp(2, math.max(2, treadCount - 2)).toInt()
            : -1;
        final flightGeom = _buildFlightPlanGeometry(
          start: s,
          end: e,
          run: run,
          rise: totalRise,
          stepCount: treadCount,
          width: width,
          cutStepIndex: cutIdx,
        );
        flights.add(flightGeom);

        if (cutIdx >= 0 && flightGeom.treadLines.length > cutIdx) {
          final pair = flightGeom.treadLines[cutIdx];
          final ux = (e.x - s.x) / (run > 1e-4 ? run : 1.0);
          final uy = (e.y - s.y) / (run > 1e-4 ? run : 1.0);
          final b1 = RenderScenePoint(x: pair.$1.x - ux * 0.08, y: pair.$1.y - uy * 0.08, z: s.z);
          final b2 = RenderScenePoint(x: pair.$2.x + ux * 0.08, y: pair.$2.y + uy * 0.08, z: s.z);
          cutBreakSegments.add((b1, b2));
        }
      } else {
        // Multi-flight stair with intermediate landing(s)
        double totalPath = 0.0;
        for (var i = 1; i < pathPoints.length; i++) {
          totalPath += pathPoints[i - 1].distanceTo(pathPoints[i]);
        }
        if (totalPath <= 1e-6) totalPath = totalRun;

        var stepsUsed = 0;
        for (var i = 1; i < pathPoints.length; i++) {
          final pPrev = pathPoints[i - 1];
          final pCurr = pathPoints[i];
          final runSeg = pPrev.distanceTo(pCurr);
          if (runSeg <= 1e-4) continue;

          final uInX = (pCurr.x - pPrev.x) / runSeg;
          final uInY = (pCurr.y - pPrev.y) / runSeg;
          final nInX = -uInY;
          final nInY = uInX;

          // Truncate flight endpoints so they stop cleanly at intermediate landings
          final flightStart = i == 1
              ? pPrev
              : RenderScenePoint(x: pPrev.x + uInX * halfWidth, y: pPrev.y + uInY * halfWidth, z: pPrev.z);
          final flightEnd = i == pathPoints.length - 1
              ? pCurr
              : RenderScenePoint(x: pCurr.x - uInX * halfWidth, y: pCurr.y - uInY * halfWidth, z: pCurr.z);

          final actualFlightRun = flightStart.distanceTo(flightEnd);
          final remainingFlights = pathPoints.length - 1 - i;
          final propSteps = (treadCount * (runSeg / totalPath)).round();
          final stepsLeft = treadCount - stepsUsed;
          final flightSteps = i + 1 == pathPoints.length
              ? math.max(1, stepsLeft)
              : math.max(1, math.min(propSteps, stepsLeft - remainingFlights));
          final flightRise = totalRise * (runSeg / totalPath);

          final cutIdx = (hasCutPlane && i == 1 && flightSteps > 3)
              ? (flightSteps * 0.55).round().clamp(2, math.max(2, flightSteps - 1)).toInt()
              : -1;

          final flightGeom = _buildFlightPlanGeometry(
            start: flightStart,
            end: flightEnd,
            run: actualFlightRun,
            rise: flightRise,
            stepCount: flightSteps,
            width: width,
            cutStepIndex: cutIdx,
          );
          flights.add(flightGeom);
          stepsUsed += flightSteps;

          if (cutIdx >= 0 && flightGeom.treadLines.length > cutIdx) {
            final pair = flightGeom.treadLines[cutIdx];
            final b1 = RenderScenePoint(x: pair.$1.x - uInX * 0.08, y: pair.$1.y - uInY * 0.08, z: flightStart.z);
            final b2 = RenderScenePoint(x: pair.$2.x + uInX * 0.08, y: pair.$2.y + uInY * 0.08, z: flightStart.z);
            cutBreakSegments.add((b1, b2));
          }

          // Build clean rectangular/polygon corner landing between this flight and next flight
          if (i < pathPoints.length - 1) {
            final pNext = pathPoints[i + 1];
            final runNext = pCurr.distanceTo(pNext);
            if (runNext > 1e-4) {
              final uOutX = (pNext.x - pCurr.x) / runNext;
              final uOutY = (pNext.y - pCurr.y) / runNext;
              final nOutX = -uOutY;
              final nOutY = uOutX;

              final landing = _buildCornerLandingPolygon(
                turnPoint: pCurr,
                uInX: uInX,
                uInY: uInY,
                nInX: nInX,
                nInY: nInY,
                uOutX: uOutX,
                uOutY: uOutY,
                nOutX: nOutX,
                nOutY: nOutY,
                halfWidth: halfWidth,
              );
              if (landing.isNotEmpty) {
                landings.add(landing);
              }
            }
          }
        }
      }
    } else {
      // Straight run fallback from bounding box
      RenderScenePoint startPt;
      RenderScenePoint endPt;
      final dx = stair.bounds.max.x - stair.bounds.min.x;
      final dy = stair.bounds.max.y - stair.bounds.min.y;
      if (dx >= dy) {
        startPt = RenderScenePoint(
          x: stair.bounds.min.x,
          y: (stair.bounds.min.y + stair.bounds.max.y) * 0.5,
          z: stair.bounds.min.z,
        );
        endPt = RenderScenePoint(
          x: stair.bounds.max.x,
          y: (stair.bounds.min.y + stair.bounds.max.y) * 0.5,
          z: stair.bounds.min.z,
        );
      } else {
        startPt = RenderScenePoint(
          x: (stair.bounds.min.x + stair.bounds.max.x) * 0.5,
          y: stair.bounds.min.y,
          z: stair.bounds.min.z,
        );
        endPt = RenderScenePoint(
          x: (stair.bounds.min.x + stair.bounds.max.x) * 0.5,
          y: stair.bounds.max.y,
          z: stair.bounds.min.z,
        );
      }

      final run = startPt.distanceTo(endPt);
      final cutIdx = hasCutPlane
          ? (treadCount * 0.45).round().clamp(2, math.max(2, treadCount - 2)).toInt()
          : -1;
      final flightGeom = _buildFlightPlanGeometry(
        start: startPt,
        end: endPt,
        run: run,
        rise: totalRise,
        stepCount: math.max(1, treadCount),
        width: width,
        cutStepIndex: cutIdx,
      );
      flights.add(flightGeom);

      if (cutIdx >= 0 && flightGeom.treadLines.length > cutIdx) {
        final pair = flightGeom.treadLines[cutIdx];
        final ux = (endPt.x - startPt.x) / (run > 1e-4 ? run : 1.0);
        final uy = (endPt.y - startPt.y) / (run > 1e-4 ? run : 1.0);
        final b1 = RenderScenePoint(x: pair.$1.x - ux * 0.08, y: pair.$1.y - uy * 0.08, z: startPt.z);
        final b2 = RenderScenePoint(x: pair.$2.x + ux * 0.08, y: pair.$2.y + uy * 0.08, z: startPt.z);
        cutBreakSegments.add((b1, b2));
      }
    }

    if (flights.isEmpty) return null;

    final fullWalkline = <RenderScenePoint>[];
    for (var i = 0; i < flights.length; i++) {
      if (i == 0) fullWalkline.add(flights[i].walklineStart);
      fullWalkline.add(flights[i].walklineEnd);
      if (i < landings.length && i + 1 < pathPoints.length) {
        fullWalkline.add(pathPoints[i + 1]);
        if (i + 1 < flights.length) {
          fullWalkline.add(flights[i + 1].walklineStart);
        }
      }
    }

    final result = _CachedStairPlanGeometry(
      flights: flights,
      landings: landings,
      fullWalkline: fullWalkline,
      cutBreakSegments: cutBreakSegments,
    );
    _stairPlanGeometryCache[stair] = result;
    return result;
  }

  _CachedStairFlightPlanGeometry _buildFlightPlanGeometry({
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double run,
    required double rise,
    required int stepCount,
    required double width,
    int cutStepIndex = -1,
  }) {
    final len = run > 1e-6 ? run : 1.0;
    final ux = (end.x - start.x) / len;
    final uy = (end.y - start.y) / len;
    final nx = -uy;
    final ny = ux;
    final halfWidth = width * 0.5;

    // 4 corners of flight outline
    final c1 = RenderScenePoint(x: start.x - nx * halfWidth, y: start.y - ny * halfWidth, z: start.z);
    final c2 = RenderScenePoint(x: start.x + nx * halfWidth, y: start.y + ny * halfWidth, z: start.z);
    final c3 = RenderScenePoint(x: end.x + nx * halfWidth, y: end.y + ny * halfWidth, z: end.z);
    final c4 = RenderScenePoint(x: end.x - nx * halfWidth, y: end.y - ny * halfWidth, z: end.z);
    final flightOutline = [c1, c2, c3, c4];

    // Tread nosing lines
    final treadLines = <(RenderScenePoint, RenderScenePoint)>[];
    final treadRun = len / stepCount;
    for (var s = 0; s <= stepCount; s++) {
      final dist = treadRun * s;
      final tx = start.x + ux * dist;
      final ty = start.y + uy * dist;
      final left = RenderScenePoint(x: tx - nx * halfWidth, y: ty - ny * halfWidth, z: start.z);
      final right = RenderScenePoint(x: tx + nx * halfWidth, y: ty + ny * halfWidth, z: start.z);
      treadLines.add((left, right));
    }

    final walklineStart = RenderScenePoint(x: start.x, y: start.y, z: start.z);
    final walklineEnd = RenderScenePoint(x: end.x, y: end.y, z: end.z);

    return _CachedStairFlightPlanGeometry(
      start: start,
      end: end,
      runMeters: run,
      riseMeters: rise,
      stepCount: stepCount,
      widthMeters: width,
      flightOutline: flightOutline,
      treadLines: treadLines,
      walklineStart: walklineStart,
      walklineEnd: walklineEnd,
      cutStepIndex: cutStepIndex,
    );
  }

  List<RenderScenePoint> _buildCornerLandingPolygon({
    required RenderScenePoint turnPoint,
    required double uInX,
    required double uInY,
    required double nInX,
    required double nInY,
    required double uOutX,
    required double uOutY,
    required double nOutX,
    required double nOutY,
    required double halfWidth,
  }) {
    final cross = uInX * uOutY - uInY * uOutX;
    final turnsLeft = cross > 0;
    final width = halfWidth * 2.0;

    if (!turnsLeft) {
      // Right turn:
      final pInner = RenderScenePoint(
        x: turnPoint.x - uInX * halfWidth - nInX * halfWidth,
        y: turnPoint.y - uInY * halfWidth - nInY * halfWidth,
        z: turnPoint.z,
      );
      final p1 = RenderScenePoint(
        x: turnPoint.x - uInX * halfWidth + nInX * halfWidth,
        y: turnPoint.y - uInY * halfWidth + nInY * halfWidth,
        z: turnPoint.z,
      );
      final pOuter = RenderScenePoint(
        x: p1.x + uInX * width,
        y: p1.y + uInY * width,
        z: turnPoint.z,
      );
      final p2 = RenderScenePoint(
        x: turnPoint.x + uOutX * halfWidth + nOutX * halfWidth,
        y: turnPoint.y + uOutY * halfWidth + nOutY * halfWidth,
        z: turnPoint.z,
      );
      return [pInner, p1, pOuter, p2];
    } else {
      // Left turn:
      final pInner = RenderScenePoint(
        x: turnPoint.x - uInX * halfWidth + nInX * halfWidth,
        y: turnPoint.y - uInY * halfWidth + nInY * halfWidth,
        z: turnPoint.z,
      );
      final p1 = RenderScenePoint(
        x: turnPoint.x - uInX * halfWidth - nInX * halfWidth,
        y: turnPoint.y - uInY * halfWidth - nInY * halfWidth,
        z: turnPoint.z,
      );
      final pOuter = RenderScenePoint(
        x: p1.x + uInX * width,
        y: p1.y + uInY * width,
        z: turnPoint.z,
      );
      final p2 = RenderScenePoint(
        x: turnPoint.x + uOutX * halfWidth - nOutX * halfWidth,
        y: turnPoint.y + uOutY * halfWidth - nOutY * halfWidth,
        z: turnPoint.z,
      );
      return [pInner, p1, pOuter, p2];
    }
  }

  void _drawDashedTreadLine(
    Canvas canvas,
    Offset p1,
    Offset p2,
    Paint paint,
  ) {
    final dx = p2.dx - p1.dx;
    final dy = p2.dy - p1.dy;
    final distance = math.sqrt(dx * dx + dy * dy);
    if (distance <= 1.0) return;
    const dashLength = 4.0;
    const gapLength = 3.0;
    final unitX = dx / distance;
    final unitY = dy / distance;
    var cursor = 0.0;
    while (cursor < distance) {
      final segEnd = math.min(cursor + dashLength, distance);
      canvas.drawLine(
        Offset(p1.dx + unitX * cursor, p1.dy + unitY * cursor),
        Offset(p1.dx + unitX * segEnd, p1.dy + unitY * segEnd),
        paint,
      );
      cursor += dashLength + gapLength;
    }
  }

  void _drawPlanStairs(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(40.0);

    for (final object in objects) {
      if (object.kindKey != 'stair') continue;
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

      final geom = _resolveStairPlanGeometry(object);
      if (geom == null) continue;

      final elementId = object.elementId?.toString();
      final isSelected = elementId != null && selectedElementIds.contains(elementId);
      final isHighlighted = elementId == highlightedElementId && highlightedElementId != null;

      final strokeColor = isSelected
          ? const Color(0xFF2563EB)
          : isHighlighted
              ? const Color(0xFFDC2626)
              : const Color(0xFF1E293B);

      final fillColor = isSelected
          ? const Color(0xFFEFF6FF)
          : const Color(0xFFF8FAFC);

      final treadColor = isSelected
          ? const Color(0xFF3B82F6)
          : const Color(0xFF475569);

      final walklineColor = isSelected
          ? const Color(0xFF1D4ED8)
          : const Color(0xFF0F172A);

      // 1. Draw landings
      for (final landing in geom.landings) {
        if (landing.length < 3) continue;
        final path = Path();
        final first = projection.project(landing.first).screen;
        path.moveTo(first.dx, first.dy);
        for (var i = 1; i < landing.length; i++) {
          final pt = projection.project(landing[i]).screen;
          path.lineTo(pt.dx, pt.dy);
        }
        path.close();

        canvas.drawPath(
          path,
          Paint()
            ..color = fillColor
            ..style = PaintingStyle.fill,
        );
        // Landing perimeter: intermediate landing is drawn dashed only if above cut plane
        final isLandingAboveCut = geom.cutBreakSegments.isNotEmpty;
        for (var i = 0; i < landing.length; i++) {
          final p1 = projection.project(landing[i]).screen;
          final p2 = projection.project(landing[(i + 1) % landing.length]).screen;
          if (isLandingAboveCut) {
            _drawDashedTreadLine(
              canvas,
              p1,
              p2,
              Paint()
                ..color = strokeColor.withValues(alpha: 0.8)
                ..style = PaintingStyle.stroke
                ..strokeWidth = isSelected ? 1.8 : 1.2,
            );
          } else {
            canvas.drawLine(
              p1,
              p2,
              Paint()
                ..color = strokeColor
                ..style = PaintingStyle.stroke
                ..strokeWidth = isSelected ? 1.8 : 1.2,
            );
          }
        }
      }

      // 2. Draw flights and treads
      for (var fIdx = 0; fIdx < geom.flights.length; fIdx++) {
        final flight = geom.flights[fIdx];
        if (flight.flightOutline.length < 4 || flight.treadLines.isEmpty) continue;

        // Draw flight background
        final outlinePath = Path();
        final p0 = projection.project(flight.flightOutline[0]).screen;
        outlinePath.moveTo(p0.dx, p0.dy);
        for (var i = 1; i < flight.flightOutline.length; i++) {
          final pt = projection.project(flight.flightOutline[i]).screen;
          outlinePath.lineTo(pt.dx, pt.dy);
        }
        outlinePath.close();

        canvas.drawPath(
          outlinePath,
          Paint()
            ..color = fillColor
            ..style = PaintingStyle.fill,
        );

        // Stringer side lines and end caps
        final solidStringerPaint = Paint()
          ..color = strokeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.0 : 1.4;

        final dashedStringerPaint = Paint()
          ..color = strokeColor.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.8 : 1.2;

        final cutIdx = flight.cutStepIndex;
        final startL = projection.project(flight.treadLines.first.$1).screen;
        final startR = projection.project(flight.treadLines.first.$2).screen;
        final endL = projection.project(flight.treadLines.last.$1).screen;
        final endR = projection.project(flight.treadLines.last.$2).screen;

        if (fIdx == 0 && cutIdx >= 0 && cutIdx < flight.treadLines.length) {
          final cutL = projection.project(flight.treadLines[cutIdx].$1).screen;
          final cutR = projection.project(flight.treadLines[cutIdx].$2).screen;

          // Start tread nosing (solid)
          canvas.drawLine(startL, startR, solidStringerPaint);

          // Left stringer: solid below cut, dashed above cut
          canvas.drawLine(startL, cutL, solidStringerPaint);
          _drawDashedTreadLine(canvas, cutL, endL, dashedStringerPaint);

          // Right stringer: solid below cut, dashed above cut
          canvas.drawLine(startR, cutR, solidStringerPaint);
          _drawDashedTreadLine(canvas, cutR, endR, dashedStringerPaint);

          // End tread (dashed)
          _drawDashedTreadLine(canvas, endL, endR, dashedStringerPaint);
        } else if (cutIdx < 0 && (fIdx == 0 || geom.cutBreakSegments.isEmpty)) {
          // Completely below cut plane or short stair (e.g. 3-step stair, porch):
          // ALL stringers and end caps are completely solid!
          canvas.drawLine(startL, startR, solidStringerPaint);
          canvas.drawLine(startL, endL, solidStringerPaint);
          canvas.drawLine(startR, endR, solidStringerPaint);
          canvas.drawLine(endL, endR, solidStringerPaint);
        } else {
          // Upper flight (completely above cut plane): dashed stringers and end caps
          _drawDashedTreadLine(canvas, startL, startR, dashedStringerPaint);
          _drawDashedTreadLine(canvas, startL, endL, dashedStringerPaint);
          _drawDashedTreadLine(canvas, startR, endR, dashedStringerPaint);
          _drawDashedTreadLine(canvas, endL, endR, dashedStringerPaint);
        }

        // Draw tread lines (nosing chiziqlari)
        final solidTreadPaint = Paint()
          ..color = treadColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1;

        final dashedTreadPaint = Paint()
          ..color = isSelected ? const Color(0x903B82F6) : const Color(0x90475569)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9;

        for (var s = 0; s < flight.treadLines.length; s++) {
          final pair = flight.treadLines[s];
          final pA = projection.project(pair.$1).screen;
          final pB = projection.project(pair.$2).screen;

          final isDashed = cutIdx >= 0 && (fIdx > 0 || s > cutIdx);
          if (!isDashed) {
            canvas.drawLine(pA, pB, solidTreadPaint);
          } else {
            _drawDashedTreadLine(canvas, pA, pB, dashedTreadPaint);
          }
        }
      }

      // 3. Draw Revit-style cut break line (kesim chizig'i)
      if (geom.cutBreakSegments.isNotEmpty) {
        final cutPaint = Paint()
          ..color = isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8;

        for (final seg in geom.cutBreakSegments) {
          final s1 = projection.project(seg.$1).screen;
          final s2 = projection.project(seg.$2).screen;
          final mid = Offset((s1.dx + s2.dx) * 0.5, (s1.dy + s2.dy) * 0.5);
          final diff = s2 - s1;
          final dist = diff.distance;
          if (dist > 1.0) {
            final u = diff / dist;
            final n = Offset(-u.dy, u.dx);

            // Clean architectural sharp zigzag
            final cutPath = Path()
              ..moveTo(s1.dx, s1.dy)
              ..lineTo(mid.dx - u.dx * 8.0, mid.dy - u.dy * 8.0)
              ..lineTo(mid.dx - u.dx * 3.0 + n.dx * 6.0, mid.dy - u.dy * 3.0 + n.dy * 6.0)
              ..lineTo(mid.dx + u.dx * 3.0 - n.dx * 6.0, mid.dy + u.dx * 3.0 - n.dy * 6.0)
              ..lineTo(mid.dx + u.dx * 8.0, mid.dy + u.dy * 8.0)
              ..lineTo(s2.dx, s2.dy);

            canvas.drawPath(cutPath, cutPaint);
          }
        }
      }

      // 4. Draw walkline (yurish chizig'i) with start circle and end arrowhead
      if (geom.fullWalkline.length >= 2) {
        final solidWalkPaint = Paint()
          ..color = walklineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3;

        final dashedWalkPaint = Paint()
          ..color = walklineColor.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1;

        final startScreen = projection.project(geom.fullWalkline.first).screen;
        final endScreen = projection.project(geom.fullWalkline.last).screen;

        // Draw start circle / dot on bottom step
        canvas.drawCircle(
          startScreen,
          3.5,
          Paint()
            ..color = walklineColor
            ..style = PaintingStyle.fill,
        );

        // Draw segments of walkline
        for (var i = 1; i < geom.fullWalkline.length; i++) {
          final pPrev = projection.project(geom.fullWalkline[i - 1]).screen;
          final pCurr = projection.project(geom.fullWalkline[i]).screen;
          if (i == 1) {
            final f0 = geom.flights.first;
            if (f0.cutStepIndex >= 0 && f0.cutStepIndex < f0.treadLines.length) {
              final midTread = f0.treadLines[f0.cutStepIndex];
              final midTreadPt = RenderScenePoint(
                x: (midTread.$1.x + midTread.$2.x) * 0.5,
                y: (midTread.$1.y + midTread.$2.y) * 0.5,
                z: midTread.$1.z,
              );
              final pCut = projection.project(midTreadPt).screen;
              canvas.drawLine(pPrev, pCut, solidWalkPaint);
              _drawDashedTreadLine(canvas, pCut, pCurr, dashedWalkPaint);
            } else {
              canvas.drawLine(pPrev, pCurr, solidWalkPaint);
            }
          } else {
            _drawDashedTreadLine(canvas, pPrev, pCurr, dashedWalkPaint);
          }
        }

        // Arrowhead at top step pointing UP
        final lastSegStart = projection.project(geom.fullWalkline[geom.fullWalkline.length - 2]).screen;
        final arrowDir = endScreen - lastSegStart;
        final arrowDist = arrowDir.distance;
        if (arrowDist > 1e-3) {
          final uArrow = arrowDir / arrowDist;
          final nArrow = Offset(-uArrow.dy, uArrow.dx);
          const arrowLen = 10.0;
          const arrowWidth = 5.5;

          final tip = endScreen;
          final leftWing = endScreen - uArrow * arrowLen + nArrow * arrowWidth;
          final rightWing = endScreen - uArrow * arrowLen - nArrow * arrowWidth;

          final arrowPath = Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(leftWing.dx, leftWing.dy)
            ..lineTo(rightWing.dx, rightWing.dy)
            ..close();

          canvas.drawPath(
            arrowPath,
            Paint()
              ..color = walklineColor
              ..style = PaintingStyle.fill,
          );

          // "UP" text label near arrow
          final upLabelPos = tip + uArrow * 6.0 + nArrow * 7.0;
          final upPainter = _getStairUpTextPainter(isSelected: isSelected);
          upPainter.paint(
            canvas,
            Offset(upLabelPos.dx - upPainter.width * 0.5, upLabelPos.dy - upPainter.height * 0.5),
          );
        }
      }
    }
  }
}

final Map<bool, TextPainter> _stairUpTextPainters = <bool, TextPainter>{};
TextPainter _getStairUpTextPainter({required bool isSelected}) {
  return _stairUpTextPainters.putIfAbsent(isSelected, () {
    return TextPainter(
      text: TextSpan(
        text: 'UP',
        style: TextStyle(
          color: isSelected ? const Color(0xFF1D4ED8) : const Color(0xFF334155),
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}
