import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';

/// Calculation outcome of an angular dimension.
final class AngularDimensionOutcome {
  const AngularDimensionOutcome({
    required this.vertex,
    required this.ray1,
    required this.ray2,
    required this.angleDegrees,
    required this.angleRadians,
    required this.startAngleRadians,
    required this.sweepAngleRadians,
    required this.arcRadius,
    required this.arcMidpoint,
    required this.label,
  });

  final RenderScenePoint vertex;
  final RenderScenePoint ray1;
  final RenderScenePoint ray2;
  final double angleDegrees;
  final double angleRadians;
  final double startAngleRadians;
  final double sweepAngleRadians;
  final double arcRadius;
  final RenderScenePoint arcMidpoint;
  final String label;
}

/// Calculation outcome of a radial dimension.
final class RadialDimensionOutcome {
  const RadialDimensionOutcome({
    required this.center,
    required this.rimPoint,
    required this.radiusMeters,
    required this.label,
    required this.arrowPoint,
  });

  final RenderScenePoint center;
  final RenderScenePoint rimPoint;
  final double radiusMeters;
  final String label;
  final RenderScenePoint arrowPoint;
}

/// Calculation outcome of a diameter dimension.
final class DiameterDimensionOutcome {
  const DiameterDimensionOutcome({
    required this.center,
    required this.start,
    required this.end,
    required this.diameterMeters,
    required this.label,
  });

  final RenderScenePoint center;
  final RenderScenePoint start;
  final RenderScenePoint end;
  final double diameterMeters;
  final String label;
}

/// Calculator for angular, radial, and diameter dimensions for production construction drawings.
abstract final class CurvedDimensionCalculator {
  /// Calculates angular dimension geometry between two rays meeting at [vertex].
  static AngularDimensionOutcome? calculateAngular({
    required RenderScenePoint vertex,
    required RenderScenePoint point1,
    required RenderScenePoint point2,
    double? arcRadiusOverride,
  }) {
    final v1x = point1.x - vertex.x;
    final v1y = point1.y - vertex.y;
    final v2x = point2.x - vertex.x;
    final v2y = point2.y - vertex.y;

    final len1 = math.sqrt(v1x * v1x + v1y * v1y);
    final len2 = math.sqrt(v2x * v2x + v2y * v2y);

    if (len1 < 1e-5 || len2 < 1e-5) return null;

    final a1 = math.atan2(v1y, v1x);
    final a2 = math.atan2(v2y, v2x);

    var sweep = a2 - a1;
    while (sweep < -math.pi) {
      sweep += 2 * math.pi;
    }
    while (sweep > math.pi) {
      sweep -= 2 * math.pi;
    }

    final positiveSweep = sweep.abs();
    final angleDeg = positiveSweep * (180.0 / math.pi);

    final arcRadius = arcRadiusOverride ??
        math.min(len1, len2) * 0.6;
    final midAngle = a1 + sweep * 0.5;

    final arcMid = RenderScenePoint(
      x: vertex.x + math.cos(midAngle) * arcRadius,
      y: vertex.y + math.sin(midAngle) * arcRadius,
      z: (point1.z + point2.z) * 0.5,
    );

    final label = '${angleDeg.toStringAsFixed(1)}°';

    return AngularDimensionOutcome(
      vertex: vertex,
      ray1: point1,
      ray2: point2,
      angleDegrees: angleDeg,
      angleRadians: positiveSweep,
      startAngleRadians: sweep >= 0 ? a1 : a2,
      sweepAngleRadians: positiveSweep,
      arcRadius: arcRadius,
      arcMidpoint: arcMid,
      label: label,
    );
  }

  /// Calculates radial dimension geometry given [center] and [rimPoint] on the curve.
  static RadialDimensionOutcome calculateRadial({
    required RenderScenePoint center,
    required RenderScenePoint rimPoint,
    ProjectUnitSettings units = const ProjectUnitSettings.defaults(),
  }) {
    final dx = rimPoint.x - center.x;
    final dy = rimPoint.y - center.y;
    final dz = rimPoint.z - center.z;
    final radius = math.sqrt(dx * dx + dy * dy + dz * dz);

    final label = 'R ${units.formatLength(radius)}';

    return RadialDimensionOutcome(
      center: center,
      rimPoint: rimPoint,
      radiusMeters: radius,
      label: label,
      arrowPoint: rimPoint,
    );
  }

  /// Calculates diameter dimension geometry given [center] and [pointOnCurve].
  static DiameterDimensionOutcome calculateDiameter({
    required RenderScenePoint center,
    required RenderScenePoint pointOnCurve,
    ProjectUnitSettings units = const ProjectUnitSettings.defaults(),
  }) {
    final dx = pointOnCurve.x - center.x;
    final dy = pointOnCurve.y - center.y;
    final dz = pointOnCurve.z - center.z;
    final radius = math.sqrt(dx * dx + dy * dy + dz * dz);
    final diameter = radius * 2.0;

    final opposite = RenderScenePoint(
      x: center.x - dx,
      y: center.y - dy,
      z: center.z - dz,
    );

    final label = 'Ø ${units.formatLength(diameter)}';

    return DiameterDimensionOutcome(
      center: center,
      start: opposite,
      end: pointOnCurve,
      diameterMeters: diameter,
      label: label,
    );
  }
}
