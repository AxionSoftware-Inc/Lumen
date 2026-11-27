import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../domain/surface_draw_mode.dart';
import '../scene/render_scene_editor.dart';
import 'plan_sketch_geometry.dart';

/// Pure profile rules shared by floor, ceiling and roof authoring.
///
/// The viewport only owns gesture routing. Rectangle/polyline/picked-wall
/// profiles and their validation live here so a sheet, section or future
/// authoring host can reuse exactly the same footprint rules.
final class SurfaceAuthoringGeometry {
  const SurfaceAuthoringGeometry._();

  static List<RenderScenePoint> previewPoints({
    required RenderSceneSurfaceDrawMode mode,
    RenderScenePoint? start,
    RenderScenePoint? end,
    List<RenderScenePoint> points = const <RenderScenePoint>[],
    RenderScenePoint? cursor,
    bool boundaryClosed = false,
  }) {
    switch (mode) {
      case RenderSceneSurfaceDrawMode.rectangle:
        if (start == null || end == null) {
          return const <RenderScenePoint>[];
        }
        return PlanSketchGeometry.rectangle(start, end);
      case RenderSceneSurfaceDrawMode.pickWalls:
        return const <RenderScenePoint>[];
      case RenderSceneSurfaceDrawMode.polyline:
        final preview = List<RenderScenePoint>.from(points);
        if (!boundaryClosed &&
            cursor != null &&
            (preview.isEmpty || preview.last != cursor)) {
          preview.add(cursor);
        }
        return preview;
      case RenderSceneSurfaceDrawMode.autoRoom:
        return const <RenderScenePoint>[];
    }
  }

  static bool previewIsClosed({
    required RenderSceneSurfaceDrawMode mode,
    required List<RenderScenePoint> points,
    bool boundaryClosed = false,
  }) {
    return mode != RenderSceneSurfaceDrawMode.polyline || boundaryClosed;
  }

  static List<RenderScenePoint> cleanBoundaryPoints(
    List<RenderScenePoint> points, {
    double minimumSegmentMeters = PlanSketchGeometry.minimumSegmentMeters,
  }) {
    if (points.length <= 1) return List<RenderScenePoint>.from(points);
    final cleaned = <RenderScenePoint>[];
    for (final p in points) {
      if (cleaned.isEmpty ||
          PlanSketchGeometry.planDistance(cleaned.last, p) >=
              minimumSegmentMeters) {
        cleaned.add(p);
      }
    }
    if (cleaned.length >= 3 &&
        PlanSketchGeometry.planDistance(cleaned.first, cleaned.last) <
            minimumSegmentMeters) {
      cleaned.removeLast();
    }
    return cleaned;
  }

  static List<RenderScenePoint> profilePoints({
    required RenderSceneSurfaceDrawMode mode,
    RenderScenePoint? start,
    RenderScenePoint? end,
    List<RenderScenePoint> points = const <RenderScenePoint>[],
  }) {
    switch (mode) {
      case RenderSceneSurfaceDrawMode.rectangle:
        return start == null || end == null
            ? const <RenderScenePoint>[]
            : <RenderScenePoint>[start, end];
      case RenderSceneSurfaceDrawMode.polyline:
        return cleanBoundaryPoints(points);
      case RenderSceneSurfaceDrawMode.pickWalls:
      case RenderSceneSurfaceDrawMode.autoRoom:
        return const <RenderScenePoint>[];
    }
  }

  static bool isUsableRectangle(
    RenderScenePoint? start,
    RenderScenePoint? end,
  ) {
    if (start == null || end == null) return false;
    return (end.x - start.x).abs() >= 0.1 && (end.y - start.y).abs() >= 0.1;
  }

