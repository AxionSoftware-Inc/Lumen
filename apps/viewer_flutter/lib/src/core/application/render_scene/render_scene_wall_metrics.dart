import 'dart:math' as math;

import 'render_scene_models.dart';

/// Read-only wall centerline and thickness descriptor extracted from a
/// [RenderSceneObject] or raw scene map.
class RenderSceneWallAxisGeometry {
  const RenderSceneWallAxisGeometry({
    required this.start,
    required this.end,
    required this.thickness,
    this.centerline = const <RenderScenePoint>[],
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
  final double thickness;
  final List<RenderScenePoint> centerline;

  List<RenderScenePoint> get path =>
      centerline.length >= 2 ? centerline : <RenderScenePoint>[start, end];

  double get length {
    final points = path;
    var total = 0.0;
    for (var index = 1; index < points.length; index += 1) {
      total += points[index - 1].distanceTo(points[index]);
    }
    return total;
  }

  bool get isCurved => centerline.length >= 3;
}

/// Platform-neutral, read-only wall geometry and metadata extraction helpers
/// shared across analytics, schedules, and viewport layers without depending on
/// the authoring fallback editor.
class RenderSceneWallMetrics {
  const RenderSceneWallMetrics._();

  static const double defaultWallThicknessMeters = 0.30;
  static const double defaultWallHeightMeters = 3.0;

  static RenderSceneWallAxisGeometry? fromObject(RenderSceneObject wall) {
    final metadata = wall.metadata;
    final centerline = curvePointsFromMetadata(metadata);
    final axisStart = RenderScenePoint.fromJson(
      metadata['axis_start'] ?? metadata['axisStart'],
    );
    final axisEnd = RenderScenePoint.fromJson(
      metadata['axis_end'] ?? metadata['axisEnd'],
    );
    final thickness =
        toDouble(metadata['thickness_meters'] ?? metadata['thicknessMeters']);

    if (axisStart != null && axisEnd != null && thickness != null) {
      return RenderSceneWallAxisGeometry(
        start: axisStart,
        end: axisEnd,
        thickness: thickness,
        centerline: centerline,
      );
    }

    // Native EngineApi serializes the axis as scalar string metadata. Keep
    // this path in sync with fromMap so read-only queries preserve the
    // authoritative wall direction too.
    final startX = toDouble(metadata['start_x'] ?? metadata['startX']);
    final startY = toDouble(metadata['start_y'] ?? metadata['startY']);
    final endX = toDouble(metadata['end_x'] ?? metadata['endX']);
    final endY = toDouble(metadata['end_y'] ?? metadata['endY']);
    if (startX != null &&
        startY != null &&
        endX != null &&
        endY != null &&
        thickness != null) {
      final levelZ =
          toDouble(metadata['elevation_meters'] ?? metadata['elevationMeters']) ??
              toDouble(metadata['start_z'] ?? metadata['startZ']) ??
              (wall.bounds.isFinite ? wall.bounds.min.z : 0.0);
      return RenderSceneWallAxisGeometry(
        start: RenderScenePoint(x: startX, y: startY, z: levelZ),
        end: RenderScenePoint(x: endX, y: endY, z: levelZ),
        thickness: thickness,
        centerline: centerline,
      );
    }

    final bounds = wall.bounds;
    if (!bounds.isFinite) {
      return null;
    }

    final width = bounds.width;
    final depth = bounds.depth;

    if (width >= depth) {
      return RenderSceneWallAxisGeometry(
        start: RenderScenePoint(
          x: bounds.min.x,
          y: (bounds.min.y + bounds.max.y) * 0.5,
          z: 0,
        ),
        end: RenderScenePoint(
          x: bounds.max.x,
          y: (bounds.min.y + bounds.max.y) * 0.5,
          z: 0,
        ),
        thickness: depth,
      );
    }

    return RenderSceneWallAxisGeometry(
      start: RenderScenePoint(
        x: (bounds.min.x + bounds.max.x) * 0.5,
        y: bounds.min.y,
        z: 0,
      ),
      end: RenderScenePoint(
        x: (bounds.min.x + bounds.max.x) * 0.5,
        y: bounds.max.y,
        z: 0,
      ),
      thickness: width,
    );
  }

  static RenderSceneWallAxisGeometry? fromMap(Map<String, Object?> wallObject) {
    final metadata = wallObject['metadata'];
    final metadataMap = metadata is Map ? metadata : null;
    final centerline = curvePointsFromMetadata(metadataMap);
    final axisStart = RenderScenePoint.fromJson(
      metadataMap?['axis_start'] ?? metadataMap?['axisStart'],
    );
    final axisEnd = RenderScenePoint.fromJson(
      metadataMap?['axis_end'] ?? metadataMap?['axisEnd'],
    );
    final thickness = toDouble(
      metadataMap?['thickness_meters'] ?? metadataMap?['thicknessMeters'],
    );
    if (axisStart != null && axisEnd != null && thickness != null) {
      return RenderSceneWallAxisGeometry(
        start: axisStart,
        end: axisEnd,
        thickness: thickness,
        centerline: centerline,
      );
    }

    final startX = toDouble(metadataMap?['start_x'] ?? metadataMap?['startX']);
    final startY = toDouble(metadataMap?['start_y'] ?? metadataMap?['startY']);
    final endX = toDouble(metadataMap?['end_x'] ?? metadataMap?['endX']);
    final endY = toDouble(metadataMap?['end_y'] ?? metadataMap?['endY']);
    if (startX != null &&
        startY != null &&
        endX != null &&
        endY != null &&
        thickness != null) {
      final wallBounds = boundsFromMap(wallObject);
      final levelZ = toDouble(
              metadataMap?['elevation_meters'] ?? metadataMap?['elevationMeters']) ??
          toDouble(metadataMap?['start_z'] ?? metadataMap?['startZ']) ??
          (wallBounds != null && wallBounds.isFinite ? wallBounds.min.z : 0.0);
      return RenderSceneWallAxisGeometry(
        start: RenderScenePoint(x: startX, y: startY, z: levelZ),
        end: RenderScenePoint(x: endX, y: endY, z: levelZ),
        thickness: thickness,
        centerline: centerline,
      );
    }

    final bounds = boundsFromMap(wallObject);
    if (bounds == null || !bounds.isFinite) {
      return null;
    }
    final width = bounds.width;
    final depth = bounds.depth;
    if (width >= depth) {
      return RenderSceneWallAxisGeometry(
        start: RenderScenePoint(
          x: bounds.min.x,
          y: (bounds.min.y + bounds.max.y) * 0.5,
          z: bounds.min.z,
        ),
        end: RenderScenePoint(
          x: bounds.max.x,
          y: (bounds.min.y + bounds.max.y) * 0.5,
          z: bounds.min.z,
        ),
        thickness: depth,
      );
    }

    return RenderSceneWallAxisGeometry(
      start: RenderScenePoint(
        x: (bounds.min.x + bounds.max.x) * 0.5,
        y: bounds.min.y,
        z: bounds.min.z,
      ),
      end: RenderScenePoint(
        x: (bounds.min.x + bounds.max.x) * 0.5,
        y: bounds.max.y,
        z: bounds.min.z,
      ),
      thickness: width,
    );
  }

  static RenderSceneBounds? boundsFromMap(Map<String, Object?> object) {
    final bounds = RenderSceneBounds.fromJson(object['bounds']);
    if (bounds != null) {
      return bounds;
    }
    final mesh = object['mesh'];
    if (mesh is! Map) {
      return null;
    }
    final rawPositions = mesh['positions'];
    if (rawPositions is! List) {
      return null;
    }
    final points = rawPositions
        .map(RenderScenePoint.fromJson)
        .whereType<RenderScenePoint>()
        .toList(growable: false);
    if (points.isEmpty) {
      return null;
    }
    return RenderSceneBounds.union(
      points.map(
        (point) => RenderSceneBounds.normalized(min: point, max: point),
      ),
    );
  }

  static List<RenderScenePoint> curvePointsFromMetadata(Object? rawMetadata) {
    if (rawMetadata is! Map) {
      return const <RenderScenePoint>[];
    }
    final raw = rawMetadata['curve_points'] ?? rawMetadata['curvePoints'];
    if (raw is String && raw.isNotEmpty) {
      final points = <RenderScenePoint>[];
      for (final token in raw.split(';')) {
        final values = token.split(',');
        if (values.length != 2) continue;
        final x = double.tryParse(values[0]);
        final y = double.tryParse(values[1]);
        if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
        points.add(RenderScenePoint(x: x, y: y, z: 0.0));
      }
      if (points.length >= 2) {
        return List<RenderScenePoint>.unmodifiable(points);
      }
    }

    if (rawMetadata['curve_kind']?.toString().toLowerCase() == 'arc' ||
        rawMetadata['curve_radius_meters'] != null ||
        rawMetadata['curveRadiusMeters'] != null) {
      final centerX = toDouble(
          rawMetadata['curve_center_x'] ?? rawMetadata['curveCenterX']);
      final centerY = toDouble(
          rawMetadata['curve_center_y'] ?? rawMetadata['curveCenterY']);
      final radius = toDouble(rawMetadata['curve_radius_meters'] ??
          rawMetadata['curveRadiusMeters']);
      final sweep = toDouble(rawMetadata['curve_sweep_radians'] ??
          rawMetadata['curveSweepRadians']);
      final startX = toDouble(rawMetadata['start_x'] ?? rawMetadata['startX']);
      final startY = toDouble(rawMetadata['start_y'] ?? rawMetadata['startY']);
      final endX = toDouble(rawMetadata['end_x'] ?? rawMetadata['endX']);
      final endY = toDouble(rawMetadata['end_y'] ?? rawMetadata['endY']);
      if (centerX != null &&
          centerY != null &&
          radius != null &&
          sweep != null &&
          radius > 1e-6 &&
          sweep.abs() > 1e-6) {
        final start = (startX != null && startY != null)
            ? RenderScenePoint(x: startX, y: startY, z: 0)
            : null;
        final end = (endX != null && endY != null)
            ? RenderScenePoint(x: endX, y: endY, z: 0)
            : null;
        final startAngle = start != null
            ? math.atan2(start.y - centerY, start.x - centerX)
            : (toDouble(rawMetadata['curve_start_angle_radians'] ??
                    rawMetadata['curveStartAngleRadians']) ??
                0.0);
        final count =
            math.max(8, math.min(48, (radius * sweep.abs() / 0.18).ceil()));
        final arcPoints = <RenderScenePoint>[
          for (var i = 0; i <= count; i++)
            RenderScenePoint(
              x: centerX + radius * math.cos(startAngle + sweep * i / count),
              y: centerY + radius * math.sin(startAngle + sweep * i / count),
              z: start?.z ?? 0.0,
            ),
        ];
        if (start != null) arcPoints[0] = start;
        if (end != null) arcPoints[arcPoints.length - 1] = end;
        return List<RenderScenePoint>.unmodifiable(arcPoints);
      }
    }

    return const <RenderScenePoint>[];
  }

  static double? wallLength(RenderSceneObject wall) => fromObject(wall)?.length;

  static double? wallThickness(RenderSceneObject wall) =>
      fromObject(wall)?.thickness;

  static double? toDouble(Object? value) {
    if (value is num && value.isFinite) {
      return value.toDouble();
    }
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      if (parsed != null && parsed.isFinite) {
        return parsed;
      }
    }
    return null;
  }

  static int? toInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num && value.isFinite) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value.trim());
    }
    return null;
  }
}
