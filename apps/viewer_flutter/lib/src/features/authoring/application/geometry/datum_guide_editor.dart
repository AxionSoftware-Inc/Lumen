import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../scene/render_scene_editor.dart';

/// Unified datum/guide categories that share 2-endpoint geometry and editing.
enum DatumGuideKind {
  grid,
  level,
  section,
}

/// Interactive handle on a datum/guide line.
enum DatumGuideHandle {
  start,
  end,
  body,
}

/// Unified representation of a Grid, Level, or Section datum line.
class DatumGuide {
  const DatumGuide({
    required this.kind,
    required this.id,
    required this.label,
    required this.start,
    required this.end,
    this.grid,
    this.level,
    this.section,
  });

  final DatumGuideKind kind;
  final String id;
  final String label;
  final RenderScenePoint start;
  final RenderScenePoint end;
  final RenderSceneGridAxis? grid;
  final RenderSceneLevel? level;
  final RenderSceneSection? section;

  DatumGuide copyWith({
    RenderScenePoint? start,
    RenderScenePoint? end,
  }) {
    return DatumGuide(
      kind: kind,
      id: id,
      label: label,
      start: start ?? this.start,
      end: end ?? this.end,
      grid: grid,
      level: level,
      section: section,
    );
  }
}

/// Pick result for a datum/guide line or one of its endpoints.
class DatumGuideHit {
  const DatumGuideHit({
    required this.guide,
    required this.handle,
  });

  final DatumGuide guide;
  final DatumGuideHandle handle;
}

/// Axis descriptor for elevation-plane datum projection & editing (Flutter-neutral).
enum DatumHorizontalAxis {
  x,
  y,
}

/// Shared geometry, picking, drag calculation, and commit logic for
/// Grids, Levels, and Sections.
class DatumGuideEditor {
  const DatumGuideEditor._();

  static const double minLengthMeters = 0.5;

  static double axisValue(RenderScenePoint point, DatumHorizontalAxis axis) =>
      axis == DatumHorizontalAxis.x ? point.x : point.y;

  static RenderScenePoint pointOnElevationPlane({
    required RenderSceneBounds bounds,
    required DatumHorizontalAxis horizontalAxis,
    required double horizontalValue,
    required double verticalValue,
  }) {
    if (horizontalAxis == DatumHorizontalAxis.x) {
      return RenderScenePoint(
        x: horizontalValue,
        y: bounds.center.y,
        z: verticalValue,
      );
    }
    return RenderScenePoint(
      x: bounds.center.x,
      y: horizontalValue,
      z: verticalValue,
    );
  }

  static double defaultLevelMargin(
    RenderSceneBounds bounds,
    DatumHorizontalAxis horizontalAxis,
  ) {
    final span = horizontalAxis == DatumHorizontalAxis.x
        ? bounds.width
        : bounds.depth;
    return math.max(1.5, math.min(6.0, span * 0.25));
  }

  /// Collects all editable datum guides for the current view plane.
  static List<DatumGuide> guidesForScene(
    RenderScene scene, {
    required bool isPlan,
    required bool isElevation,
    DatumHorizontalAxis elevationHorizontalAxis = DatumHorizontalAxis.x,
  }) {
    final guides = <DatumGuide>[];
    if (isPlan) {
      for (final section in scene.sections) {
        guides.add(
          DatumGuide(
            kind: DatumGuideKind.section,
            id: 'section:${section.name}',
            label: section.name,
            start: section.start,
            end: section.end,
            section: section,
          ),
        );
      }
      for (final grid in scene.effectiveGrids) {
        guides.add(
          DatumGuide(
            kind: DatumGuideKind.grid,
            id: 'grid:${grid.id}',
            label: grid.tag,
            start: grid.start,
            end: grid.end,
            grid: grid,
          ),
        );
      }
      return guides;
    }

    if (isElevation) {
      final bounds = scene.bounds;
      final margin = defaultLevelMargin(bounds, elevationHorizontalAxis);
      final minAxis = elevationHorizontalAxis == DatumHorizontalAxis.x
          ? bounds.min.x
          : bounds.min.y;
      final maxAxis = elevationHorizontalAxis == DatumHorizontalAxis.x
          ? bounds.max.x
          : bounds.max.y;
      final defaultStart = minAxis - margin;
      final defaultEnd = maxAxis + margin;

      for (final level in scene.levels) {
        final hStart = level.extentStart ?? defaultStart;
        final hEnd = level.extentEnd ?? defaultEnd;
        guides.add(
          DatumGuide(
            kind: DatumGuideKind.level,
            id: 'level:${level.levelId}',
            label: level.name,
            start: pointOnElevationPlane(
              bounds: bounds,
              horizontalAxis: elevationHorizontalAxis,
              horizontalValue: hStart,
              verticalValue: level.elevationMeters,
            ),
            end: pointOnElevationPlane(
              bounds: bounds,
              horizontalAxis: elevationHorizontalAxis,
              horizontalValue: hEnd,
              verticalValue: level.elevationMeters,
            ),
            level: level,
          ),
        );
      }
    }
    return guides;
  }

