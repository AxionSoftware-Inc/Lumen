import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../scene/render_scene_editor.dart';

/// Snapping resolution for placing or moving a family instance in a 2D floor plan.
final class FamilyWallSnapResult {
  const FamilyWallSnapResult({
    required this.snappedPoint,
    required this.snappedDelta,
    required this.isSnappedToWall,
    this.snappedWall,
    this.snapGuideStart,
    this.snapGuideEnd,
  });

  final RenderScenePoint snappedPoint;
  final RenderScenePoint snappedDelta;
  final bool isSnappedToWall;
  final RenderSceneObject? snappedWall;
  final RenderScenePoint? snapGuideStart;
  final RenderScenePoint? snapGuideEnd;
}

final class FamilyWallSnapping {
  const FamilyWallSnapping._();

  static const double defaultSnapToleranceMeters = 0.40;

  /// Snaps a candidate move point of [target] to nearby walls in [scene].
  ///
  /// The family's outer bounding envelope aligns flush against the wall
  /// interior or exterior face. If near a corner (junction of two walls),
  /// it will snap flush to both walls.
  static FamilyWallSnapResult snapPoint({
    required RenderScene scene,
    required RenderSceneObject target,
    required RenderScenePoint rawPoint,
    required RenderScenePoint anchorPoint,
    int? activeLevelId,
    double snapToleranceMeters = defaultSnapToleranceMeters,
  }) {
    if (!rawPoint.isFinite || !anchorPoint.isFinite) {
      return FamilyWallSnapResult(
        snappedPoint: rawPoint,
        snappedDelta: rawPoint - anchorPoint,
        isSnappedToWall: false,
      );
    }

    final rawDelta = rawPoint - anchorPoint;
    final initialCenter = target.bounds.center;
    var candidateCenter = RenderScenePoint(
      x: initialCenter.x + rawDelta.x,
      y: initialCenter.y + rawDelta.y,
      z: initialCenter.z,
    );

    final width = target.bounds.width > 0.05 ? target.bounds.width : 0.8;
    final depth = target.bounds.depth > 0.05 ? target.bounds.depth : 0.8;
    final halfW = width * 0.5;
    final halfD = depth * 0.5;

    // Collect all valid walls on the same level (or active scene)
    final walls = scene.objects.where((obj) {
      if (obj.kindKey != 'wall') return false;
      if (activeLevelId != null &&
          obj.levelId != null &&
          obj.levelId != activeLevelId) {
        return false;
      }
      return true;
    }).toList();

    if (walls.isEmpty) {
      return FamilyWallSnapResult(
        snappedPoint: rawPoint,
        snappedDelta: rawDelta,
        isSnappedToWall: false,
      );
    }

    RenderSceneObject? primaryWall;
    RenderScenePoint? guideStart;
    RenderScenePoint? guideEnd;
    var snappedAny = false;

    // Find the closest wall face to snap to
    double bestDistance = double.infinity;
    RenderScenePoint? bestAdjustment;
    RenderSceneObject? bestWall;
    RenderScenePoint? bestGuideStart;
    RenderScenePoint? bestGuideEnd;
    RenderScenePoint? primaryWallNormal;

    for (final wall in walls) {
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      if (start == null || end == null) continue;

      final thickness = RenderSceneEditor.wallThickness(wall) ?? 0.20;
      final halfThick = thickness * 0.5;

      final dx = end.x - start.x;
      final dy = end.y - start.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-4) continue;

      final ux = dx / len;
      final uy = dy / len;
      final nx = -uy;
      final ny = ux;

      final vx = candidateCenter.x - start.x;
      final vy = candidateCenter.y - start.y;

      final t = vx * ux + vy * uy; // distance along wall
      final d = vx * nx + vy * ny; // perpendicular distance from axis

      // Family half-extent along wall normal
      final extentN = halfW * nx.abs() + halfD * ny.abs();
      final extentU = halfW * ux.abs() + halfD * uy.abs();

      // Check if candidate is longitudinally reachable along the wall
      if (t < -extentU - 0.25 || t > len + extentU + 0.25) {
        continue;
      }

      // Wall faces are at +halfThick and -halfThick
      final dTargetPos = halfThick + extentN;
      final dTargetNeg = -halfThick - extentN;

      final errPos = (d - dTargetPos).abs();
      final errNeg = (d - dTargetNeg).abs();

      final minErr = math.min(errPos, errNeg);
      if (minErr < snapToleranceMeters && minErr < bestDistance) {
        bestDistance = minErr;
        bestWall = wall;
        final targetD = errPos < errNeg ? dTargetPos : dTargetNeg;
        final deltaPerp = targetD - d;

        // Longitudinal adjustment: if near corners, snap flush to corner
        var deltaU = 0.0;
        if ((t - extentU).abs() < 0.25) {
          deltaU = extentU - t;
        } else if ((t + extentU - len).abs() < 0.25) {
          deltaU = (len - extentU) - t;
        }

        bestAdjustment = RenderScenePoint(
          x: deltaPerp * nx + deltaU * ux,
          y: deltaPerp * ny + deltaU * uy,
          z: 0.0,
        );
        primaryWallNormal = RenderScenePoint(x: nx, y: ny, z: 0.0);

        // Guide line along the wall face
        final faceOffset = errPos < errNeg ? halfThick : -halfThick;
        bestGuideStart = RenderScenePoint(
          x: start.x + faceOffset * nx,
          y: start.y + faceOffset * ny,
          z: start.z,
        );
        bestGuideEnd = RenderScenePoint(
          x: end.x + faceOffset * nx,
          y: end.y + faceOffset * ny,
          z: end.z,
        );
      }
    }

