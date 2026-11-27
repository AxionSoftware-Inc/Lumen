part of '../legacy_render_scene_editor.dart';

List<RenderScenePoint> _wallProfilePolygon(
  _WallEntry wall,
  List<_WallEntry> allWalls,
) {
  final start = wall.geometry.start;
  final end = wall.geometry.end;
  final length = wall.geometry.length;
  final thickness = wall.geometry.thickness;
  final halfThickness = thickness * 0.5;

  if (length <= 1e-6) {
    return const <RenderScenePoint>[];
  }

  final axisUnit = _unit3(end - start);
  final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0.0);

  // Helper to resolve the two corners (left and right looking from point into wall)
  // for an endpoint of this wall (either start or end).
  ({RenderScenePoint left, RenderScenePoint right}) resolveEndpointCorners({
    required RenderScenePoint point,
    required bool isStart,
  }) {
    // Unit vector pointing from 'point' into the interior of the wall
    final inward = isStart
        ? axisUnit
        : RenderScenePoint(x: -axisUnit.x, y: -axisUnit.y, z: 0.0);
    // Left and right normals relative to inward direction
    final leftNorm = RenderScenePoint(x: -inward.y, y: inward.x, z: 0.0);
    final rightNorm = RenderScenePoint(x: inward.y, y: -inward.x, z: 0.0);

    // Default square cap corners
    final cornerL = point + leftNorm.scale(halfThickness);
    final cornerR = point + rightNorm.scale(halfThickness);

    // 1. Check for other walls sharing this exact endpoint (within 0.08m)
    final sharedWalls = <({_WallEntry entry, RenderScenePoint dirAway, double halfThick})>[];
    for (final other in allWalls) {
      if (other.objectId == wall.objectId) continue;
      final dStart = point.distanceTo(other.geometry.start);
      final dEnd = point.distanceTo(other.geometry.end);
      if (dStart <= 0.08 || dEnd <= 0.08) {
        final away = dStart <= 0.08
            ? _unit2(other.geometry.end - other.geometry.start)
            : _unit2(other.geometry.start - other.geometry.end);
        if (away.x.abs() > 1e-9 || away.y.abs() > 1e-9) {
          sharedWalls.add((
            entry: other,
            dirAway: away,
            halfThick: other.geometry.thickness * 0.5,
          ));
        }
      }
    }

    if (sharedWalls.isNotEmpty) {
      if (sharedWalls.length == 1) {
        // Two-wall corner (L-join) or collinear continuation
        final other = sharedWalls.first;
        final cosAngle = _dot2(inward, other.dirAway);
        if (cosAngle <= -0.99) {
          // Collinear continuation: flat square cut
          return (left: cornerL, right: cornerR);
        }

        final cross = _cross2(inward, other.dirAway);
        if (cross.abs() > 1e-4) {
          // Left and right face lines for this wall
          final lineL_pt = point + leftNorm.scale(halfThickness);
          final lineR_pt = point + rightNorm.scale(halfThickness);

          // Left and right face lines for the other wall
          final otherLeftNorm = RenderScenePoint(x: -other.dirAway.y, y: other.dirAway.x, z: 0.0);
          final otherRightNorm = RenderScenePoint(x: other.dirAway.y, y: -other.dirAway.x, z: 0.0);
          final otherL_pt = point + otherLeftNorm.scale(other.halfThick);
          final otherR_pt = point + otherRightNorm.scale(other.halfThick);

          if (cross > 0) {
            // Turning CCW: Left of this wall meets Right of other wall (inside corner)
            // Right of this wall meets Left of other wall (outer corner)
            final qInner = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              otherR_pt,
              otherR_pt + other.dirAway,
            );
            final qOuter = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              otherL_pt,
              otherL_pt + other.dirAway,
            );

            if (qInner != null && qOuter != null) {
              final maxExt = math.max(halfThickness, other.halfThick) * 3.0;
              final outerClamped = (qOuter.distanceTo(point) > maxExt)
                  ? point + _unit2(qOuter - point).scale(maxExt)
                  : qOuter;
              return (left: qInner, right: outerClamped);
            }
          } else {
            // Turning CW: Right of this wall meets Left of other wall (inside corner)
            // Left of this wall meets Right of other wall (outer corner)
            final qInner = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              otherL_pt,
              otherL_pt + other.dirAway,
            );
            final qOuter = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              otherR_pt,
              otherR_pt + other.dirAway,
            );

            if (qInner != null && qOuter != null) {
              final maxExt = math.max(halfThickness, other.halfThick) * 3.0;
              final outerClamped = (qOuter.distanceTo(point) > maxExt)
                  ? point + _unit2(qOuter - point).scale(maxExt)
                  : qOuter;
              return (left: outerClamped, right: qInner);
            }
          }
        }
      } else {
        // Multi-wall junction (3 or more walls meeting at point)
        // Check if there is a collinear pair among all walls meeting here
        final allDirs = <({int id, RenderScenePoint dir, double halfT})>[
          (id: wall.objectId, dir: inward, halfT: halfThickness),
          for (final sw in sharedWalls)
            (id: sw.entry.objectId, dir: sw.dirAway, halfT: sw.halfThick),
        ];

        int? collinearIdA;
        int? collinearIdB;
        for (var i = 0; i < allDirs.length; i++) {
          for (var j = i + 1; j < allDirs.length; j++) {
            if (_dot2(allDirs[i].dir, allDirs[j].dir) <= -0.96) {
              collinearIdA = allDirs[i].id;
              collinearIdB = allDirs[j].id;
              break;
            }
          }
          if (collinearIdA != null) break;
        }

        if (collinearIdA != null && collinearIdB != null) {
          // A continuous through-wall exists
          if (wall.objectId == collinearIdA || wall.objectId == collinearIdB) {
            // This wall is part of the continuous through-wall: keep clean flat seam
            return (left: cornerL, right: cornerR);
          } else {
            // This wall is a branch: butt flush against the continuous through-wall face
            final throughDir = allDirs.firstWhere((d) => d.id == collinearIdA).dir;
            final throughHalfT = allDirs.firstWhere((d) => d.id == collinearIdA).halfT;
            final throughNormal = RenderScenePoint(x: -throughDir.y, y: throughDir.x, z: 0.0);
            final sideSign = _dot2(inward, throughNormal) >= 0 ? 1.0 : -1.0;
            final facePt = point + throughNormal.scale(throughHalfT * sideSign);

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);
            final intL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              facePt,
              facePt + throughDir,
            );
            final intR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              facePt,
              facePt + throughDir,
            );
            if (intL != null &&
                intR != null &&
                intL.distanceTo(point) <= throughHalfT * 3.0 &&
                intR.distanceTo(point) <= throughHalfT * 3.0) {
              return (left: intL, right: intR);
            }
          }
        } else {
          // No collinear pair (e.g. Y-junction): sort CCW by angle
          allDirs.sort((a, b) =>
              math.atan2(a.dir.y, a.dir.x).compareTo(math.atan2(b.dir.y, b.dir.x)));
          final myIdx = allDirs.indexWhere((d) => d.id == wall.objectId);
          if (myIdx >= 0) {
            final prev = allDirs[(myIdx - 1 + allDirs.length) % allDirs.length];
            final next = allDirs[(myIdx + 1) % allDirs.length];

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);

            final nextR_pt = point +
                RenderScenePoint(x: next.dir.y, y: -next.dir.x, z: 0.0)
                    .scale(next.halfT);
            final prevL_pt = point +
                RenderScenePoint(x: -prev.dir.y, y: prev.dir.x, z: 0.0)
                    .scale(prev.halfT);

            final qL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              nextR_pt,
              nextR_pt + next.dir,
            );
            final qR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              prevL_pt,
              prevL_pt + prev.dir,
            );
            final maxR = math.max(
                    halfThickness, math.max(next.halfT, prev.halfT)) *
                2.5;

            final finalL =
                (qL != null && qL.distanceTo(point) <= maxR) ? qL : cornerL;
            final finalR =
                (qR != null && qR.distanceTo(point) <= maxR) ? qR : cornerR;
            return (left: finalL, right: finalR);
          }
        }
      }
    } else {
      // 2. Check if 'point' abuts the body of another wall (T-junction butt)
      for (final other in allWalls) {
        if (other.objectId == wall.objectId) continue;
        final oStart = other.geometry.start;
        final oEnd = other.geometry.end;
        final oAxis = oEnd - oStart;
        final oLen = other.geometry.length;
        if (oLen <= 1e-6) continue;
        final oDir = _unit2(oAxis);
        final t = _dot2(point - oStart, oDir);
        if (t > 0.05 && t < oLen - 0.05) {
          final oNorm = RenderScenePoint(x: -oDir.y, y: oDir.x, z: 0.0);
          final perpDist = _dot2(point - oStart, oNorm);
          if (perpDist.abs() <= other.geometry.thickness * 0.5 + 0.10) {
            // Point lies on this other wall's body: butt flush against its face
            final oHalfT = other.geometry.thickness * 0.5;
            final sideSign = _dot2(inward, oNorm) >= 0 ? 1.0 : -1.0;
            final facePt = oStart + oDir.scale(t) + oNorm.scale(oHalfT * sideSign);

            final lineL_pt = point + leftNorm.scale(halfThickness);
            final lineR_pt = point + rightNorm.scale(halfThickness);

            final intL = _planLineIntersection(
              lineL_pt,
              lineL_pt + inward,
              facePt,
              facePt + oDir,
            );
            final intR = _planLineIntersection(
              lineR_pt,
              lineR_pt + inward,
              facePt,
              facePt + oDir,
            );
            if (intL != null &&
                intR != null &&
                intL.distanceTo(point) <= oHalfT * 3.0 &&
                intR.distanceTo(point) <= oHalfT * 3.0) {
              return (left: intL, right: intR);
            }
          }
        }
      }
    }

    return (left: cornerL, right: cornerR);
  }

  final startCorners = resolveEndpointCorners(point: start, isStart: true);
  final endCorners = resolveEndpointCorners(point: end, isStart: false);

  // Return standard counterclockwise profile polygon:
  // [startRight, endRight, endLeft, startLeft]
  return <RenderScenePoint>[
    startCorners.right,
    endCorners.left,
    endCorners.right,
    startCorners.left,
  ];
}