  /// Picks the closest datum endpoint or body within tolerance.
  /// Endpoints take priority over body hits so extending/shortening is effortless.
  static DatumGuideHit? pickDatumGuide({
    required List<DatumGuide> guides,
    required RenderScenePoint point,
    bool isElevation = false,
    DatumHorizontalAxis elevationHorizontalAxis = DatumHorizontalAxis.x,
    double endpointTolerance = 0.70,
    double bodyTolerance = 0.45,
    String? prioritizedGuideId,
  }) {
    if (guides.isEmpty) return null;

    double dist2D(RenderScenePoint a, RenderScenePoint b) {
      if (isElevation) {
        final da = axisValue(a, elevationHorizontalAxis) -
            axisValue(b, elevationHorizontalAxis);
        final dz = a.z - b.z;
        return math.sqrt(da * da + dz * dz);
      }
      final dx = a.x - b.x;
      final dy = a.y - b.y;
      return math.sqrt(dx * dx + dy * dy);
    }

    double segDist2D(
      RenderScenePoint p,
      RenderScenePoint a,
      RenderScenePoint b,
    ) {
      final px = isElevation ? axisValue(p, elevationHorizontalAxis) : p.x;
      final py = isElevation ? p.z : p.y;
      final x1 = isElevation ? axisValue(a, elevationHorizontalAxis) : a.x;
      final y1 = isElevation ? a.z : a.y;
      final x2 = isElevation ? axisValue(b, elevationHorizontalAxis) : b.x;
      final y2 = isElevation ? b.z : b.y;
      final dx = x2 - x1;
      final dy = y2 - y1;
      final lenSq = dx * dx + dy * dy;
      if (lenSq < 1e-9) {
        return math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
      }
      final t = (((px - x1) * dx + (py - y1) * dy) / lenSq).clamp(0.0, 1.0);
      final projX = x1 + t * dx;
      final projY = y1 + t * dy;
      return math.sqrt(
          (px - projX) * (px - projX) + (py - projY) * (py - projY));
    }

    // 1. Check endpoints first (prioritizing currently selected datum).
    DatumGuideHit? bestEndpoint;
    var bestEndpointDist = endpointTolerance;
    for (final guide in guides) {
      final boost = guide.id == prioritizedGuideId ? 0.85 : 1.0;
      final dStart = dist2D(point, guide.start) * boost;
      if (dStart < bestEndpointDist) {
        bestEndpointDist = dStart;
        bestEndpoint = DatumGuideHit(guide: guide, handle: DatumGuideHandle.start);
      }
      final dEnd = dist2D(point, guide.end) * boost;
      if (dEnd < bestEndpointDist) {
        bestEndpointDist = dEnd;
        bestEndpoint = DatumGuideHit(guide: guide, handle: DatumGuideHandle.end);
      }
    }
    if (bestEndpoint != null) return bestEndpoint;

    // 2. Check body segment.
    DatumGuideHit? bestBody;
    var bestBodyDist = bodyTolerance;
    for (final guide in guides) {
      final d = segDist2D(point, guide.start, guide.end);
      if (d < bestBodyDist) {
        bestBodyDist = d;
        bestBody = DatumGuideHit(guide: guide, handle: DatumGuideHandle.body);
      }
    }
    return bestBody;
  }

  /// Computes updated (start, end) endpoints for a drag gesture on [handle].
  /// - [DatumGuideHandle.start] / [DatumGuideHandle.end]: extends or shortens
  ///   along the datum's axis while respecting [minLengthMeters].
  /// - [DatumGuideHandle.body]: translates the datum (elevation Z for levels,
  ///   XY offset for grids/sections).
  static RenderScenePoint _pointWith(
    RenderScenePoint point, {
    double? x,
    double? y,
    double? z,
  }) =>
      RenderScenePoint(
        x: x ?? point.x,
        y: y ?? point.y,
        z: z ?? point.z,
      );

