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
    this.openingType = OpeningPresetType.singleSwing,
    this.doorLeaves = const <(RenderScenePoint, RenderScenePoint)>[],
    this.doorArcs = const <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[],
    this.slidingPanels = const <List<RenderScenePoint>>[],
    this.slidingArrows = const <(RenderScenePoint, RenderScenePoint)>[],
    this.mullionLines = const <(RenderScenePoint, RenderScenePoint)>[],
    this.glassPolygon = const <RenderScenePoint>[],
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
  final OpeningPresetType openingType;
  final List<(RenderScenePoint, RenderScenePoint)> doorLeaves;
  final List<(RenderScenePoint, RenderScenePoint, RenderScenePoint)> doorArcs;
  final List<List<RenderScenePoint>> slidingPanels;
  final List<(RenderScenePoint, RenderScenePoint)> slidingArrows;
  final List<(RenderScenePoint, RenderScenePoint)> mullionLines;
  final List<RenderScenePoint> glassPolygon;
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
TextPainter _getGridTextPainter(String tag, [double fontSize = 10.0]) {
  final key = '$tag@${fontSize.toStringAsFixed(1)}';
  return _gridTextPainters.putIfAbsent(key, () {
    return TextPainter(
      text: TextSpan(
        text: tag,
        style: TextStyle(
          color: const Color(0xFF0F172A),
          fontSize: fontSize,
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
