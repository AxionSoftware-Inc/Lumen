part of 'render_scene_viewport_painter.dart';

class _CachedRoomPlanGeometry {
  const _CachedRoomPlanGeometry({
    required this.polygon,
    required this.centroid,
  });

  final List<RenderScenePoint> polygon;
  final RenderScenePoint centroid;
}

class _CachedRoomTagBadge {
  _CachedRoomTagBadge({
    required this.namePainter,
    required this.numberPainter,
    required this.areaPainter,
    this.finishPainter,
    required this.numberPillWidth,
    required this.numberPillHeight,
    required this.badgeWidth,
    required this.badgeHeight,
  });

  final TextPainter namePainter;
  final TextPainter numberPainter;
  final TextPainter? areaPainter;
  final TextPainter? finishPainter;
  final double numberPillWidth;
  final double numberPillHeight;
  final double badgeWidth;
  final double badgeHeight;
}

class _CachedWallPlanGeometry {
  const _CachedWallPlanGeometry({
    required this.start,
    required this.end,
    required this.axis,
    required this.length,
    required this.thickness,
    required this.curved,
    required this.corners,
    required this.profile,
    required this.sideLines,
    required this.layerBands,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
  final RenderScenePoint axis;
  final double length;
  final double thickness;
  final bool curved;
  final List<RenderScenePoint> corners;
  final List<_LayerProfileEntry> profile;
  final List<(RenderScenePoint, RenderScenePoint)> sideLines;
  final List<(_PlanLayerBandKey, List<RenderScenePoint>)> layerBands;
}

class _CachedOpeningPlanGeometry {
  const _CachedOpeningPlanGeometry({
    required this.cutCorners,
    required this.firstOuter,
    required this.firstInner,
    required this.secondOuter,
    required this.secondInner,
    required this.first,
    required this.second,
    required this.openEnd,
    required this.isWindow,
    required this.glassLines,
    this.sillOuterStart,
    this.sillOuterEnd,
    this.sillInnerStart,
    this.sillInnerEnd,
    this.frameRectCorners = const <List<RenderScenePoint>>[],
    this.windowCasementSashes = const <(RenderScenePoint, RenderScenePoint)>[],
    this.windowCasementArcs = const <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[],
  });

  final List<RenderScenePoint> cutCorners;
  final RenderScenePoint firstOuter;
  final RenderScenePoint firstInner;
  final RenderScenePoint secondOuter;
  final RenderScenePoint secondInner;
  final RenderScenePoint first;
  final RenderScenePoint second;
  final RenderScenePoint openEnd;
  final bool isWindow;
  final List<(RenderScenePoint, RenderScenePoint)> glassLines;
  final RenderScenePoint? sillOuterStart;
  final RenderScenePoint? sillOuterEnd;
  final RenderScenePoint? sillInnerStart;
  final RenderScenePoint? sillInnerEnd;
  final List<List<RenderScenePoint>> frameRectCorners;
  final List<(RenderScenePoint, RenderScenePoint)> windowCasementSashes;
  final List<(RenderScenePoint, RenderScenePoint, RenderScenePoint)> windowCasementArcs;
}

class _CachedStairFlightPlanGeometry {
  const _CachedStairFlightPlanGeometry({
    required this.start,
    required this.end,
    required this.runMeters,
    required this.riseMeters,
    required this.stepCount,
    required this.widthMeters,
    required this.flightOutline,
    required this.treadLines,
    required this.walklineStart,
    required this.walklineEnd,
    this.cutStepIndex = -1,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
  final double runMeters;
  final double riseMeters;
  final int stepCount;
  final double widthMeters;
  final List<RenderScenePoint> flightOutline;
  final List<(RenderScenePoint, RenderScenePoint)> treadLines;
  final RenderScenePoint walklineStart;
  final RenderScenePoint walklineEnd;
  final int cutStepIndex;
}

class _CachedStairPlanGeometry {
  const _CachedStairPlanGeometry({
    required this.flights,
    required this.landings,
    required this.fullWalkline,
    required this.cutBreakSegments,
  });

  final List<_CachedStairFlightPlanGeometry> flights;
  final List<List<RenderScenePoint>> landings;
  final List<RenderScenePoint> fullWalkline;
  final List<(RenderScenePoint, RenderScenePoint)> cutBreakSegments;
}

final Expando<_CachedRoomPlanGeometry> _roomPlanGeometryCache =
    Expando<_CachedRoomPlanGeometry>('roomPlanGeometryCache');

final Expando<Map<bool, _CachedRoomTagBadge>> _roomTagBadgeCache =
    Expando<Map<bool, _CachedRoomTagBadge>>('roomTagBadgeCache');

final Expando<List<RenderSceneObject>> _detectedPlanRoomsCache =
    Expando<List<RenderSceneObject>>('detectedPlanRoomsCache');

final Expando<_CachedWallPlanGeometry> _wallPlanGeometryCache =
    Expando<_CachedWallPlanGeometry>('wallPlanGeometryCache');

final Expando<_CachedOpeningPlanGeometry> _openingPlanGeometryCache =
    Expando<_CachedOpeningPlanGeometry>('openingPlanGeometryCache');

final Expando<_CachedStairPlanGeometry> _stairPlanGeometryCache =
    Expando<_CachedStairPlanGeometry>('stairPlanGeometryCache');

final Expando<List<RenderScenePoint>> _floorFootprintCache =
    Expando<List<RenderScenePoint>>('floorFootprintCache');

final Expando<List<FamilyPlanSymbolPath>> _familyPlanSymbolCache =
    Expando<List<FamilyPlanSymbolPath>>('familyPlanSymbolCache');

final Expando<List<RenderScenePoint>> _authoritativeWallFootprintCache =
    Expando<List<RenderScenePoint>>('authoritativeWallFootprintCache');

class _CachedWallPlanTopology {
  const _CachedWallPlanTopology({
    required this.seamSegments,
  });

  final List<(RenderScenePoint, RenderScenePoint)> seamSegments;
}

final Expando<Map<int?, _CachedWallPlanTopology>> _wallPlanTopologyCache =
    Expando<Map<int?, _CachedWallPlanTopology>>('wallPlanTopologyCache');

_CachedWallPlanTopology _resolveWallPlanTopology(
  RenderScene scene,
  int? levelId,
  List<_PlanWallFootprint> footprints,
) {
  final perLevel = _wallPlanTopologyCache[scene] ??= <int?, _CachedWallPlanTopology>{};
  final cached = perLevel[levelId];
  if (cached != null) return cached;

  final seamSegments = <(RenderScenePoint, RenderScenePoint)>[];

  double pointDistToSegment(RenderScenePoint p, RenderScenePoint a, RenderScenePoint b) {
    final abX = b.x - a.x;
    final abY = b.y - a.y;
    final lenSq = abX * abX + abY * abY;
    if (lenSq < 1e-6) return p.distanceTo(a);
    final t = math.max(0.0, math.min(1.0, ((p.x - a.x) * abX + (p.y - a.y) * abY) / lenSq));
    final projX = a.x + t * abX;
    final projY = a.y + t * abY;
    final dx = p.x - projX;
    final dy = p.y - projY;
    return math.sqrt(dx * dx + dy * dy);
  }

  for (var i = 0; i < footprints.length; i++) {
    final geomI = footprints[i].geometry;
    if (geomI.corners.length < 4) continue;

    var startJoined = false;
    var endJoined = false;

    for (var j = 0; j < footprints.length; j++) {
      if (i == j) continue;
      final geomJ = footprints[j].geometry;
      final tolerance = (geomJ.thickness * 0.5) + 0.35;

      if (!startJoined && pointDistToSegment(geomI.start, geomJ.start, geomJ.end) <= tolerance) {
        startJoined = true;
      }
      if (!endJoined && pointDistToSegment(geomI.end, geomJ.start, geomJ.end) <= tolerance) {
        endJoined = true;
      }

      // Cross-intersection seam lines
      if (i < j) {
        final ab = geomI.end - geomI.start;
        final cd = geomJ.end - geomJ.start;
        final cross = ab.x * cd.y - ab.y * cd.x;
        if (cross.abs() > 1e-5) {
          final qpx = geomJ.start.x - geomI.start.x;
          final qpy = geomJ.start.y - geomI.start.y;
          final t = (qpx * cd.y - qpy * cd.x) / cross;
          final u = (qpx * ab.y - qpy * ab.x) / cross;
          if (t > 0.05 && t < 0.95 && u > 0.05 && u < 0.95) {
            final intPt = RenderScenePoint(
              x: geomI.start.x + t * ab.x,
              y: geomI.start.y + t * ab.y,
              z: geomI.start.z,
            );
            final abLen = ab.distanceTo(RenderScenePoint.zero());
            final cdLen = cd.distanceTo(RenderScenePoint.zero());
            if (abLen > 1e-4 && cdLen > 1e-4) {
              final nA = RenderScenePoint(
                x: -ab.y / abLen * geomI.thickness * 0.5,
                y: ab.x / abLen * geomI.thickness * 0.5,
                z: 0,
              );
              final nB = RenderScenePoint(
                x: -cd.y / cdLen * geomJ.thickness * 0.5,
                y: cd.x / cdLen * geomJ.thickness * 0.5,
                z: 0,
              );
              seamSegments.add((intPt + nA - nB, intPt + nA + nB));
              seamSegments.add((intPt - nA - nB, intPt - nA + nB));
            }
          }
        }
      }
    }

    if (startJoined) {
      seamSegments.add((geomI.corners[3], geomI.corners[0]));
    }
    if (endJoined) {
      seamSegments.add((geomI.corners[1], geomI.corners[2]));
    }
  }

  final result = _CachedWallPlanTopology(seamSegments: seamSegments);
  perLevel[levelId] = result;
  return result;
}

final Map<String, TextPainter> _sectionGuideTextPainters = <String, TextPainter>{};
TextPainter _getSectionGuideTextPainter(String symbol) {
  return _sectionGuideTextPainters.putIfAbsent(symbol, () {
    return TextPainter(
      text: TextSpan(
        text: symbol,
        style: const TextStyle(
          color: Color(0xFF0369A1),
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

final Map<String, TextPainter> _elevationCalloutTextPainters = <String, TextPainter>{};
TextPainter _getElevationCalloutTextPainter(String label) {
  return _elevationCalloutTextPainters.putIfAbsent(label, () {
    return TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Color(0xFF0F766E),
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

final Map<String, TextPainter> _openingTagTextPainters = <String, TextPainter>{};
TextPainter _getOpeningTagTextPainter(
  String text, {
  required bool isDoor,
  required bool isSelected,
}) {
  final key = '${isDoor ? "D" : "W"}_${text}_$isSelected';
  return _openingTagTextPainters.putIfAbsent(key, () {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: isSelected
              ? const Color(0xFF1D4ED8)
              : (isDoor ? const Color(0xFF0F766E) : const Color(0xFF0284C7)),
          fontSize: 9.0,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

final Map<String, TextPainter> _gridTextPainters = <String, TextPainter>{};
TextPainter _getGridTextPainter(String tag) {
  return _gridTextPainters.putIfAbsent(tag, () {
    return TextPainter(
      text: TextSpan(
        text: tag,
        style: const TextStyle(
          color: Color(0xFF0F172A),
          fontSize: 10.0,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

final Map<String, TextPainter> _gridDimTextPainters = <String, TextPainter>{};
TextPainter _getGridDimTextPainter(String text) {
  return _gridDimTextPainters.putIfAbsent(text, () {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Color(0xFF334155),
          fontSize: 8.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  });
}

mixin _FallbackScenePlanPainterMixin {
  RenderScene get scene;
  Set<String> get selectedElementIds;
  String? get highlightedElementId;
  int? get selectedLevelId;
  RenderSceneDisplayStyle get displayStyle;
  ObjectStyleRegistry? get effectiveStyleRegistry;
  List<_OutlineSegment> _buildProjectedBoundsRectOutlineSegments(
    RenderSceneBounds bounds,
    RenderSceneProjection projection,
  );
  Color _materialColor(String value);
  Color _floorSurfaceColor(RenderSceneObject object);
  RenderSceneObjectMoveDraft? get draftObjectMove;
  ProjectUnitSettings get units;
  ViewerAppSettings get settings;
  RenderSceneInteractionMode get interactionMode;
  RenderSceneSurfaceDraft? get draftSurface;
  bool get shadowsEnabled;

  _CachedRoomPlanGeometry? _resolveRoomPlanGeometry(RenderSceneObject room) {
    final cached = _roomPlanGeometryCache[room];
    if (cached != null) return cached;

    var polygon = RenderSceneEditor.roomBoundaryPolygon(scene, room);
    if ((polygon == null || polygon.length < 3) && room.mesh.positions.length >= 3) {
      final pts = <RenderScenePoint>[];
      for (final p in room.mesh.positions) {
        if (!pts.any((existing) => (existing.x - p.x).abs() < 1e-4 && (existing.y - p.y).abs() < 1e-4)) {
          pts.add(p);
        }
      }
      if (pts.length >= 3) polygon = pts;
    }
    if (polygon == null || polygon.length < 3) {
      if (room.bounds.width > 0.2 && room.bounds.depth > 0.2) {
        polygon = [
          RenderScenePoint(x: room.bounds.min.x, y: room.bounds.min.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.max.x, y: room.bounds.min.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.max.x, y: room.bounds.max.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.min.x, y: room.bounds.max.y, z: room.bounds.min.z),
        ];
      }
    }
    if (polygon == null || polygon.length < 3) return null;

    var sumA = 0.0;
    var sumX = 0.0;
    var sumY = 0.0;
    for (var i = 0; i < polygon.length; i++) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      final factor = (a.x * b.y) - (b.x * a.y);
      sumA += factor;
      sumX += (a.x + b.x) * factor;
      sumY += (a.y + b.y) * factor;
    }
    final double cx;
    final double cy;
    if (sumA.abs() > 1e-6) {
      cx = sumX / (3.0 * sumA);
      cy = sumY / (3.0 * sumA);
    } else {
      cx = room.bounds.center.x;
      cy = room.bounds.center.y;
    }

    final centroid = RenderScenePoint(x: cx, y: cy, z: room.bounds.min.z);
    final result = _CachedRoomPlanGeometry(polygon: polygon, centroid: centroid);
    _roomPlanGeometryCache[room] = result;
    return result;
  }

  _CachedRoomTagBadge _resolveRoomTagBadge(
    RenderSceneObject room,
    bool isSelected,
  ) {
    var map = _roomTagBadgeCache[room];
    if (map == null) {
      map = <bool, _CachedRoomTagBadge>{};
      _roomTagBadgeCache[room] = map;
    }
    final cached = map[isSelected];
    if (cached != null) return cached;

    final params = RoomElementParameters.fromObject(room);
    final roomName = params.name.isNotEmpty ? params.name : 'Xona';
    final roomNumber = params.number.isNotEmpty
        ? params.number
        : '${room.elementId ?? ''}';
    final areaM2 = params.areaSquareMeters;
    final areaStr = areaM2 != null && areaM2 > 0 ? '${areaM2.toStringAsFixed(1)} m²' : '';
    final finishStr = room.metadata['floor_finish']?.toString() ??
        room.metadata['finish']?.toString() ??
        '';

    final numberSpan = TextSpan(
      text: roomNumber,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w800,
        color: isSelected ? const Color(0xFF1E3A8A) : const Color(0xFF0369A1),
      ),
    );
    final numberPainter = TextPainter(
      text: numberSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    final nameSpan = TextSpan(
      text: roomName,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.bold,
        color: isSelected
            ? const Color(0xFF1D4ED8)
            : const Color(0xFF0F172A),
      ),
    );
    final namePainter = TextPainter(
      text: nameSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    TextPainter? areaPainter;
    if (areaStr.isNotEmpty) {
      final areaSpan = TextSpan(
        text: areaStr,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0284C7),
        ),
      );
      areaPainter = TextPainter(
        text: areaSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    TextPainter? finishPainter;
    if (finishStr.isNotEmpty) {
      final finishSpan = TextSpan(
        text: finishStr,
        style: const TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w500,
          color: Color(0xFF64748B),
        ),
      );
      finishPainter = TextPainter(
        text: finishSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    final numberPillWidth = numberPainter.width + 12.0;
    final numberPillHeight = numberPainter.height + 4.0;

    final maxContentWidth = math.max(
      namePainter.width,
      math.max(
        numberPillWidth,
        math.max(areaPainter?.width ?? 0.0, finishPainter?.width ?? 0.0),
      ),
    );

    const paddingH = 9.0;
    const paddingV = 7.0;
    final badgeWidth = math.max(maxContentWidth + paddingH * 2.0, 68.0);
    final totalHeight = numberPillHeight +
        4.0 +
        namePainter.height +
        (areaPainter != null ? areaPainter.height + 6.0 : 0.0) +
        (finishPainter != null ? finishPainter.height + 3.0 : 0.0) +
        paddingV * 2.0;

    final badge = _CachedRoomTagBadge(
      namePainter: namePainter,
      numberPainter: numberPainter,
      areaPainter: areaPainter,
      finishPainter: finishPainter,
      numberPillWidth: numberPillWidth,
      numberPillHeight: numberPillHeight,
      badgeWidth: badgeWidth,
      badgeHeight: totalHeight,
    );
    map[isSelected] = badge;
    return badge;
  }

  Iterable<RenderSceneObject> _effectivePlanRooms(Iterable<RenderSceneObject> objects) {
    final direct = objects.where((object) => object.kindKey == 'room').toList();
    if (direct.isNotEmpty) return direct;
    final cached = _detectedPlanRoomsCache[scene];
    if (cached != null) return cached;
    final detected = RenderSceneEditor.detectRooms(scene)
        .objects
        .where((object) => object.kindKey == 'room')
        .toList(growable: false);
    _detectedPlanRoomsCache[scene] = detected;
    return detected;
  }

  void _drawPlanRooms(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    for (final object in _effectivePlanRooms(objects)) {
      if (selectedLevelId != null && object.levelId != selectedLevelId) {
        continue;
      }

      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      if (!Rect.fromPoints(pMin, pMax).overlaps(visibleBounds)) continue;

      final geometry = _resolveRoomPlanGeometry(object);
      if (geometry == null || geometry.polygon.length < 3) continue;

      final screenPoints = geometry.polygon
          .map((p) => projection.project(p).screen)
          .toList(growable: false);
      if (screenPoints.length < 3) continue;

      final path = Path()..moveTo(screenPoints[0].dx, screenPoints[0].dy);
      for (var i = 1; i < screenPoints.length; i++) {
        path.lineTo(screenPoints[i].dx, screenPoints[i].dy);
      }
      path.close();

      final idStr = object.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;

      // 1. Fill and outline colors
      final Color fillColor;
      final Color strokeColor;
      final double strokeWidth;
      if (isSelected) {
        fillColor = const Color(0xFF2563EB).withValues(alpha: 0.22);
        strokeColor = const Color(0xFF2563EB);
        strokeWidth = 2.0;
      } else if (isHighlighted) {
        fillColor = const Color(0xFFDC2626).withValues(alpha: 0.22);
        strokeColor = const Color(0xFFDC2626);
        strokeWidth = 2.0;
      } else {
        fillColor = const Color(0xFF0284C7).withValues(alpha: 0.08);
        strokeColor = const Color(0xFF0284C7).withValues(alpha: 0.35);
        strokeWidth = 1.0;
      }

      // Draw Room Fill
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = fillColor,
      );

      // Draw Room Boundary Outline
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..color = strokeColor,
      );

      // 2. Revit-style clipped "X" reference crosshair
      final bounds = path.getBounds();
      if (bounds.width > 12 && bounds.height > 12) {
        canvas.save();
        canvas.clipPath(path);
        final crossPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.4 : 0.8
          ..color = isSelected
              ? const Color(0xFF2563EB).withValues(alpha: 0.55)
              : isHighlighted
                  ? const Color(0xFFDC2626).withValues(alpha: 0.55)
                  : const Color(0xFF0284C7).withValues(alpha: 0.22);

        canvas.drawLine(
          Offset(bounds.left, bounds.top),
          Offset(bounds.right, bounds.bottom),
          crossPaint,
        );
        canvas.drawLine(
          Offset(bounds.left, bounds.bottom),
          Offset(bounds.right, bounds.top),
          crossPaint,
        );
        canvas.restore();
      }
    }
  }

  void _drawPlanRoomTags(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    for (final object in _effectivePlanRooms(objects)) {
      if (selectedLevelId != null && object.levelId != selectedLevelId) {
        continue;
      }

      final pMin = projection.project(RenderScenePoint(
        x: object.bounds.min.x,
        y: object.bounds.min.y,
        z: object.bounds.min.z,
      )).screen;
      final pMax = projection.project(RenderScenePoint(
        x: object.bounds.max.x,
        y: object.bounds.max.y,
        z: object.bounds.min.z,
      )).screen;
      if (!Rect.fromPoints(pMin, pMax).overlaps(visibleBounds)) continue;
      if ((pMax.dx - pMin.dx).abs() < 24.0 ||
          (pMax.dy - pMin.dy).abs() < 24.0) {
        continue;
      }

      final geometry = _resolveRoomPlanGeometry(object);
      if (geometry == null || geometry.polygon.length < 3) continue;

      final centerScreen = projection.project(geometry.centroid).screen;

      final idStr = object.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;

      final badge = _resolveRoomTagBadge(object, isSelected);

      final badgeBorderColor = isSelected
          ? const Color(0xFF2563EB)
          : isHighlighted
              ? const Color(0xFFDC2626)
              : const Color(0xFF94A3B8);

      final badgeBgColor = isSelected
          ? const Color(0xFFEFF6FF)
          : const Color(0xF8FFFFFF);

      final badgeRect = Rect.fromCenter(
        center: centerScreen,
        width: badge.badgeWidth,
        height: badge.badgeHeight,
      );

      // Subtle drop shadow
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect.shift(const Offset(0, 1.5)), const Radius.circular(6)),
        Paint()..color = const Color(0x18000000),
      );

      // Card Background
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = badgeBgColor,
      );

      // Card Border
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.8 : 1.0
          ..color = badgeBorderColor,
      );

      var yOffset = badgeRect.top + 6.0;

      // 1. Room Number Pill at top
      final pillRect = Rect.fromCenter(
        center: Offset(badgeRect.center.dx, yOffset + badge.numberPillHeight * 0.5),
        width: badge.numberPillWidth,
        height: badge.numberPillHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(10)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = isSelected ? const Color(0xFFDBEAFE) : const Color(0xFFE0F2FE),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(10)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = isSelected ? const Color(0xFF93C5FD) : const Color(0xFFBAE6FD),
      );
      badge.numberPainter.paint(
        canvas,
        Offset(badgeRect.center.dx - badge.numberPainter.width * 0.5, yOffset + 2.0),
      );
      yOffset += badge.numberPillHeight + 4.0;

      // 2. Room Name
      badge.namePainter.paint(
        canvas,
        Offset(badgeRect.center.dx - badge.namePainter.width * 0.5, yOffset),
      );
      yOffset += badge.namePainter.height + 3.0;

      // 3. Divider Line
      if (badge.areaPainter != null) {
        canvas.drawLine(
          Offset(badgeRect.left + 8.0, yOffset),
          Offset(badgeRect.right - 8.0, yOffset),
          Paint()
            ..color = const Color(0xFFE2E8F0)
            ..strokeWidth = 0.8,
        );
        yOffset += 3.0;

        // 4. Area
        badge.areaPainter!.paint(
          canvas,
          Offset(badgeRect.center.dx - badge.areaPainter!.width * 0.5, yOffset),
        );
        yOffset += badge.areaPainter!.height + 2.0;
      }

      // 5. Floor Finish (optional)
      if (badge.finishPainter != null) {
        badge.finishPainter!.paint(
          canvas,
          Offset(badgeRect.center.dx - badge.finishPainter!.width * 0.5, yOffset),
        );
      }
    }
  }

  void _drawPlanUnderlays(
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

  bool _isFamilyPlanObject(RenderSceneObject object) {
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

  void _drawPlanFamilySymbols(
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

      if (_isFamilyPlanObject(object)) {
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
      if (width > 0.05 && depth > 0.05) {
        svg = FamilyPlanSymbolGenerator.svgForDimensions(
          width: width,
          depth: depth,
          name: name,
          category: _familyCategoryForKind(object.kindKey),
          detailLevel: isCoarseLod
              ? FamilyPlanDetailLevel.coarse
              : FamilyPlanDetailLevel.fine,
        );
      }
    }

    final symbols = svg is String && svg.isNotEmpty
        ? (_familyPlanSymbolCache[object] ??= FamilyPlanSymbolPath.parse(svg))
        : const <FamilyPlanSymbolPath>[];
    if (symbols.isNotEmpty) {
      final symbolList = isCoarseLod && symbols.length > 1
          ? symbols.take(1)
          : symbols;
      for (final symbol in symbolList) {
        final path = Path();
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
          if (command.kind == 'M') {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        if (symbol.isClosed) {
          if (shadowsEnabled && displayStyle != RenderSceneDisplayStyle.wireframe) {
            final fOffset = (projection.planCamera.zoom * 0.08).clamp(2.0, 6.0);
            canvas.save();
            canvas.translate(fOffset, fOffset);
            canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.fill
                ..color = const Color(0x14000000)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
            );
            canvas.restore();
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

  List<RenderScenePoint> _authoritativeWallFootprint(
    RenderSceneObject wall,
  ) {
    final cached = _authoritativeWallFootprintCache[wall];
    if (cached != null) return cached;

    final raw =
        wall.metadata['profile_corners'] ?? wall.metadata['profileCorners'];
    if (raw is List) {
      final points = raw
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .where((point) => point.x.isFinite && point.y.isFinite)
          .toList(growable: false);
      if (points.length >= 3) {
        _authoritativeWallFootprintCache[wall] = points;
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
        _authoritativeWallFootprintCache[wall] = points;
        return points;
      }
    }
    const empty = <RenderScenePoint>[];
    _authoritativeWallFootprintCache[wall] = empty;
    return empty;
  }

  List<RenderScenePoint> _surfaceFootprint(RenderSceneObject object) {
    final cached = _floorFootprintCache[object];
    if (cached != null) return cached;

    final raw = object.metadata['footprint_points'];
    if (raw is List) {
      final points = raw
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (points.length >= 3) {
        _floorFootprintCache[object] = points;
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
        _floorFootprintCache[object] = points;
        return points;
      }
    }
    final fallback = <RenderScenePoint>[
      RenderScenePoint(x: object.bounds.min.x, y: object.bounds.min.y, z: 0.0),
      RenderScenePoint(x: object.bounds.max.x, y: object.bounds.min.y, z: 0.0),
      RenderScenePoint(x: object.bounds.max.x, y: object.bounds.max.y, z: 0.0),
      RenderScenePoint(x: object.bounds.min.x, y: object.bounds.max.y, z: 0.0),
    ];
    _floorFootprintCache[object] = fallback;
    return fallback;
  }

  Path _projectedSurfacePath(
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

  void _drawFloorSurfacePatterns(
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
      final footprintPath = _projectedSurfacePath(floor, projection);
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
          : _floorSurfaceColor(floor).withValues(alpha: 0.34);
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

  void _drawCustomElementPatterns(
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

      final footprintPath = _projectedSurfacePath(object, projection);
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

  void _drawSectionLayerSeparators(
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
      _drawHatchPattern(
        canvas,
        Path()..addRect(rect),
        rect,
        layerIndex,
        const Color(0xFF475569).withValues(alpha: 0.18),
      );
      for (final segment in _buildProjectedBoundsRectOutlineSegments(
        wall.bounds,
        projection,
      )) {
        canvas.drawLine(segment.a, segment.b, paint);
      }
    }
  }

  void _drawRoofSlopeLines(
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

  _CachedWallPlanGeometry? _resolveWallPlanGeometry(RenderSceneObject wall) {
    final cached = _wallPlanGeometryCache[wall];
    if (cached != null) return cached;

    final start = RenderSceneEditor.wallStartPoint(wall);
    final end = RenderSceneEditor.wallEndPoint(wall);
    final thickness = RenderSceneEditor.wallThickness(wall);
    if (start == null || end == null || thickness == null) return null;
    final centerline = RenderSceneEditor.wallCenterlinePoints(wall);
    if (centerline.length < 2) return null;
    final axis = end - start;
    var length = 0.0;
    for (var index = 0; index + 1 < centerline.length; index += 1) {
      length += (centerline[index + 1] - centerline[index])
          .distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) {
      length = axis.distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) return null;

    final half = thickness * 0.5;
    final authoritativeCorners = _authoritativeWallFootprint(wall);
    final curved =
        wall.metadata['curve_kind'] == 'arc' || centerline.length > 2;
    final corners = <RenderScenePoint>[];
    if (authoritativeCorners.length >= 3) {
      // The core has already resolved curved/straight mixed caps and tees.
      // Use that same polygon in the fallback painter so a renderer switch
      // cannot reintroduce a chord, a raw rectangle or a different join.
      corners.addAll(authoritativeCorners);
    } else if (curved) {
      final outside = <RenderScenePoint>[];
      final inside = <RenderScenePoint>[];
      for (var index = 0; index < centerline.length; index += 1) {
        final previous =
            index == 0 ? centerline[index] : centerline[index - 1];
        final next = index == centerline.length - 1
            ? centerline[index]
            : centerline[index + 1];
        final tangent = next - previous;
        final tangentLength = tangent.distanceTo(RenderScenePoint.zero());
        if (tangentLength <= 1e-8) continue;
        final normal = RenderScenePoint(
          x: -tangent.y / tangentLength * half,
          y: tangent.x / tangentLength * half,
          z: 0,
        );
        outside.add(centerline[index] + normal);
        inside.add(centerline[index] - normal);
      }
      if (outside.length < 2 || inside.length != outside.length) return null;
      corners.addAll(outside);
      corners.addAll(inside.reversed);
    } else {
      final normal = RenderScenePoint(
        x: -axis.y / length * half,
        y: axis.x / length * half,
        z: 0,
      );
      corners.addAll(<RenderScenePoint>[
        start + normal,
        end + normal,
        end - normal,
        start - normal,
      ]);
    }

    final profile = _parseLayerProfile(wall.metadata['layer_profile']);

    final layerBands = <(_PlanLayerBandKey, List<RenderScenePoint>)>[];
    if (!curved && profile.isNotEmpty) {
      final profileThickness = profile.fold<double>(
        0.0,
        (sum, layer) => sum + layer.thicknessMeters,
      );
      if (profileThickness > 1e-8) {
        final normalUnit = RenderScenePoint(
          x: -axis.y / length,
          y: axis.x / length,
          z: 0,
        );
        var offset = -half;
        for (var layerIndex = 0; layerIndex < profile.length; layerIndex += 1) {
          final layer = profile[layerIndex];
          final previousOffset = offset;
          offset +=
              (layer.thicknessMeters / profileThickness) * thickness;
          final layerStart = start +
              RenderScenePoint(
                x: normalUnit.x * previousOffset,
                y: normalUnit.y * previousOffset,
                z: 0,
              );
          final layerEnd = end +
              RenderScenePoint(
                x: normalUnit.x * previousOffset,
                y: normalUnit.y * previousOffset,
                z: 0,
              );
          final nextStart = start +
              RenderScenePoint(
                x: normalUnit.x * offset,
                y: normalUnit.y * offset,
                z: 0,
              );
          final nextEnd = end +
              RenderScenePoint(
                x: normalUnit.x * offset,
                y: normalUnit.y * offset,
                z: 0,
              );
          final key = _PlanLayerBandKey(
            materialId: layer.materialId,
            layerIndex: layerIndex,
            layerCount: profile.length,
          );
          layerBands.add((
            key,
            <RenderScenePoint>[layerStart, layerEnd, nextEnd, nextStart],
          ));
        }
      }
    }

    final sideLines = <(RenderScenePoint, RenderScenePoint)>[];
    if (!curved) {
      final axisUnit = axis.scale(1.0 / length);
      final normalUnit = RenderScenePoint(
        x: -axisUnit.y,
        y: axisUnit.x,
        z: 0,
      );
      final endInset = math.min(
        length * 0.08,
        math.max(thickness * 1.25, 0.08),
      );
      if (length > endInset * 2.0) {
        for (final side in <double>[-1.0, 1.0]) {
          final edgeStart = start +
              normalUnit.scale(thickness * 0.5 * side) +
              axisUnit.scale(endInset);
          final edgeEnd = end +
              normalUnit.scale(thickness * 0.5 * side) -
              axisUnit.scale(endInset);
          sideLines.add((edgeStart, edgeEnd));
        }
      }
    }

    final result = _CachedWallPlanGeometry(
      start: start,
      end: end,
      axis: axis,
      length: length,
      thickness: thickness,
      curved: curved,
      corners: corners,
      profile: profile,
      sideLines: sideLines,
      layerBands: layerBands,
    );
    _wallPlanGeometryCache[wall] = result;
    return result;
  }

  void _drawPlanWallFootprints(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final footprints = <_PlanWallFootprint>[];
    for (final wall in objects) {
      if (wall.kindKey != 'wall') continue;
      if (selectedLevelId != null &&
          wall.levelId != null &&
          wall.levelId != selectedLevelId) {
        continue;
      }
      final geom = _resolveWallPlanGeometry(wall);
      if (geom == null || geom.corners.isEmpty) continue;

      final screen = geom.corners
          .map((point) => projection.project(point).screen)
          .toList(growable: false);
      if (screen.isEmpty) continue;

      final id = wall.elementId?.toString();
      final selected = id != null && selectedElementIds.contains(id);
      final highlighted = id != null && id == highlightedElementId;
      final path = Path()..moveTo(screen.first.dx, screen.first.dy);
      for (final point in screen.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      footprints.add(
        _PlanWallFootprint(
          path: path,
          geometry: geom,
          selected: selected,
          highlighted: highlighted,
          elementId: id,
          wall: wall,
        ),
      );
    }
    if (footprints.isEmpty) return;

    // A floor plan is one horizontal cut through the wall network, not a
    // stack of independent wall rectangles. Unioning the cut footprints
    // removes doubled outlines, square end caps and protruding corners at
    // miter, tee and cross joins while preserving the semantic wall objects
    // used for picking and editing.
    final joinedWallPath = _unionPaths(
      footprints.map((footprint) => footprint.path),
    );

    // Revit-style 2D floor plan directional ambient shadows:
    // When shadows are enabled in floor plans, cut walls cast soft directional
    // shadows (Azimuth 135 deg: Top-Left to Bottom-Right) onto floors and ground.
    if (shadowsEnabled && displayStyle != RenderSceneDisplayStyle.wireframe) {
      final zoom = projection.planCamera.zoom;
      final shadowOffset = (zoom * 0.22).clamp(4.0, 20.0);
      final dx = shadowOffset;
      final dy = shadowOffset;

      // 1. Soft penumbra falloff
      canvas.save();
      canvas.translate(dx, dy);
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0x16000000)
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            (shadowOffset * 0.45).clamp(3.0, 7.0),
          ),
      );
      canvas.restore();

      // 2. Intermediate directional shadow body
      canvas.save();
      canvas.translate(dx * 0.60, dy * 0.60);
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0x20000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.restore();

      // 3. Contact edge near wall base
      canvas.save();
      canvas.translate(dx * 0.25, dy * 0.25);
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0x2A000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.0),
      );
      canvas.restore();

      // Solid background underlay prevents shadow from darkening wall interior
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xFFFFFFFF),
      );
    }

    const wallColor = Color(0xFF334155);
    final wallFillAlpha =
        displayStyle == RenderSceneDisplayStyle.solid ? 1.0 : 0.28;
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.fill
        ..color = wallColor.withValues(alpha: wallFillAlpha),
    );

    if (settings.wallCutPattern == 'diagonal') {
      canvas.save();
      canvas.clipPath(joinedWallPath);
      _drawHatchPattern(
        canvas,
        joinedWallPath,
        joinedWallPath.getBounds(),
        1,
        wallColor.withValues(alpha: 0.35),
      );
      canvas.restore();
    }

    // Render individual wall custom styles (material color and hatch patterns)
    for (final footprint in footprints) {
      var style = effectiveStyleRegistry?.getEffectiveStyle(
        elementId: footprint.elementId,
        kindKey: 'wall',
      );
      if (style == null || (!style.hasPattern && style.fillColor == null)) {
        final patternName = footprint.wall?.metadata['pattern_type']?.toString();
        if (patternName != null && patternName.isNotEmpty) {
          final patternType = ArchitecturalPatternType.values.where(
            (p) => p.name.toLowerCase() == patternName.toLowerCase(),
          ).firstOrNull;
          if (patternType != null && patternType != ArchitecturalPatternType.none) {
            final colorHex = footprint.wall?.metadata['material_color']?.toString();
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
      if (style != null && (style.fillColor != null || style.hasPattern)) {
        final wallMin = footprint.wall?.bounds.min;
        final anchor = wallMin != null
            ? projection.project(RenderScenePoint(x: wallMin.x, y: wallMin.y, z: 0.0)).screen
            : footprint.path.getBounds().topLeft;
        const ArchitecturalPatternRasterizer().drawStyledSurface(
          canvas: canvas,
          path: footprint.path,
          style: style,
          zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
          anchor: anchor,
        );
      }
    }

    // Keep assembly geometry semantic and lightweight. Layer strips from
    // touching walls are unioned before paint, so their hatches continue
    // through corners instead of drawing a rectangular cap for every wall.
    // Skip expensive multi-pass layer hatch fills unless zoomed in close enough (> 16px screen thickness)
    final zoom = projection.planCamera.zoom;
    if (footprints.length <= 1500) {
      final layerBands = <_PlanLayerBandKey, List<Path>>{};
      for (final footprint in footprints) {
        if (footprint.elementId != null &&
            ((effectiveStyleRegistry?.hasCustomStyle(footprint.elementId!) ?? false) ||
                footprint.wall?.metadata['pattern_type'] != null)) {
          continue; // Don't overwrite the custom material pattern with default layer hatch
        }
        final geom = footprint.geometry;
        if (geom.curved || geom.layerBands.isEmpty) continue;
        if (geom.thickness * zoom < 16.0) continue;

        for (final band in geom.layerBands) {
          final pts = band.$2;
          final p0 = projection.project(pts[0]).screen;
          final p1 = projection.project(pts[1]).screen;
          final p2 = projection.project(pts[2]).screen;
          final p3 = projection.project(pts[3]).screen;
          final layerPath = Path()
            ..moveTo(p0.dx, p0.dy)
            ..lineTo(p1.dx, p1.dy)
            ..lineTo(p2.dx, p2.dy)
            ..lineTo(p3.dx, p3.dy)
            ..close();
          layerBands.putIfAbsent(band.$1, () => <Path>[]).add(layerPath);
        }
      }

      if (layerBands.isNotEmpty) {
        final orderedBands = layerBands.entries.toList(growable: false)
          ..sort((a, b) => a.key.layerIndex.compareTo(b.key.layerIndex));
        for (final entry in orderedBands) {
          final bandPath = _unionPaths(entry.value);
          final layerColor =
              _materialColorForId(entry.key.materialId) ?? wallColor;
          canvas.save();
          canvas.clipPath(joinedWallPath);
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = layerColor.withValues(alpha: 0.34),
          );
          _drawHatchPattern(
            canvas,
            bandPath,
            bandPath.getBounds(),
            entry.key.layerIndex,
            layerColor.withValues(alpha: 0.34),
          );
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85
              ..strokeJoin = StrokeJoin.miter
              ..color = wallColor.withValues(alpha: 0.55),
          );
          canvas.restore();
        }
      }
    }

    // The union above is intentionally the single outer cut contour. It also
    // removes any wall side that is fully inside that contour, which makes
    // interior walls disappear in a floor plan. Restore each wall's two long
    // sides as short, end-inset strokes. They preserve the clean joined
    // corners while keeping every semantic wall readable for authoring.
    final wallSidePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = displayStyle == RenderSceneDisplayStyle.solid ? 0.95 : 0.8
      ..strokeCap = StrokeCap.butt
      ..color = wallColor.withValues(
        alpha: displayStyle == RenderSceneDisplayStyle.solid ? 0.82 : 0.58,
      );
    final sidesPath = Path();
    for (final footprint in footprints) {
      final geom = footprint.geometry;
      if (geom.curved || geom.sideLines.isEmpty) continue;
      for (final line in geom.sideLines) {
        final start = projection.project(line.$1).screen;
        final end = projection.project(line.$2).screen;
        if ((end - start).distance > 0.5) {
          sidesPath.moveTo(start.dx, start.dy);
          sidesPath.lineTo(end.dx, end.dy);
        }
      }
    }
    canvas.drawPath(sidesPath, wallSidePaint);

    // Draw join interface / seam lines at L-joins, T-joins, and cross-intersections
    // using the cached topology solver to eliminate per-frame O(N^2) geometric search.
    final joinSeamPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = displayStyle == RenderSceneDisplayStyle.solid ? 1.0 : 0.85
      ..strokeCap = StrokeCap.butt
      ..color = wallColor.withValues(
        alpha: displayStyle == RenderSceneDisplayStyle.solid ? 0.70 : 0.45,
      );

    final topology = _resolveWallPlanTopology(scene, selectedLevelId, footprints);
    final seamPath = Path();
    for (final seg in topology.seamSegments) {
      final s = projection.project(seg.$1).screen;
      final e = projection.project(seg.$2).screen;
      if ((e - s).distance > 0.5) {
        seamPath.moveTo(s.dx, s.dy);
        seamPath.lineTo(e.dx, e.dy);
      }
    }
    canvas.drawPath(seamPath, joinSeamPaint);

    // The network gets exactly one architectural cut outline. Selection is a
    // separate transient overlay and never reintroduces per-wall normal
    // outlines at unselected joins.
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = settings.thinLines ? 1.0 : 1.6
        ..strokeJoin = StrokeJoin.miter
        ..color = wallColor,
    );
    for (final footprint in footprints) {
      if (!footprint.selected && !footprint.highlighted) continue;
      final color = footprint.selected
          ? const Color(0xFF2563EB)
          : const Color(0xFFDC2626);
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: 0.22),
      );
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeJoin = StrokeJoin.miter
          ..color = color,
      );
    }
  }

  _CachedOpeningPlanGeometry? _resolveOpeningPlanGeometry(
    RenderSceneObject opening,
    RenderSceneObject host,
  ) {
    final cached = _openingPlanGeometryCache[opening];
    if (cached != null) return cached;

    final start = RenderSceneEditor.wallStartPoint(host);
    final end = RenderSceneEditor.wallEndPoint(host);
    final offset = _metadataDouble(opening, 'offset_meters');
    final width = _metadataDouble(opening, 'width_meters');
    if (start == null || end == null || offset == null || width == null) {
      return null;
    }
    final axis = end - start;
    final centerline = RenderSceneEditor.wallCenterlinePoints(host);
    var length = 0.0;
    for (var index = 0; index + 1 < centerline.length; index += 1) {
      length += (centerline[index + 1] - centerline[index])
          .distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) {
      length = axis.distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8 || width <= 1e-8) return null;

    RenderScenePoint pointAt(double distance) {
      if (centerline.length < 2) return start + axis.scale(distance / length);
      var cursor = 0.0;
      for (var index = 0; index + 1 < centerline.length; index += 1) {
        final segment = centerline[index + 1] - centerline[index];
        final segmentLength = segment.distanceTo(RenderScenePoint.zero());
        if (cursor + segmentLength >= distance ||
            index == centerline.length - 2) {
          final fraction = segmentLength <= 1e-8
              ? 0.0
              : ((distance - cursor) / segmentLength).clamp(0.0, 1.0);
          return centerline[index] + segment.scale(fraction);
        }
        cursor += segmentLength;
      }
      return centerline.last;
    }

    RenderScenePoint tangentAt(double distance) {
      final before = pointAt((distance - 0.02).clamp(0.0, length));
      final after = pointAt((distance + 0.02).clamp(0.0, length));
      final tangent = after - before;
      final tangentLength = tangent.distanceTo(RenderScenePoint.zero());
      return tangentLength <= 1e-8
          ? axis.scale(1.0 / length)
          : tangent.scale(1.0 / tangentLength);
    }

    final curved = centerline.length > 2;
    final axisUnit = curved ? tangentAt(offset) : axis.scale(1.0 / length);
    final normal = RenderScenePoint(
      x: -axisUnit.y,
      y: axisUnit.x,
      z: 0,
    );
    final halfWidth = width * 0.5;
    final center = curved ? pointAt(offset) : start + axisUnit.scale(offset);
    final first = curved
        ? pointAt((offset - halfWidth).clamp(0.0, length))
        : center - axisUnit.scale(halfWidth);
    final second = curved
        ? pointAt((offset + halfWidth).clamp(0.0, length))
        : center + axisUnit.scale(halfWidth);
    final hostThickness = RenderSceneEditor.wallThickness(host) ?? 0.20;
    final halfThickness = hostThickness * 0.5;
    final cutCorners = <RenderScenePoint>[
      first + normal.scale(halfThickness),
      second + normal.scale(halfThickness),
      second - normal.scale(halfThickness),
      first - normal.scale(halfThickness),
    ];
    final openEnd = first + normal.scale(width);
    final firstOuter = first + normal.scale(halfThickness);
    final firstInner = first - normal.scale(halfThickness);
    final secondOuter = second + normal.scale(halfThickness);
    final secondInner = second - normal.scale(halfThickness);
    final isWindow = opening.kindKey == 'window';
    final glassLines = <(RenderScenePoint, RenderScenePoint)>[];
    RenderScenePoint? sillOuterStart;
    RenderScenePoint? sillOuterEnd;
    RenderScenePoint? sillInnerStart;
    RenderScenePoint? sillInnerEnd;
    final frameRectCorners = <List<RenderScenePoint>>[];
    final windowCasementSashes = <(RenderScenePoint, RenderScenePoint)>[];
    final windowCasementArcs = <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[];

    if (isWindow) {
      // Professional Revit-standard architectural window representation in 2D plan:
      // 1. Sill projection extending slightly past wall face on exterior side
      const sillExt = 0.04;
      sillOuterStart = firstOuter + normal.scale(sillExt);
      sillOuterEnd = secondOuter + normal.scale(sillExt);
      sillInnerStart = firstInner;
      sillInnerEnd = secondInner;

      // 2. Window jamb frame boxes on both sides (typically 50-60mm wide)
      final frameWidth = math.min(width * 0.08, 0.06);
      final f1A = firstOuter;
      final f1B = first + axisUnit.scale(frameWidth) + normal.scale(halfThickness);
      final f1C = first + axisUnit.scale(frameWidth) - normal.scale(halfThickness);
      final f1D = firstInner;
      frameRectCorners.add([f1A, f1B, f1C, f1D]);

      final f2A = second - axisUnit.scale(frameWidth) + normal.scale(halfThickness);
      final f2B = secondOuter;
      final f2C = secondInner;
      final f2D = second - axisUnit.scale(frameWidth) - normal.scale(halfThickness);
      frameRectCorners.add([f2A, f2B, f2C, f2D]);

      // 3. Double glazing lines inside the window frame
      final glassStart = first + axisUnit.scale(frameWidth);
      final glassEnd = second - axisUnit.scale(frameWidth);
      const glassSpacing = 0.025;
      glassLines.add((
        glassStart + normal.scale(glassSpacing * 0.5),
        glassEnd + normal.scale(glassSpacing * 0.5),
      ));
      glassLines.add((
        glassStart - normal.scale(glassSpacing * 0.5),
        glassEnd - normal.scale(glassSpacing * 0.5),
      ));
      // Transom / mullion divider line in the middle if window is wide (> 1.2m)
      if (width > 1.2) {
        glassLines.add((
          center + normal.scale(halfThickness),
          center - normal.scale(halfThickness),
        ));
      }

      // 4. Double outward-opening casement window sashes (Revit / architectural standard):
      // Two sashes pivoting outward from left and right jambs, like double doors swinging outward.
      final sashLength = halfWidth * 0.85;
      const swingAngle = 0.65; // ~37 degrees outward
      final cosA = math.cos(swingAngle);
      final sinA = math.sin(swingAngle);

      // Left sash swings outward from left jamb (first)
      final leftHinge = first + axisUnit.scale(frameWidth);
      final leftTipDir = axisUnit.scale(cosA) + normal.scale(sinA);
      final leftTip = leftHinge + leftTipDir.scale(sashLength);
      windowCasementSashes.add((leftHinge, leftTip));

      // Right sash swings outward from right jamb (second)
      final rightHinge = second - axisUnit.scale(frameWidth);
      final rightTipDir = axisUnit.scale(-cosA) + normal.scale(sinA);
      final rightTip = rightHinge + rightTipDir.scale(sashLength);
      windowCasementSashes.add((rightHinge, rightTip));

      // Swing arcs: (hinge, closedPoint, openTip)
      final leftClosed = leftHinge + axisUnit.scale(sashLength);
      final rightClosed = rightHinge - axisUnit.scale(sashLength);
      windowCasementArcs.add((leftHinge, leftClosed, leftTip));
      windowCasementArcs.add((rightHinge, rightClosed, rightTip));
    }

    final result = _CachedOpeningPlanGeometry(
      cutCorners: cutCorners,
      firstOuter: firstOuter,
      firstInner: firstInner,
      secondOuter: secondOuter,
      secondInner: secondInner,
      first: first,
      second: second,
      openEnd: openEnd,
      isWindow: isWindow,
      glassLines: glassLines,
      sillOuterStart: sillOuterStart,
      sillOuterEnd: sillOuterEnd,
      sillInnerStart: sillInnerStart,
      sillInnerEnd: sillInnerEnd,
      frameRectCorners: frameRectCorners,
      windowCasementSashes: windowCasementSashes,
      windowCasementArcs: windowCasementArcs,
    );
    _openingPlanGeometryCache[opening] = result;
    return result;
  }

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

  void _drawPlanBackgroundGrid(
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
      ..strokeWidth = 0.5;
    final majorPaint = Paint()
      ..color = const Color(0xFF64748B).withValues(alpha: 0.28)
      ..strokeWidth = 1.0;

    var idxX = (startX / spacing).round();
    for (var x = startX; x <= endX + (spacing * 0.1); x += spacing, idxX++) {
      final s = projection
          .project(RenderScenePoint(x: x, y: startY, z: 0))
          .screen;
      final e =
          projection.project(RenderScenePoint(x: x, y: endY, z: 0)).screen;
      final isMajor = (idxX % majorStep) == 0;
      canvas.drawLine(s, e, isMajor ? majorPaint : minorPaint);
    }

    var idxY = (startY / spacing).round();
    for (var y = startY; y <= endY + (spacing * 0.1); y += spacing, idxY++) {
      final s =
          projection.project(RenderScenePoint(x: startX, y: y, z: 0)).screen;
      final e =
          projection.project(RenderScenePoint(x: endX, y: y, z: 0)).screen;
      final isMajor = (idxY % majorStep) == 0;
      canvas.drawLine(s, e, isMajor ? majorPaint : minorPaint);
    }
  }

  void _drawPlanBuildingGrids(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final grids = scene.effectiveGrids;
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

    const bubbleRadius = 12.0;

    final uGrids = <(RenderSceneGridAxis, Offset, Offset)>[];
    final vGrids = <(RenderSceneGridAxis, Offset, Offset)>[];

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
        canvas.drawCircle(bubbleCenter, bubbleRadius, bubbleFillPaint);
        canvas.drawCircle(bubbleCenter, bubbleRadius, bubbleBorderPaint);

        final textPainter = _getGridTextPainter(axis.tag);
        textPainter.paint(
          canvas,
          Offset(
            bubbleCenter.dx - textPainter.width * 0.5,
            bubbleCenter.dy - textPainter.height * 0.5,
          ),
        );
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
          if ((pB.dx - pA.dx).abs() > 30.0) {
            canvas.drawLine(pA, pB, dimLinePaint);
            _drawGridDimTick(canvas, pA, tickPaint);
            _drawGridDimTick(canvas, pB, tickPaint);

            final text = units.formatLength(distWorld);
            final lp = _getGridDimTextPainter(text);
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
          if ((pB.dy - pA.dy).abs() > 30.0) {
            canvas.drawLine(pA, pB, dimLinePaint);
            _drawGridDimTick(canvas, pA, tickPaint);
            _drawGridDimTick(canvas, pB, tickPaint);

            final text = units.formatLength(distWorld);
            final lp = _getGridDimTextPainter(text);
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

  double? _metadataDouble(RenderSceneObject object, String key) {
    final value = object.metadata[key];
    if (value is num) return value.toDouble();
    return double.tryParse('$value');
  }

  Path _unionPaths(Iterable<Path> paths) {
    final joined = Path();
    for (final path in paths) {
      joined.addPath(path, Offset.zero);
    }
    return joined;
  }

  void _drawHatchPattern(
    Canvas canvas,
    Path clipPath,
    Rect bounds,
    int patternIndex,
    Color color,
  ) {
    if (bounds.width <= 0.5 || bounds.height <= 0.5) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = color;
    canvas.save();
    canvas.clipPath(clipPath);
    final span = math.max(bounds.width, bounds.height);
    final spacing = math.max(14.0, span / 50.0);
    final hatchPath = Path();
    switch (patternIndex % 4) {
      case 0:
        for (var x = bounds.left - bounds.height;
            x <= bounds.right + bounds.height;
            x += spacing) {
          hatchPath.moveTo(x, bounds.bottom);
          hatchPath.lineTo(x + bounds.height, bounds.top);
        }
      case 1:
        for (var x = bounds.left - bounds.height;
            x <= bounds.right + bounds.height;
            x += spacing) {
          hatchPath.moveTo(x, bounds.top);
          hatchPath.lineTo(x + bounds.height, bounds.bottom);
        }
      case 2:
        for (var y = bounds.top; y <= bounds.bottom; y += spacing) {
          hatchPath.moveTo(bounds.left, y);
          hatchPath.lineTo(bounds.right, y);
        }
      case 3:
        for (var x = bounds.left; x <= bounds.right; x += spacing) {
          hatchPath.moveTo(x, bounds.top);
          hatchPath.lineTo(x, bounds.bottom);
        }
    }
    canvas.drawPath(hatchPath, paint);
    canvas.restore();
  }

  void _drawSectionGuides(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final z = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
    final sections = scene.sections.isNotEmpty
        ? scene.sections
        : <RenderSceneSection>[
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
          ];

    const sectionColor = Color(0xFF0284C7);
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = sectionColor.withValues(alpha: 0.92);

    for (final section in sections) {
      final start =
          RenderScenePoint(x: section.start.x, y: section.start.y, z: z);
      final end = RenderScenePoint(x: section.end.x, y: section.end.y, z: z);
      final pStart = projection.project(start).screen;
      final pEnd = projection.project(end).screen;
      final sDelta = pEnd - pStart;
      final sLen = sDelta.distance;
      if (sLen <= 8.0) continue;

      final sAlong = sDelta / sLen;
      // Normal pointing to cut view direction (left of walk direction)
      final sInward = Offset(-sAlong.dy, sAlong.dx);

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
          ..color = Colors.white
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        bubbleCenter,
        bubbleRadius,
        Paint()
          ..color = sectionColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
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
          ..strokeWidth = 2.4,
      );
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

  List<_LayerProfileEntry> _parseLayerProfile(Object? raw) {
    if (raw is! String || raw.isEmpty) return const <_LayerProfileEntry>[];
    final result = <_LayerProfileEntry>[];
    for (final entry in raw.split(';')) {
      final parts = entry.split(':');
      if (parts.length != 2) continue;
      final materialId = int.tryParse(parts[0]);
      final thickness = double.tryParse(parts[1]);
      if (materialId == null || thickness == null || thickness <= 0) continue;
      result.add(
        _LayerProfileEntry(materialId: materialId, thicknessMeters: thickness),
      );
    }
    return result;
  }

  Color? _materialColorForId(int materialId) {
    final material = scene.materialById(materialId);
    return material == null ? null : _materialColor(material.displayColor);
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
    final calculatedTreads = (totalRun / 0.28).round().clamp(8, 24);
    final treadCount = treadCountRaw ?? (riserCountRaw != null ? math.max(1, riserCountRaw - 1) : calculatedTreads);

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
        final cutIdx = (treadCount * 0.45).round().clamp(2, math.max(2, treadCount - 2)).toInt();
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

        if (flightGeom.treadLines.length > cutIdx) {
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

          final cutIdx = i == 1
              ? (flightSteps * 0.55).round().clamp(2, math.max(2, flightSteps - 1)).toInt()
              : 0;

          final flightGeom = _buildFlightPlanGeometry(
            start: flightStart,
            end: flightEnd,
            run: actualFlightRun,
            rise: flightRise,
            stepCount: flightSteps,
            width: width,
            cutStepIndex: i == 1 ? cutIdx : 0,
          );
          flights.add(flightGeom);
          stepsUsed += flightSteps;

          if (i == 1 && flightGeom.treadLines.length > cutIdx) {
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
      final cutIdx = (treadCount * 0.45).round().clamp(2, math.max(2, treadCount - 2)).toInt();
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

      if (flightGeom.treadLines.length > cutIdx) {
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
        // Landing perimeter: intermediate landing is above cut plane (or at upper level),
        // so its outer border is drawn with dashed lines
        for (var i = 0; i < landing.length; i++) {
          final p1 = projection.project(landing[i]).screen;
          final p2 = projection.project(landing[(i + 1) % landing.length]).screen;
          _drawDashedTreadLine(
            canvas,
            p1,
            p2,
            Paint()
              ..color = strokeColor.withValues(alpha: 0.8)
              ..style = PaintingStyle.stroke
              ..strokeWidth = isSelected ? 1.8 : 1.2,
          );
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
