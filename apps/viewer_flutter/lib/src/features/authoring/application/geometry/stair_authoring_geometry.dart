import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';

/// Validated straight-run stair preview shared by the stair tool and commit
/// command. The engine still owns the final stair element and mesh.
final class StairRunPreview {
  const StairRunPreview({
    required this.start,
    required this.direction,
    required this.runMeters,
    required this.riseMeters,
    required this.riserCount,
    required this.treadCount,
  });

  final RenderScenePoint start;
  final RenderScenePoint direction;
  final double runMeters;
  final double riseMeters;
  final int riserCount;
  final int treadCount;
}

final class StairLayoutMetrics {
  const StairLayoutMetrics({
    required this.totalRunMeters,
    required this.totalRiseMeters,
    required this.riserCount,
    required this.treadCount,
  });

  final double totalRunMeters;
  final double totalRiseMeters;
  final int riserCount;
  final int treadCount;
}

/// Pure stair constraints. No viewport, engine or widget dependency.
final class StairAuthoringGeometry {
  const StairAuthoringGeometry._();

  static const double standardRiserHeightMeters = 0.175;
  static const double standardTreadDepthMeters = 0.28;

  /// Required total horizontal run (meters) to reach [riseMeters] with
  /// [standardTreadDepthMeters] per tread.
  static double requiredTotalRunMeters({
    required double riseMeters,
    int? explicitTreadCount,
    double riserHeightMeters = standardRiserHeightMeters,
    double treadDepthMeters = standardTreadDepthMeters,
  }) {
    final safeRise = riseMeters > 0.1 ? riseMeters : 3.0;
    final treads = explicitTreadCount != null && explicitTreadCount > 0
        ? explicitTreadCount
        : (safeRise / riserHeightMeters).round().clamp(2, 60);
    return math.max(0.5, treads * treadDepthMeters);
  }

  /// Clamps [candidateEnd] so the segment length from [start] does not exceed
  /// [remainingRunMeters].
  static RenderScenePoint clampStairSegmentEnd({
    required RenderScenePoint start,
    required RenderScenePoint candidateEnd,
    required double remainingRunMeters,
  }) {
    final dx = candidateEnd.x - start.x;
    final dy = candidateEnd.y - start.y;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (!dist.isFinite || dist <= 1e-6) return candidateEnd;
    final maxLen = math.max(0.0, remainingRunMeters);
    if (dist <= maxLen) return candidateEnd;
    final scale = maxLen / dist;
    return RenderScenePoint(
      x: start.x + dx * scale,
      y: start.y + dy * scale,
      z: candidateEnd.z,
    );
  }

  static StairRunPreview? preview({
    required RenderScenePoint start,
    required RenderScenePoint end,
    required RenderSceneLevel baseLevel,
    RenderSceneLevel? topLevel,
    double minimumRunMeters = 0.5,
    double riserHeightMeters = 0.175,
    int? explicitTreadCount,
    double? explicitTotalRiseMeters,
  }) {
    final run = start.distanceTo(end);
    if (!run.isFinite || run < minimumRunMeters) {
      return null;
    }

    final double rise;
    final int risers;
    final int treads;

    if (explicitTotalRiseMeters != null && explicitTotalRiseMeters > 0.05) {
      rise = explicitTotalRiseMeters;
      risers = explicitTreadCount ?? math.max(1, (rise / riserHeightMeters).round());
      treads = explicitTreadCount ?? risers;
    } else if (explicitTreadCount != null && explicitTreadCount > 0) {
      treads = explicitTreadCount;
      risers = treads;
      rise = risers * riserHeightMeters;
    } else {
      final storyRise = topLevel != null
          ? topLevel.elevationMeters - baseLevel.elevationMeters
          : 3.0;
      rise = storyRise > 0.1 ? storyRise : 3.0;
      risers = (rise / riserHeightMeters).round().clamp(1, 60);
      treads = risers;
    }

    return StairRunPreview(
      start: RenderScenePoint(
        x: start.x,
        y: start.y,
        z: baseLevel.elevationMeters,
      ),
      direction: RenderScenePoint(
        x: end.x - start.x,
        y: end.y - start.y,
        z: 0,
      ),
      runMeters: run,
      riseMeters: rise,
      riserCount: risers,
      treadCount: treads,
    );
  }

  static StairLayoutMetrics? layoutMetrics({
    required List<RenderScenePoint> pathPoints,
    required int requiredPointCount,
    required RenderSceneLevel baseLevel,
    RenderSceneLevel? topLevel,
    double minimumRunMeters = 0.5,
    double targetRiserMeters = 0.18,
    double targetTreadMeters = 0.28,
    int? explicitTreadCount,
    double? explicitTotalRiseMeters,
  }) {
    if (pathPoints.length < requiredPointCount) return null;
    var totalRun = 0.0;
    for (var index = 1; index < pathPoints.length; index += 1) {
      final segment = pathPoints[index].distanceTo(pathPoints[index - 1]);
      if (!segment.isFinite) return null;
      totalRun += segment;
    }
    if (!totalRun.isFinite || totalRun < minimumRunMeters) {
      return null;
    }

    final double rise;
    final int risers;
    final int treads;

    if (explicitTotalRiseMeters != null && explicitTotalRiseMeters > 0.05) {
      rise = explicitTotalRiseMeters;
      risers = explicitTreadCount ?? math.max(1, (rise / targetRiserMeters).round());
      treads = explicitTreadCount ?? math.max(1, (totalRun / targetTreadMeters).round());
    } else if (explicitTreadCount != null && explicitTreadCount > 0) {
      treads = explicitTreadCount;
      risers = treads;
      rise = risers * targetRiserMeters;
    } else {
      final storyRise = topLevel != null
          ? topLevel.elevationMeters - baseLevel.elevationMeters
          : 3.0;
      rise = storyRise > 0.1 ? storyRise : 3.0;
      risers = math.max(1, (rise / targetRiserMeters).round());
      treads = math.max(2, (totalRun / targetTreadMeters).round());
    }

    return StairLayoutMetrics(
      totalRunMeters: totalRun,
      totalRiseMeters: rise,
      riserCount: risers,
      treadCount: treads,
    );
  }
}