  static (RenderScenePoint, RenderScenePoint) computeUpdatedEndpoints({
    required DatumGuide guide,
    required DatumGuideHandle handle,
    required RenderScenePoint anchor,
    required RenderScenePoint current,
    DatumHorizontalAxis elevationHorizontalAxis = DatumHorizontalAxis.x,
  }) {
    final origStart = guide.start;
    final origEnd = guide.end;

    if (guide.kind == DatumGuideKind.level) {
      if (handle == DatumGuideHandle.body) {
        final dz = current.z - anchor.z;
        return (
          _pointWith(origStart, z: origStart.z + dz),
          _pointWith(origEnd, z: origEnd.z + dz),
        );
      }
      final hStart = axisValue(origStart, elevationHorizontalAxis);
      final hEnd = axisValue(origEnd, elevationHorizontalAxis);
      final hCurrent = axisValue(current, elevationHorizontalAxis);
      if (handle == DatumGuideHandle.start) {
        final clampedH = hStart <= hEnd
            ? math.min(hCurrent, hEnd - minLengthMeters)
            : math.max(hCurrent, hEnd + minLengthMeters);
        return (
          elevationHorizontalAxis == DatumHorizontalAxis.x
              ? _pointWith(origStart, x: clampedH)
              : _pointWith(origStart, y: clampedH),
          origEnd,
        );
      } else {
        final clampedH = hEnd >= hStart
            ? math.max(hCurrent, hStart + minLengthMeters)
            : math.min(hCurrent, hStart - minLengthMeters);
        return (
          origStart,
          elevationHorizontalAxis == DatumHorizontalAxis.x
              ? _pointWith(origEnd, x: clampedH)
              : _pointWith(origEnd, y: clampedH),
        );
      }
    }

    // Plan datums: Grid & Section
    if (handle == DatumGuideHandle.body) {
      final dx = current.x - anchor.x;
      final dy = current.y - anchor.y;
      return (
        _pointWith(origStart, x: origStart.x + dx, y: origStart.y + dy),
        _pointWith(origEnd, x: origEnd.x + dx, y: origEnd.y + dy),
      );
    }

    // Project [current] onto the datum line axis so extending/shortening keeps
    // the Grid or Section perfectly straight.
    final ax = origEnd.x - origStart.x;
    final ay = origEnd.y - origStart.y;
    final len = math.sqrt(ax * ax + ay * ay);
    if (len < 1e-6) {
      return (origStart, origEnd);
    }
    final ux = ax / len;
    final uy = ay / len;
    if (handle == DatumGuideHandle.start) {
      final proj =
          (current.x - origEnd.x) * (-ux) + (current.y - origEnd.y) * (-uy);
      final clampedDist = math.max(minLengthMeters, proj);
      return (
        _pointWith(
          origStart,
          x: origEnd.x - ux * clampedDist,
          y: origEnd.y - uy * clampedDist,
        ),
        origEnd,
      );
    } else {
      final proj =
          (current.x - origStart.x) * ux + (current.y - origStart.y) * uy;
      final clampedDist = math.max(minLengthMeters, proj);
      return (
        origStart,
        _pointWith(
          origEnd,
          x: origStart.x + ux * clampedDist,
          y: origStart.y + uy * clampedDist,
        ),
      );
    }
  }

  /// Applies a local scene update for Grid, Section, or Level horizontal extent.
  static RenderScene applyDatumGuideUpdate({
    required RenderScene scene,
    required DatumGuide guide,
    required RenderScenePoint start,
    required RenderScenePoint end,
    DatumHorizontalAxis elevationHorizontalAxis = DatumHorizontalAxis.x,
  }) {
    switch (guide.kind) {
      case DatumGuideKind.section:
        final section = guide.section;
        if (section == null) return scene;
        return RenderSceneEditor.addSection(
          scene: scene,
          section: RenderSceneSection(
            name: section.name,
            start: start,
            end: end,
          ),
        );
      case DatumGuideKind.grid:
        final grid = guide.grid;
        if (grid == null) return scene;
        final baseGrids = scene.grids.isNotEmpty
            ? List<RenderSceneGridAxis>.from(scene.grids)
            : List<RenderSceneGridAxis>.from(scene.effectiveGrids);
        final idx = baseGrids.indexWhere((g) => g.id == grid.id);
        final updated = RenderSceneGridAxis(
          id: grid.id,
          tag: grid.tag,
          start: start,
          end: end,
          isSecondary: grid.isSecondary,
        );
        if (idx >= 0) {
          baseGrids[idx] = updated;
        } else {
          baseGrids.add(updated);
        }
        return scene.copyWith(grids: baseGrids);
      case DatumGuideKind.level:
        final level = guide.level;
        if (level == null) return scene;
        final hStart = axisValue(start, elevationHorizontalAxis);
        final hEnd = axisValue(end, elevationHorizontalAxis);
        final nextLevels = scene.levels
            .map(
              (l) => l.levelId == level.levelId
                  ? l.copyWith(
                      extentStart: math.min(hStart, hEnd),
                      extentEnd: math.max(hStart, hEnd),
                    )
                  : l,
            )
            .toList(growable: false);
        return scene.copyWith(levels: nextLevels);
    }
  }
}