    if (bestAdjustment != null) {
      candidateCenter = RenderScenePoint(
        x: candidateCenter.x + bestAdjustment.x,
        y: candidateCenter.y + bestAdjustment.y,
        z: candidateCenter.z,
      );
      primaryWall = bestWall;
      guideStart = bestGuideStart;
      guideEnd = bestGuideEnd;
      snappedAny = true;

      // Second pass: check for perpendicular wall (corner snapping)
      if (primaryWallNormal != null) {
        double bestCornerDist = double.infinity;
        RenderScenePoint? cornerAdjustment;

        for (final wall in walls) {
          if (wall.elementId == primaryWall?.elementId) continue;
          final start = RenderSceneEditor.wallStartPoint(wall);
          final end = RenderSceneEditor.wallEndPoint(wall);
          if (start == null || end == null) continue;

          final dx = end.x - start.x;
          final dy = end.y - start.y;
          final len = math.sqrt(dx * dx + dy * dy);
          if (len < 1e-4) continue;

          final ux = dx / len;
          final uy = dy / len;
          final nx = -uy;
          final ny = ux;

          // Must be roughly perpendicular to the first wall: dot product of normals ~ 0
          final dotNormals = nx * primaryWallNormal.x + ny * primaryWallNormal.y;
          if (dotNormals.abs() > 0.3) continue;

          final vx = candidateCenter.x - start.x;
          final vy = candidateCenter.y - start.y;
          final t = vx * ux + vy * uy;
          final d = vx * nx + vy * ny;

          final extentN = halfW * nx.abs() + halfD * ny.abs();
          final extentU = halfW * ux.abs() + halfD * uy.abs();

          if (t < -extentU - 0.25 || t > len + extentU + 0.25) continue;

          final dTargetPos = (RenderSceneEditor.wallThickness(wall) ?? 0.20) * 0.5 + extentN;
          final dTargetNeg = -(RenderSceneEditor.wallThickness(wall) ?? 0.20) * 0.5 - extentN;

          final errPos = (d - dTargetPos).abs();
          final errNeg = (d - dTargetNeg).abs();
          final minErr = math.min(errPos, errNeg);

          if (minErr < snapToleranceMeters && minErr < bestCornerDist) {
            bestCornerDist = minErr;
            final targetD = errPos < errNeg ? dTargetPos : dTargetNeg;
            final deltaPerp = targetD - d;
            cornerAdjustment = RenderScenePoint(
              x: deltaPerp * nx,
              y: deltaPerp * ny,
              z: 0.0,
            );
          }
        }

        if (cornerAdjustment != null) {
          candidateCenter = RenderScenePoint(
            x: candidateCenter.x + cornerAdjustment.x,
            y: candidateCenter.y + cornerAdjustment.y,
            z: candidateCenter.z,
          );
        }
      }
    }

    final finalDelta = candidateCenter - initialCenter;
    final finalPoint = anchorPoint + finalDelta;

    return FamilyWallSnapResult(
      snappedPoint: finalPoint,
      snappedDelta: finalDelta,
      isSnappedToWall: snappedAny,
      snappedWall: primaryWall,
      snapGuideStart: guideStart,
      snapGuideEnd: guideEnd,
    );
  }
}
