import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../elements/domain/types/opening_type_catalog.dart';
import '../../../../families/application/representation/family_plan_symbol.dart';

class LayerProfileEntry {
  const LayerProfileEntry({
    required this.materialId,
    required this.thicknessMeters,
  });

  final int materialId;
  final double thicknessMeters;
}

class PlanWallFootprint {
  const PlanWallFootprint({
    required this.path,
    required this.geometry,
    required this.selected,
    required this.highlighted,
    this.elementId,
    this.wall,
  });

  final Path path;
  final CachedWallPlanGeometry geometry;
  final bool selected;
  final bool highlighted;
  final String? elementId;
  final RenderSceneObject? wall;
}

class PlanLayerBandKey {
  const PlanLayerBandKey({
    required this.materialId,
    required this.layerIndex,
    required this.layerCount,
  });

  final int materialId;
  final int layerIndex;
  final int layerCount;

  @override
  bool operator ==(Object other) =>
      other is PlanLayerBandKey &&
      materialId == other.materialId &&
      layerIndex == other.layerIndex &&
      layerCount == other.layerCount;

  @override
  int get hashCode => Object.hash(materialId, layerIndex, layerCount);
}

class CachedWallPlanGeometry {
  const CachedWallPlanGeometry({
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
  final List<LayerProfileEntry> profile;
  final List<(RenderScenePoint, RenderScenePoint)> sideLines;
  final List<(PlanLayerBandKey, List<RenderScenePoint>)> layerBands;
}

class CachedOpeningPlanGeometry {
  const CachedOpeningPlanGeometry({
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
    this.windowCasementArcs =
        const <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[],
    this.openingType = OpeningPresetType.singleSwing,
    this.doorLeaves = const <(RenderScenePoint, RenderScenePoint)>[],
    this.doorArcs =
        const <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[],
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
  final List<(RenderScenePoint, RenderScenePoint, RenderScenePoint)>
      windowCasementArcs;
  final OpeningPresetType openingType;
  final List<(RenderScenePoint, RenderScenePoint)> doorLeaves;
  final List<(RenderScenePoint, RenderScenePoint, RenderScenePoint)> doorArcs;
  final List<List<RenderScenePoint>> slidingPanels;
  final List<(RenderScenePoint, RenderScenePoint)> slidingArrows;
  final List<(RenderScenePoint, RenderScenePoint)> mullionLines;
  final List<RenderScenePoint> glassPolygon;
}

class CachedStairFlightPlanGeometry {
  const CachedStairFlightPlanGeometry({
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

class CachedStairPlanGeometry {
  const CachedStairPlanGeometry({
    required this.flights,
    required this.landings,
    required this.fullWalkline,
    required this.cutBreakSegments,
  });

  final List<CachedStairFlightPlanGeometry> flights;
  final List<List<RenderScenePoint>> landings;
  final List<RenderScenePoint> fullWalkline;
  final List<(RenderScenePoint, RenderScenePoint)> cutBreakSegments;
}

final Expando<CachedWallPlanGeometry> wallPlanGeometryCache =
    Expando<CachedWallPlanGeometry>('wallPlanGeometryCache');

final Expando<CachedOpeningPlanGeometry> openingPlanGeometryCache =
    Expando<CachedOpeningPlanGeometry>('openingPlanGeometryCache');

final Expando<CachedStairPlanGeometry> stairPlanGeometryCache =
    Expando<CachedStairPlanGeometry>('stairPlanGeometryCache');

final Expando<List<RenderScenePoint>> floorFootprintCache =
    Expando<List<RenderScenePoint>>('floorFootprintCache');

final Expando<List<FamilyPlanSymbolPath>> familyPlanSymbolCache =
    Expando<List<FamilyPlanSymbolPath>>('familyPlanSymbolCache');

final Expando<List<RenderScenePoint>> authoritativeWallFootprintCache =
    Expando<List<RenderScenePoint>>('authoritativeWallFootprintCache');

final Map<String, TextPainter> _sectionGuideTextPainters =
    <String, TextPainter>{};

TextPainter getSectionGuideTextPainter(String symbol) {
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

final Map<String, TextPainter> _elevationCalloutTextPainters =
    <String, TextPainter>{};

TextPainter getElevationCalloutTextPainter(String label) {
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

final Map<String, TextPainter> _openingTagTextPainters =
    <String, TextPainter>{};

TextPainter getOpeningTagTextPainter(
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

TextPainter getGridTextPainter(String tag, [double fontSize = 10.0]) {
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

TextPainter getGridDimTextPainter(String text) {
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

/// Appends a continuous extruded 2D shadow volume for [polygon] shifted by [delta].
void appendExtrudedPlanShadow(
  Path target,
  List<Offset> polygon,
  Offset delta,
) {
  if (polygon.length < 3) return;
  target.moveTo(polygon.first.dx + delta.dx, polygon.first.dy + delta.dy);
  for (var i = 1; i < polygon.length; i++) {
    target.lineTo(polygon[i].dx + delta.dx, polygon[i].dy + delta.dy);
  }
  target.close();
  for (var i = 0; i < polygon.length; i++) {
    final p0 = polygon[i];
    final p1 = polygon[(i + 1) % polygon.length];
    target.moveTo(p0.dx, p0.dy);
    target.lineTo(p1.dx, p1.dy);
    target.lineTo(p1.dx + delta.dx, p1.dy + delta.dy);
    target.lineTo(p0.dx + delta.dx, p0.dy + delta.dy);
    target.close();
  }
}

/// Paints [shadowPath] inside one offscreen alpha layer so overlapping quads blend smoothly.
void drawUniformPlanShadow(Canvas canvas, Path shadowPath, int alpha) {
  final bounds = shadowPath.getBounds();
  if (bounds.isEmpty) return;
  canvas.saveLayer(
    bounds.inflate(2.0),
    Paint()..color = Color.fromARGB(alpha, 255, 255, 255),
  );
  canvas.drawPath(
    shadowPath,
    Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0xFF1E293B),
  );
  canvas.restore();
}