  static bool isValidBoundary(
    List<RenderScenePoint> rawPoints, {
    required bool closed,
    double minimumSegmentMeters = PlanSketchGeometry.minimumSegmentMeters,
  }) {
    final points = cleanBoundaryPoints(
      rawPoints,
      minimumSegmentMeters: minimumSegmentMeters,
    );
    if (!closed || points.length < 3) return false;
    for (var index = 0; index < points.length; index += 1) {
      final current = points[index];
      final next = points[(index + 1) % points.length];
      if (!current.x.isFinite ||
          !current.y.isFinite ||
          !next.x.isFinite ||
          !next.y.isFinite ||
          PlanSketchGeometry.planDistance(current, next) <
              minimumSegmentMeters) {
        return false;
      }
    }

    final area = signedArea(points).abs();
    if (area < minimumSegmentMeters * minimumSegmentMeters * 0.25) {
      return false;
    }

    for (var first = 0; first < points.length; first += 1) {
      final firstNext = (first + 1) % points.length;
      for (var second = first + 1; second < points.length; second += 1) {
        final secondNext = (second + 1) % points.length;
        if (first == second || firstNext == second || secondNext == first) {
          continue;
        }
        if (segmentsIntersect(
          points[first],
          points[firstNext],
          points[second],
          points[secondNext],
        )) {
          return false;
        }
      }
    }
    return true;
  }

  static String boundaryValidationMessage(
    List<RenderScenePoint> points, {
    required bool closed,
  }) {
    if (points.length < 3) {
      return 'At least three boundary points are required.';
    }
    if (!closed) {
      if (!isValidBoundary(points, closed: true)) {
        return 'Konturda kesishgan yoki juda qisqa segment bor.';
      }
      return 'Tap Close contour first.';
    }
    if (!isValidBoundary(points, closed: true)) {
      return 'Konturda kesishgan yoki juda qisqa segment bor.';
    }
    return 'Contour is ready for Finish.';
  }

  static bool isNearFirstPoint(
    List<RenderScenePoint> points,
    RenderScenePoint point, {
    double toleranceMeters = 1.2,
  }) {
    final first = points.firstOrNull;
    return first != null &&
        PlanSketchGeometry.planDistance(first, point) <= toleranceMeters;
  }

