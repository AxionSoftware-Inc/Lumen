import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import '../domain/annotation_store.dart';
import 'annotation_document_controller.dart';

/// A segment inside a continuous chain of dimensions.
final class ChainDimensionSegment {
  const ChainDimensionSegment({
    required this.start,
    required this.end,
    this.referenceAId,
    this.referenceBId,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
  final int? referenceAId;
  final int? referenceBId;

  double get lengthMeters {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }
}

/// Service that builds and commits continuous (chain) dimensions across multiple
/// structural points / grid lines in a single aligned row.
///
/// In Revit/AutoCAD:
/// Clicking a series of grid lines or wall edges projects each successive point
/// onto a shared dimension baseline, creating an aligned chain of individual
/// segments with a consistent offset.
abstract final class ChainDimensionService {
  /// Resolves an aligned sequence of dimension segments from [points] and [references].
  ///
  /// Points are projected onto the baseline established by the first two points
  /// to ensure perfect collinearity of the dimension line.
  static List<ChainDimensionSegment> buildSegments({
    required List<RenderScenePoint> points,
    List<int?> references = const <int?>[],
  }) {
    if (points.length < 2) return const <ChainDimensionSegment>[];

    // Baseline direction vector from P0 to P1
    final p0 = points[0];
    final p1 = points[1];
    var dx = p1.x - p0.x;
    var dy = p1.y - p0.y;
    var dz = p1.z - p0.z;
    final baseLength = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (baseLength < 1e-6) return const <ChainDimensionSegment>[];

    final ux = dx / baseLength;
    final uy = dy / baseLength;
    final uz = dz / baseLength;

    // Project all points onto the baseline axis
    final projected = <RenderScenePoint>[];
    for (final pt in points) {
      final vX = pt.x - p0.x;
      final vY = pt.y - p0.y;
      final vZ = pt.z - p0.z;
      final t = vX * ux + vY * uy + vZ * uz;
      projected.add(RenderScenePoint(
        x: p0.x + ux * t,
        y: p0.y + uy * t,
        z: p0.z + uz * t,
      ));
    }

    final segments = <ChainDimensionSegment>[];
    for (var i = 0; i < projected.length - 1; i++) {
      final refA = i < references.length ? references[i] : null;
      final refB = (i + 1) < references.length ? references[i + 1] : null;

      segments.add(ChainDimensionSegment(
        start: projected[i],
        end: projected[i + 1],
        referenceAId: refA,
        referenceBId: refB,
      ));
    }

    return segments;
  }

  /// Commits a chain of linear dimensions into [documentController] with a unified offset.
  /// If [addOverallDimension] is true, adds an overall dimension spanning from first to last point.
  static List<int> commitChain({
    required AnnotationDocumentController documentController,
    required int viewId,
    required int levelId,
    required List<RenderScenePoint> points,
    List<int?> references = const <int?>[],
    double offsetMeters = 0.5,
    bool addOverallDimension = true,
    AnnotationStyle style = const AnnotationStyle(name: 'Chain Dimension'),
  }) {
    final segments = buildSegments(points: points, references: references);
    if (segments.isEmpty) return const <int>[];

    final createdIds = <int>[];

    for (final seg in segments) {
      final anchor = RenderScenePoint(
        x: (seg.start.x + seg.end.x) * 0.5,
        y: (seg.start.y + seg.end.y) * 0.5,
        z: (seg.start.z + seg.end.z) * 0.5,
      );

      final id = documentController.addLinearDimension(
        viewId: viewId,
        levelId: levelId,
        anchorX: anchor.x,
        anchorY: anchor.y,
        anchorZ: anchor.z,
        startX: seg.start.x,
        startY: seg.start.y,
        startZ: seg.start.z,
        endX: seg.end.x,
        endY: seg.end.y,
        endZ: seg.end.z,
        referenceAId: seg.referenceAId,
        referenceBId: seg.referenceBId,
        offsetMeters: offsetMeters,
        style: style,
      );
      createdIds.add(id);
    }

    if (addOverallDimension && points.length > 2) {
      final first = points.first;
      final last = points.last;
      final overallRefA = references.isNotEmpty ? references.first : null;
      final overallRefB = references.isNotEmpty ? references.last : null;

      final id = documentController.addLinearDimension(
        viewId: viewId,
        levelId: levelId,
        anchorX: (first.x + last.x) * 0.5,
        anchorY: (first.y + last.y) * 0.5,
        anchorZ: (first.z + last.z) * 0.5,
        startX: first.x,
        startY: first.y,
        startZ: first.z,
        endX: last.x,
        endY: last.y,
        endZ: last.z,
        referenceAId: overallRefA,
        referenceBId: overallRefB,
        // Overall dimension sits slightly further out
        offsetMeters: offsetMeters + 0.35,
        style: style,
      );
      createdIds.add(id);
    }

    return createdIds;
  }
}
