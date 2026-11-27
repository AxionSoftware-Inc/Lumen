import 'dart:async';
import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'wall_tool_controller.dart';

/// Handles live move/stretch previews for straight and curved walls and atomic
/// wall axis commits.
class WallMovePreviewHandler {
  const WallMovePreviewHandler({
    required this.draftSession,
    required this.viewportController,
    required this.authoringCommands,
    required this.wallSnapIndexFor,
    required this.draftLinePoint,
  });

  final ViewerDraftSessionController draftSession;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final WallSnapIndex? Function({int? excludeWallId}) wallSnapIndexFor;
  final RenderScenePoint Function({
    int? excludeWallId,
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap,
  }) draftLinePoint;

  void updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) {
    final anchor = draftSession.moveAnchorPoint;
    final originalStart = draftSession.moveWallOriginalStart;
    final originalEnd = draftSession.moveWallOriginalEnd;
    if (anchor == null || originalStart == null || originalEnd == null) {
      return;
    }

    final originalArc = RenderSceneQueries.wallArcGeometry(wall);
    if (originalArc != null && originalArc.points.length >= 3) {
      _updateCurvedWallMovePreview(
        scene: scene,
        wall: wall,
        point: point,
        anchor: anchor,
        originalStart: originalStart,
        originalEnd: originalEnd,
        originalArc: originalArc,
      );
      return;
    }

    final constrainedPoint = draftSession.wallMoveMode == WallMoveMode.translate
        ? WallAuthoringGeometry.projectToWallNormal(
            point,
            anchor: anchor,
            start: originalStart,
            end: originalEnd,
          )
        : point;
    final wallSnapIndex = wallSnapIndexFor(excludeWallId: wall.elementId);

    final (nextStart, nextEnd) =
        draftSession.wallMoveMode == WallMoveMode.translate
            ? _updateStraightWallTranslatePreview(
                scene: scene,
                wall: wall,
                constrainedPoint: constrainedPoint,
                anchor: anchor,
                originalStart: originalStart,
                originalEnd: originalEnd,
                wallSnapIndex: wallSnapIndex,
              )
            : _updateStraightWallEndpointPreview(
                scene: scene,
                wall: wall,
                constrainedPoint: constrainedPoint,
                originalStart: originalStart,
                originalEnd: originalEnd,
                wallSnapIndex: wallSnapIndex,
              );

    draftSession.draftWallStart = nextStart;
    draftSession.draftWallEnd = nextEnd;
    final updates = RenderSceneQueries.wallAxisUpdatesForJoin(
      scene: scene,
      wall: wall,
      start: nextStart,
      end: nextEnd,
    );
    final joinedList = updates.entries
        .where((entry) => entry.key != wall.elementId)
        .map((entry) => (start: entry.value.start, end: entry.value.end))
        .toList(growable: false);
    viewportController.setWallDraft(
      nextStart,
      nextEnd,
      joinedWalls: joinedList.isEmpty ? null : joinedList,
    );
  }

  void _updateCurvedWallMovePreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
    required RenderScenePoint anchor,
    required RenderScenePoint originalStart,
    required RenderScenePoint originalEnd,
    required WallArcGeometry originalArc,
  }) {
    final originalControl = originalArc.points[originalArc.points.length ~/ 2];
    if (draftSession.wallMoveMode == WallMoveMode.startHandle) {
      var nextStart = draftLinePoint(
        rawPoint: point,
        referenceStart: originalEnd,
        excludeWallId: wall.elementId,
        useOrthogonalSnap: true,
      );
      nextStart = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        nextStart,
        originalStart,
        snapIndex: wallSnapIndexFor(excludeWallId: wall.elementId),
      );
      final nextArc = WallAuthoringGeometry.arcFromThreePoints(
        first: nextStart,
        second: originalEnd,
        bend: originalControl,
      );
      if (nextArc == null) return;
      _publishArcDraft(nextArc, originalControl);
      return;
    }

    if (draftSession.wallMoveMode == WallMoveMode.endHandle) {
      var nextEnd = draftLinePoint(
        rawPoint: point,
        referenceStart: originalStart,
        excludeWallId: wall.elementId,
        useOrthogonalSnap: true,
      );
      nextEnd = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        nextEnd,
        originalEnd,
        snapIndex: wallSnapIndexFor(excludeWallId: wall.elementId),
      );
      final nextArc = WallAuthoringGeometry.arcFromThreePoints(
        first: originalStart,
        second: nextEnd,
        bend: originalControl,
      );
      if (nextArc == null) return;
      _publishArcDraft(nextArc, originalControl);
      return;
    }

    final RenderScenePoint control;
    if (draftSession.wallMoveMode == WallMoveMode.translate) {
      final constrainedPoint = WallAuthoringGeometry.projectToWallNormal(
        point,
        anchor: anchor,
        start: originalStart,
        end: originalEnd,
      );
      control = originalControl + (constrainedPoint - anchor);
    } else {
      control = point;
    }
    final nextArc = WallAuthoringGeometry.arcFromThreePoints(
      first: originalStart,
      second: originalEnd,
      bend: control,
    );
    if (nextArc == null) return;
    _publishArcDraft(nextArc, control);
  }

  void _publishArcDraft(WallArcGeometry nextArc, RenderScenePoint control) {
    draftSession.draftWallArcGeometry = nextArc;
    viewportController.setWallArcDraft(
      RenderSceneWallArcDraft(
        start: nextArc.start,
        end: nextArc.end,
        control: control,
        center: nextArc.center,
        points: nextArc.points,
      ),
    );
  }

  (RenderScenePoint, RenderScenePoint) _updateStraightWallTranslatePreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint constrainedPoint,
    required RenderScenePoint anchor,
    required RenderScenePoint originalStart,
    required RenderScenePoint originalEnd,
    required WallSnapIndex? wallSnapIndex,
  }) {
    final snappedPoint = WallAuthoringGeometry.snapMovedWallPoint(
      scene,
      wall,
      constrainedPoint,
      anchor,
      snapToGrid: false,
      snapIndex: wallSnapIndex,
    );
    final rawDelta = WallAuthoringGeometry.projectToWallNormal(
          snappedPoint,
          anchor: anchor,
          start: originalStart,
          end: originalEnd,
        ) -
        anchor;
    final delta = WallAuthoringGeometry.clampWallTranslationDelta(
      scene: scene,
      wall: wall,
      originalStart: originalStart,
      originalEnd: originalEnd,
      delta: rawDelta,
    );
    return (
      RenderScenePoint(
        x: originalStart.x + delta.x,
        y: originalStart.y + delta.y,
        z: originalStart.z,
      ),
      RenderScenePoint(
        x: originalEnd.x + delta.x,
        y: originalEnd.y + delta.y,
        z: originalEnd.z,
      ),
    );
  }

  (RenderScenePoint, RenderScenePoint) _updateStraightWallEndpointPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint constrainedPoint,
    required RenderScenePoint originalStart,
    required RenderScenePoint originalEnd,
    required WallSnapIndex? wallSnapIndex,
  }) {
    final isStart = draftSession.wallMoveMode == WallMoveMode.startHandle;
    final fixedPoint = isStart ? originalEnd : originalStart;
    final originalMoved = isStart ? originalStart : originalEnd;

    var candidate = draftLinePoint(
      rawPoint: constrainedPoint,
      referenceStart: fixedPoint,
      excludeWallId: wall.elementId,
      useOrthogonalSnap: true,
    );

    final directSnap = WallAuthoringGeometry.snapMovedWallPoint(
      scene,
      wall,
      candidate,
      originalMoved,
      toleranceMeters: 0.50,
      snapIndex: wallSnapIndex,
    );

    if (candidate.distanceTo(directSnap) <= 0.50 &&
        _isWallJoinSnap(wallSnapIndex, directSnap)) {
      candidate = directSnap;
    } else {
      final origAxis = originalMoved - fixedPoint;
      final origLen = origAxis.distanceTo(RenderScenePoint.zero());
      var usedAxisSnap = false;
      if (origLen > 0.05) {
        final unitX = origAxis.x / origLen;
        final unitY = origAxis.y / origLen;
        final vx = candidate.x - fixedPoint.x;
        final vy = candidate.y - fixedPoint.y;
        final projDist = vx * unitX + vy * unitY;
        if (projDist > 0.10) {
          final onAxis = RenderScenePoint(
            x: fixedPoint.x + unitX * projDist,
            y: fixedPoint.y + unitY * projDist,
            z: fixedPoint.z,
          );
          if (candidate.distanceTo(onAxis) <= 0.35) {
            candidate = onAxis;
            usedAxisSnap = true;
          }
        }
      }

      if (!usedAxisSnap) {
        final dx = (candidate.x - fixedPoint.x).abs();
        final dy = (candidate.y - fixedPoint.y).abs();
        if (dy <= 0.30 && dx > 0.3) {
          candidate = RenderScenePoint(
            x: candidate.x,
            y: fixedPoint.y,
            z: fixedPoint.z,
          );
        } else if (dx <= 0.30 && dy > 0.3) {
          candidate = RenderScenePoint(
            x: fixedPoint.x,
            y: candidate.y,
            z: fixedPoint.z,
          );
        }
      }
    }

    if (candidate.distanceTo(fixedPoint) < 0.20) {
      final dir = candidate - fixedPoint;
      final len = dir.distanceTo(RenderScenePoint.zero());
      if (len > 1e-4) {
        candidate = fixedPoint + dir.scale(0.20 / len);
      } else {
        candidate = fixedPoint + const RenderScenePoint(x: 0.20, y: 0.0, z: 0.0);
      }
    }

    return isStart ? (candidate, originalEnd) : (originalStart, candidate);
  }

  static bool _isWallJoinSnap(WallSnapIndex? wallSnapIndex, RenderScenePoint pt) {
    if (wallSnapIndex == null) return false;
    for (final seg in wallSnapIndex.segments) {
      if (seg.start.distanceTo(pt) <= 0.08 || seg.end.distanceTo(pt) <= 0.08) {
        return true;
      }
      final ax = seg.end.x - seg.start.x;
      final ay = seg.end.y - seg.start.y;
      final lenSq = ax * ax + ay * ay;
      if (lenSq > 1e-6) {
        final t =
            (((pt.x - seg.start.x) * ax + (pt.y - seg.start.y) * ay) / lenSq)
                .clamp(0.0, 1.0);
        final px = seg.start.x + t * ax;
        final py = seg.start.y + t * ay;
        final d = math.sqrt((pt.x - px) * (pt.x - px) + (pt.y - py) * (pt.y - py));
        if (d <= 0.04) return true;
      }
    }
    return false;
  }

  Future<RenderSceneLoadResult> setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) async {
    return authoringCommands.setWallAxis(
      wallId: wall.elementId!,
      start: start,
      end: end,
    );
  }
}