  static List<RenderScenePoint> offsetPolygon(
    List<RenderScenePoint> rawPoints,
    double offsetMeters,
  ) {
    final points = cleanBoundaryPoints(rawPoints);
    if (points.length < 3 || offsetMeters.abs() <= 1e-4) {
      return points;
    }
    final isCcw = signedArea(points) > 0.0;
    final shifted = <({RenderScenePoint start, RenderScenePoint end})>[];
    for (var i = 0; i < points.length; i++) {
      final start = points[i];
      final end = points[(i + 1) % points.length];
      final dx = end.x - start.x;
      final dy = end.y - start.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len <= 1e-6) continue;
      final udx = dx / len;
      final udy = dy / len;
      final ox = isCcw ? udy * offsetMeters : -udy * offsetMeters;
      final oy = isCcw ? -udx * offsetMeters : udx * offsetMeters;
      shifted.add((
        start: RenderScenePoint(x: start.x + ox, y: start.y + oy, z: start.z),
        end: RenderScenePoint(x: end.x + ox, y: end.y + oy, z: end.z),
      ));
    }
    if (shifted.length < 3) return points;
    final result = <RenderScenePoint>[];
    for (var i = 0; i < shifted.length; i++) {
      final prev = shifted[(i + shifted.length - 1) % shifted.length];
      final curr = shifted[i];
      final p1 = prev.start;
      final p2 = prev.end;
      final p3 = curr.start;
      final p4 = curr.end;
      final denom =
          (p1.x - p2.x) * (p3.y - p4.y) - (p1.y - p2.y) * (p3.x - p4.x);
      if (denom.abs() <= 1e-6) {
        result.add(curr.start);
      } else {
        final t =
            ((p1.x - p3.x) * (p3.y - p4.y) - (p1.y - p3.y) * (p3.x - p4.x)) /
                denom;
        result.add(RenderScenePoint(
          x: p1.x + t * (p2.x - p1.x),
          y: p1.y + t * (p2.y - p1.y),
          z: curr.start.z,
        ));
      }
    }
    return result.length >= 3 ? result : points;
  }

  static double signedArea(List<RenderScenePoint> points) {
    var sum = 0.0;
    for (var index = 0; index < points.length; index += 1) {
      final current = points[index];
      final next = points[(index + 1) % points.length];
      sum += current.x * next.y - next.x * current.y;
    }
    return sum * 0.5;
  }

  static bool segmentsIntersect(
    RenderScenePoint firstStart,
    RenderScenePoint firstEnd,
    RenderScenePoint secondStart,
    RenderScenePoint secondEnd,
  ) {
    const epsilon = 1e-8;
    final firstOrientation = _orientation(
      firstStart,
      firstEnd,
      secondStart,
    );
    final secondOrientation = _orientation(
      firstStart,
      firstEnd,
      secondEnd,
    );
    final thirdOrientation = _orientation(
      secondStart,
      secondEnd,
      firstStart,
    );
    final fourthOrientation = _orientation(
      secondStart,
      secondEnd,
      firstEnd,
    );

    if (((firstOrientation > epsilon && secondOrientation < -epsilon) ||
            (firstOrientation < -epsilon && secondOrientation > epsilon)) &&
        ((thirdOrientation > epsilon && fourthOrientation < -epsilon) ||
            (thirdOrientation < -epsilon && fourthOrientation > epsilon))) {
      return true;
    }
    return firstOrientation.abs() <= epsilon &&
            _onSegment(firstStart, secondStart, firstEnd) ||
        secondOrientation.abs() <= epsilon &&
            _onSegment(firstStart, secondEnd, firstEnd) ||
        thirdOrientation.abs() <= epsilon &&
            _onSegment(secondStart, firstStart, secondEnd) ||
        fourthOrientation.abs() <= epsilon &&
            _onSegment(secondStart, firstEnd, secondEnd);
  }

  static double _orientation(
    RenderScenePoint first,
    RenderScenePoint second,
    RenderScenePoint third,
  ) {
    return (second.x - first.x) * (third.y - first.y) -
        (second.y - first.y) * (third.x - first.x);
  }

  static bool _onSegment(
    RenderScenePoint start,
    RenderScenePoint point,
    RenderScenePoint end,
  ) {
    const epsilon = 1e-8;
    return point.x >= (start.x < end.x ? start.x : end.x) - epsilon &&
        point.x <= (start.x > end.x ? start.x : end.x) + epsilon &&
        point.y >= (start.y < end.y ? start.y : end.y) - epsilon &&
        point.y <= (start.y > end.y ? start.y : end.y) + epsilon;
  }

  static RenderSceneBounds? rectangleBounds(
    RenderScenePoint? start,
    RenderScenePoint? end,
  ) {
    if (!isUsableRectangle(start, end)) return null;
    return RenderSceneBounds.normalized(
      min: RenderScenePoint(
        x: start!.x < end!.x ? start.x : end.x,
        y: start.y < end.y ? start.y : end.y,
        z: 0,
      ),
      max: RenderScenePoint(
        x: start.x > end.x ? start.x : end.x,
        y: start.y > end.y ? start.y : end.y,
        z: 0,
      ),
    );
  }

  static List<RenderScenePoint>? wallBoundaryPolygon(
    RenderScene scene,
    Iterable<int> wallIds, {
    double toleranceMeters = 0.45,
  }) {
    final walls = scene.objects
        .where((object) => wallIds.contains(object.elementId))
        .where((object) => object.kindKey == 'wall')
        .toList(growable: false);
    return RenderSceneEditor.surfacePolygonForWalls(
      walls,
      toleranceMeters: toleranceMeters,
    );
  }

  /// Extracts the boundary footprint polygon for a Floor, Ceiling or Roof.
  /// Reads metadata['footprint_points'] if available, or falls back to bounds corners.
  static List<RenderScenePoint> extractSurfaceFootprint(RenderSceneObject object) {
    final raw = object.metadata['footprint_points'];
    if (raw is List) {
      final points = raw
          .map((entry) => entry is Map<String, dynamic>
              ? RenderScenePoint.fromJson(entry)
              : (entry is RenderScenePoint ? entry : null))
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (points.length >= 3) {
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
        return points;
      }
    }
    final bounds = object.bounds;
    return <RenderScenePoint>[
      RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: 0.0),
      RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: 0.0),
      RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: 0.0),
      RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: 0.0),
    ];
  }
}
