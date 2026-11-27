import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/surface_authoring_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'surface_tool_controller.dart';

/// Manages surface boundary draft segments, polyline previews, and picked-wall
/// contour synchronization.
class SurfaceDraftSegmentHandler {
  const SurfaceDraftSegmentHandler({
    required this.uiController,
    required this.draftSession,
    required this.surfaceTool,
    required this.viewportController,
    required this.surfaceKindKey,
    required this.surfaceBoundarySnap,
    required this.draftCanConfirm,
    required this.toggleBoundaryClosed,
    required this.confirmDraft,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final String Function() surfaceKindKey;
  final RenderScenePoint Function(RenderScenePoint rawPoint) surfaceBoundarySnap;
  final bool Function() draftCanConfirm;
  final void Function() toggleBoundaryClosed;
  final Future<void> Function() confirmDraft;
  final void Function(VoidCallback fn) notifyState;

  void syncSurfaceDraftPreview() {
    final kind = surfaceKindKey();
    final points = SurfaceAuthoringGeometry.previewPoints(
      mode: surfaceTool.drawMode,
      start: surfaceTool.start,
      end: surfaceTool.end,
      points: surfaceTool.points,
      cursor: surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline
          ? surfaceTool.end
          : null,
      boundaryClosed: surfaceTool.boundaryClosed,
    );
    if (points.isNotEmpty) {
      viewportController.setSurfaceDraft(
        RenderSceneSurfaceDraft(
          kind: kind,
          points: points,
          closed: SurfaceAuthoringGeometry.previewIsClosed(
            mode: surfaceTool.drawMode,
            points: points,
            boundaryClosed: surfaceTool.boundaryClosed,
          ),
          boundarySketch:
              surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline,
          committedPointCount:
              surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline
                  ? surfaceTool.points.length
                  : null,
        ),
      );
      return;
    }
    viewportController.setSurfaceDraft(null);
  }

  void beginSurfaceBoundarySegment(RenderScenePoint? rawPoint) {
    if (rawPoint == null || surfaceTool.boundaryClosed) return;

    final snapped = surfaceBoundarySnap(rawPoint);
    final points = surfaceTool.points;
    if (points.isEmpty) {
      notifyState(() {
        surfaceTool.wallIds.clear();
        points.add(snapped);
        surfaceTool.start = snapped;
        surfaceTool.end = snapped;
        uiController.editStatusMessage =
            'Boundary start set. Drag the first straight segment.';
      });
    } else {
      surfaceTool.end = snapped;
      notifyState(() {
        uiController.editStatusMessage =
            'Drag the next straight boundary segment, then release.';
      });
    }
    syncSurfaceDraftPreview();
  }

  void updateSurfaceBoundarySegment(
    RenderScenePoint? rawPoint, {
    bool announce = true,
  }) {
    if (rawPoint == null || surfaceTool.boundaryClosed) return;

    final points = surfaceTool.points;
    if (points.isEmpty) {
      beginSurfaceBoundarySegment(rawPoint);
      return;
    }

    surfaceTool.end = surfaceBoundarySnap(rawPoint);
    if (announce) {
      notifyState(() {
        uiController.editStatusMessage =
            'Release to place this straight boundary segment.';
      });
    }
    syncSurfaceDraftPreview();
  }

  Future<void> commitSurfaceBoundarySegment(RenderScenePoint? rawPoint) async {
    if (rawPoint == null || surfaceTool.boundaryClosed) return;

    final points = surfaceTool.points;
    if (points.isEmpty) {
      beginSurfaceBoundarySegment(rawPoint);
      return;
    }

    final snapped = surfaceBoundarySnap(rawPoint);
    final first = points.firstOrNull;
    if (first != null &&
        points.length >= 3 &&
        SurfaceAuthoringGeometry.isNearFirstPoint(
          points,
          snapped,
          toleranceMeters: 1.2,
        )) {
      surfaceTool.end = first;
      if (!surfaceTool.boundaryClosed) {
        toggleBoundaryClosed();
      }
      syncSurfaceDraftPreview();
      if (draftCanConfirm()) {
        await confirmDraft();
      }
      return;
    }

    final previous = points.last;
    if (PlanSketchGeometry.planDistance(previous, snapped) <
        PlanSketchGeometry.minimumSegmentMeters) {
      surfaceTool.end = previous;
      syncSurfaceDraftPreview();
      notifyState(() {
        uiController.editStatusMessage =
            'Segment juda qisqa. Barmoqni keyingi burchakkacha torting.';
      });
      return;
    }

    notifyState(() {
      points.add(snapped);
      surfaceTool.end = snapped;
      uiController.editStatusMessage = points.length < 3
          ? 'Segment added. Drag the next boundary segment.'
          : 'Boundary segment added. Continue around the room or close it.';
    });
    syncSurfaceDraftPreview();
  }

  List<RenderScenePoint> surfaceProfilePointsForCommit() {
    return SurfaceAuthoringGeometry.profilePoints(
      mode: surfaceTool.drawMode,
      start: surfaceTool.start,
      end: surfaceTool.end,
      points: surfaceTool.points,
    );
  }

  void syncSurfaceDraftFromWalls(RenderScene scene) {
    final selectedWallIds = surfaceTool.wallIds.toSet();
    final rawPolygon = SurfaceAuthoringGeometry.wallBoundaryPolygon(
          scene,
          surfaceTool.wallIds,
          toleranceMeters: 0.45,
        ) ??
        SurfaceAuthoringGeometry.wallBoundaryPolygon(
          scene,
          surfaceTool.wallIds,
          toleranceMeters: 1.5,
        ) ??
        roomPolygonForPickedWalls(scene, selectedWallIds);
    if (rawPolygon != null && rawPolygon.length >= 3) {
      final polygon = (draftSession.interactionMode ==
                  RenderSceneInteractionMode.addRoof &&
              surfaceTool.roofOverhangMeters > 0.0)
          ? SurfaceAuthoringGeometry.offsetPolygon(
              rawPolygon,
              surfaceTool.roofOverhangMeters,
            )
          : rawPolygon;
      viewportController.setSurfaceDraft(
        RenderSceneSurfaceDraft(
          kind: surfaceKindKey(),
          points: polygon,
          closed: true,
        ),
      );
      return;
    }
    surfaceTool.start = null;
    surfaceTool.end = null;
    viewportController.setSurfaceDraft(null);
  }

  List<RenderScenePoint>? roomPolygonForPickedWalls(
    RenderScene scene,
    Set<int> selectedWallIds,
  ) {
    if (selectedWallIds.length < 3) return null;
    for (final room
        in scene.objects.where((object) => object.kindKey == 'room')) {
      final roomWallIds =
          RenderSceneRoomDetector.roomBoundaryWallIds(room).toSet();
      if (roomWallIds.length != selectedWallIds.length ||
          !roomWallIds.containsAll(selectedWallIds)) {
        continue;
      }
      final polygon = RenderSceneEditor.roomBoundaryPolygon(
        scene,
        room,
        toleranceMeters: 1.5,
      );
      if (polygon != null && polygon.length >= 3) {
        return polygon;
      }
    }
    return null;
  }
}
