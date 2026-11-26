import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/domain/view/view_configuration.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/surface_authoring_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'level_tool_controller.dart';
import 'opening_tool_controller.dart';
import 'stair_tool_controller.dart';
import 'surface_tool_controller.dart';
import 'viewport_authoring_tool_handler.dart';
import 'wall_tool_controller.dart';

/// Routes viewport tap and hover events through [ViewportAuthoringToolRouter]
/// for all 16 authoring and selection modes.
class ViewportInputCoordinator {
  ViewportInputCoordinator({
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.stairTool,
    required this.viewportController,
    required this.getScene,
    required this.getProjectionMode,
    required this.getUnits,
    required this.getSnapDraftToGrid,
    required this.snapPoint,
    required this.selectedObject,
    required this.pickLevelAtElevation,
    required this.selectLevel,
    required this.setActiveLevel,
    required this.selectObject,
    required this.clearSelection,
    required this.openElevationViewTab,
    required this.openSectionViewTab,
    required this.handleAddWallTap,
    required this.handleAddLevelTap,
    required this.handleMoveLevelStart,
    required this.handleMoveWallTap,
    required this.handleMoveOpeningTap,
    required this.handleTrimExtendTap,
    required this.updateRoomPlacementPreview,
    required this.commitRoomPlacement,
    required this.handleSurfaceTap,
    required this.handleAddStairTap,
    required this.handleAddSectionTap,
    required this.wallDraftPoint,
    required this.levelDraftPoint,
    required this.draftLinePoint,
    required this.syncWallArcDraft,
    required this.resolveHostWall,
    required this.updateOpeningDraftPreview,
    required this.commitOpeningDraft,
    required this.updateMoveWallPreview,
    required this.updateMoveOpeningPreview,
    required this.surfaceBoundarySnap,
    required this.syncSurfaceDraftPreview,
    required this.updateSectionDraftPreview,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final LevelToolController levelTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final StairToolController stairTool;
  final RenderSceneViewportController viewportController;
  final RenderScene? Function() getScene;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final ProjectUnitSettings Function() getUnits;
  final bool Function() getSnapDraftToGrid;
  final RenderScenePoint Function(RenderScenePoint point) snapPoint;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final RenderSceneLevel? Function(
    RenderScene scene,
    RenderScenePoint? modelPoint,
  ) pickLevelAtElevation;
  final Future<void> Function(RenderSceneLevel level) selectLevel;
  final Future<void> Function(int? levelId) setActiveLevel;
  final Future<void> Function(RenderSceneObject object) selectObject;
  final Future<void> Function() clearSelection;
  final Future<void> Function(RenderSceneProjectionMode mode)
      openElevationViewTab;
  final Future<void> Function(RenderSceneSection section) openSectionViewTab;
  final Future<void> Function(RenderScenePoint? modelPoint) handleAddWallTap;
  final Future<void> Function(RenderScenePoint? modelPoint) handleAddLevelTap;
  final void Function(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) handleMoveLevelStart;
  final Future<void> Function(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) handleMoveWallTap;
  final Future<void> Function(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) handleMoveOpeningTap;
  final Future<void> Function(
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) handleTrimExtendTap;
  final void Function(RenderSceneTapDetails details) updateRoomPlacementPreview;
  final Future<void> Function({RenderScenePoint? point}) commitRoomPlacement;
  final Future<void> Function(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) handleSurfaceTap;
  final Future<void> Function(RenderScenePoint? modelPoint) handleAddStairTap;
  final Future<void> Function(RenderScenePoint? modelPoint) handleAddSectionTap;
  final RenderScenePoint Function({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) wallDraftPoint;
  final RenderScenePoint Function({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) levelDraftPoint;
  final RenderScenePoint Function({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) draftLinePoint;
  final VoidCallback syncWallArcDraft;
  final RenderSceneObject? Function(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) resolveHostWall;
  final void Function({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    required bool announce,
  }) updateOpeningDraftPreview;
  final Future<void> Function(RenderScene scene, RenderSceneObject hostWall)
      commitOpeningDraft;
  final void Function({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) updateMoveWallPreview;
  final void Function({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) updateMoveOpeningPreview;
  final RenderScenePoint Function(RenderScenePoint rawPoint) surfaceBoundarySnap;
  final VoidCallback syncSurfaceDraftPreview;
  final void Function(RenderScenePoint start, RenderScenePoint end)
      updateSectionDraftPreview;
  final void Function(VoidCallback fn) notifyState;

  late final ViewportAuthoringToolRouter _router = _buildRouter();

  ViewportAuthoringToolRouter _buildRouter() {
    final openingHandler = ViewportAuthoringToolHandler(
      onTap: (scene, details) => _handleOpeningTap(
        scene,
        details.pickedObject,
        details.modelPoint,
      ),
      onHover: _handleOpeningHover,
    );
    final surfaceHandler = ViewportAuthoringToolHandler(
      onTap: (scene, details) {
        draftSession.surfaceBoundaryMultiTouch = false;
        return handleSurfaceTap(
          scene,
          details.pickedObject,
          details.modelPoint,
        );
      },
      onHover: _handleSurfaceHover,
    );

    return ViewportAuthoringToolRouter(<RenderSceneInteractionMode,
        ViewportAuthoringToolHandler>{
      RenderSceneInteractionMode.select: ViewportAuthoringToolHandler(
        onTap: _handleSelectTap,
      ),
      RenderSceneInteractionMode.addWall: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddWallTap(details.modelPoint),
        onHover: _handleAddWallHover,
      ),
      RenderSceneInteractionMode.addLevel: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddLevelTap(details.modelPoint),
        onHover: _handleAddLevelHover,
      ),
      RenderSceneInteractionMode.moveLevel: ViewportAuthoringToolHandler(
        onTap: (scene, details) async => handleMoveLevelStart(
          scene,
          details.modelPoint,
          pickedLevel: details.pickedLevel,
        ),
      ),
      RenderSceneInteractionMode.addDoor: openingHandler,
      RenderSceneInteractionMode.addWindow: openingHandler,
      RenderSceneInteractionMode.addWallOpening: openingHandler,
      RenderSceneInteractionMode.moveWall: ViewportAuthoringToolHandler(
        onTap: (scene, details) => handleMoveWallTap(
          scene,
          details.pickedObject,
          details.modelPoint,
        ),
        onHover: _handleMoveWallHover,
      ),
      RenderSceneInteractionMode.moveOpening: ViewportAuthoringToolHandler(
        onTap: (scene, details) => handleMoveOpeningTap(
          scene,
          details.pickedObject,
          details.modelPoint,
        ),
        onHover: _handleMoveOpeningHover,
      ),
      RenderSceneInteractionMode.trimExtend: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleTrimExtendTap(
          details.pickedObject,
          details.modelPoint,
        ),
      ),
      RenderSceneInteractionMode.addRoom: ViewportAuthoringToolHandler(
        onTap: (_, details) async {
          updateRoomPlacementPreview(details);
          await commitRoomPlacement(point: details.modelPoint);
        },
        onHover: updateRoomPlacementPreview,
      ),
      RenderSceneInteractionMode.addFloor: surfaceHandler,
      RenderSceneInteractionMode.addCeiling: surfaceHandler,
      RenderSceneInteractionMode.addRoof: surfaceHandler,
      RenderSceneInteractionMode.addStair: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddStairTap(details.modelPoint),
        onHover: _handleAddStairHover,
      ),
      RenderSceneInteractionMode.addSection: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddSectionTap(details.modelPoint),
        onHover: _handleAddSectionHover,
      ),
    });
  }

  Future<void> handleSceneTap(RenderSceneTapDetails details) async {
    final scene = getScene();
    if (scene == null) return;
    await _router
        .handlerFor(draftSession.interactionMode)
        ?.onTap
        ?.call(scene, details);
  }

  void handleSceneHover(RenderSceneTapDetails details) {
    if (details.modelPoint == null) return;
    _router.handlerFor(draftSession.interactionMode)?.onHover?.call(details);
  }

  Future<void> _handleSelectTap(
    RenderScene scene,
    RenderSceneTapDetails details,
  ) async {
    final tappedObject = details.pickedObject;
    final pickedLevel = details.pickedLevel;
    final modelPoint = details.modelPoint;
    final projectionMode = getProjectionMode();

    if (pickedLevel != null && projectionMode.isElevation) {
      await selectLevel(pickedLevel);
      return;
    }
    if (tappedObject != null) {
      final tappedId = tappedObject.elementId?.toString();
      if (tappedId != null &&
          !viewportController.selectedElementIds.contains(tappedId)) {
        if (viewportController.selectedElementIds.isEmpty) {
          await clearSelection();
        } else {
          notifyState(() {
            uiController.statusMessage =
                '${viewportController.selectedElementIds.length} objects selected';
          });
        }
        return;
      }
      if (projectionMode.isElevation && tappedObject.levelId != null) {
        await setActiveLevel(tappedObject.levelId);
        notifyState(() {
          uiController.editStatusMessage =
              '${prettySceneKind(tappedObject.kind)} leveli active qilindi.';
          uiController.statusMessage = uiController.editStatusMessage;
        });
      }
      await selectObject(tappedObject);
      return;
    }
    if (projectionMode.isElevation) {
      final picked = pickLevelAtElevation(scene, modelPoint);
      if (picked != null) {
        await selectLevel(picked);
        return;
      }
    }
    if (projectionMode == RenderSceneProjectionMode.topDown &&
        modelPoint != null) {
      final pickedElevation = _pickElevationMarkerAt(scene, modelPoint);
      if (pickedElevation != null) {
        await openElevationViewTab(pickedElevation);
        notifyState(() {
          uiController.statusMessage =
              '${pickedElevation.shortLabel} elevation ochildi.';
        });
        return;
      }
      final pickedSection = _pickSectionMarkerAt(scene, modelPoint);
      if (pickedSection != null) {
        await openSectionViewTab(pickedSection);
        notifyState(() {
          uiController.statusMessage = '${pickedSection.name} kesimi ochildi.';
        });
        return;
      }
    }
    await clearSelection();
  }

  void _handleAddWallHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint!;
    final start = wallTool.start;
    if (wallTool.drawMode == WallDrawMode.arc) {
      if (!wallTool.hasArcFirstPoint) return;
      final snappedPoint = wallDraftPoint(
        rawPoint: modelPoint,
        referenceStart: wallTool.arcEnd ?? wallTool.arcStart,
      );
      if (wallTool.isArcFirstPointAdjustmentActive) {
        wallTool.previewArcFirst(snappedPoint);
      } else if (wallTool.isArcSecondPointAdjustmentActive) {
        wallTool.previewArcSecond(snappedPoint);
      } else if (wallTool.isArcControlAdjustmentActive) {
        wallTool.previewArcControl(snappedPoint);
      }
      syncWallArcDraft();
      return;
    }
    if (start == null) return;
    final snappedPoint = wallDraftPoint(
      rawPoint: modelPoint,
      referenceStart: start,
    );
    if (wallTool.end == snappedPoint) return;
    wallTool.preview(snappedPoint);
    viewportController.setWallDraft(start, snappedPoint);
  }

  void _handleAddLevelHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint!;
    final start = levelTool.start;
    if (start == null) return;
    final snappedPoint = levelDraftPoint(
      rawPoint: modelPoint,
      referenceStart: start,
    );
    if (levelTool.end == snappedPoint) return;
    levelTool.preview(snappedPoint);
    notifyState(() {
      uiController.editStatusMessage =
          'Level draft: ${getUnits().formatLength(start.z)}';
    });
    viewportController.setWallDraft(start, snappedPoint);
  }

  void _handleOpeningHover(RenderSceneTapDetails details) {
    final scene = getScene();
    final modelPoint = details.modelPoint;
    if (scene == null || modelPoint == null) return;
    final hostWall =
        draftSession.openingGestureActive && openingTool.hostWall != null
            ? openingTool.hostWall
            : resolveHostWall(scene, details.pickedObject);
    if (hostWall == null) return;
    updateOpeningDraftPreview(
      scene: scene,
      hostWall: hostWall,
      point: modelPoint,
      announce: false,
    );
  }

  void _handleMoveWallHover(RenderSceneTapDetails details) {
    final scene = getScene();
    final modelPoint = details.modelPoint;
    final target = draftSession.draftMoveTarget ?? selectedObject(scene);
    if (scene == null ||
        modelPoint == null ||
        target == null ||
        target.kindKey != 'wall' ||
        draftSession.moveAnchorPoint == null ||
        draftSession.moveWallOriginalStart == null ||
        draftSession.moveWallOriginalEnd == null) {
      return;
    }
    updateMoveWallPreview(scene: scene, wall: target, point: modelPoint);
  }

  void _handleMoveOpeningHover(RenderSceneTapDetails details) {
    final scene = getScene();
    final modelPoint = details.modelPoint;
    final target = draftSession.draftMoveTarget ?? selectedObject(scene);
    if (scene == null ||
        modelPoint == null ||
        target == null ||
        (target.kindKey != 'door' && target.kindKey != 'window') ||
        draftSession.moveAnchorPoint == null) {
      return;
    }
    updateMoveOpeningPreview(scene: scene, opening: target, point: modelPoint);
  }

  void _handleSurfaceHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint;
    if (modelPoint == null ||
        draftSession.surfaceBoundaryMultiTouch ||
        details.pointerCount > 1) {
      return;
    }
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls) {
      final candidate = details.pickedObject;
      if (candidate?.kindKey == 'wall' && candidate?.elementId != null) {
        unawaited(
          viewportController.highlightElement(candidate!.elementId.toString()),
        );
      }
      return;
    }
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.autoRoom) {
      final candidate = details.pickedObject;
      if (candidate?.kindKey == 'room' && candidate?.elementId != null) {
        unawaited(
          viewportController.highlightElement(candidate!.elementId.toString()),
        );
      }
      return;
    }
    if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.polyline) {
      if (surfaceTool.boundaryClosed) return;
      final snapped = surfaceBoundarySnap(modelPoint);
      final first = surfaceTool.points.firstOrNull;
      final previewPoint = first != null &&
              surfaceTool.points.length >= 3 &&
              SurfaceAuthoringGeometry.isNearFirstPoint(
                surfaceTool.points,
                snapped,
                toleranceMeters:
                    PlanSketchGeometry.defaultEndpointToleranceMeters,
              )
          ? first
          : snapped;
      if (surfaceTool.end == previewPoint) return;
      notifyState(() {
        surfaceTool.end = previewPoint;
        uiController.editStatusMessage = first != null &&
                surfaceTool.points.length >= 3 &&
                previewPoint == first
            ? 'Close target: release near the first point or press Close contour.'
            : surfaceTool.points.isEmpty
                ? 'Touch the first boundary corner, then drag the next segment.'
                : 'Pink preview: drag to the next corner and release.';
      });
      syncSurfaceDraftPreview();
      return;
    }
    if (surfaceTool.drawMode != RenderSceneSurfaceDrawMode.rectangle) return;
    final start = surfaceTool.start;
    if (start == null || surfaceTool.wallIds.isNotEmpty) return;
    final snapped = getSnapDraftToGrid() ? snapPoint(modelPoint) : modelPoint;
    if (surfaceTool.end == snapped) return;
    notifyState(() {
      surfaceTool.end = snapped;
      if (surfaceTool.points.length == 1) {
        surfaceTool.points.add(snapped);
      } else if (surfaceTool.points.length >= 2) {
        surfaceTool.points[1] = snapped;
      }
    });
    syncSurfaceDraftPreview();
  }

  void _handleAddStairHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint!;
    final start = stairTool.start;
    if (start == null) return;
    final referencePoint = stairTool.pathPoints.lastOrNull ?? start;
    final snapped = draftLinePoint(
      rawPoint: modelPoint,
      referenceStart: referencePoint,
    );
    stairTool.preview(snapped);
    viewportController.setWallDraft(
      stairTool.layoutKind == 0 ? start : referencePoint,
      snapped,
    );
    notifyState(() {
      uiController.editStatusMessage =
          'Stair run: ${getUnits().formatLength(referencePoint.distanceTo(snapped))}';
    });
  }

  void _handleAddSectionHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint!;
    final start = draftSession.draftSectionStart;
    if (start == null) return;
    final snapped = getSnapDraftToGrid() ? snapPoint(modelPoint) : modelPoint;
    if (draftSession.draftSectionEnd == snapped) return;
    updateSectionDraftPreview(start, snapped);
  }

  Future<void> _handleOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final hostWall = resolveHostWall(scene, tappedObject);
    if (hostWall == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Click a wall to place opening.';
        openingTool.setHostWall(null);
      });
      return;
    }
    if (RenderSceneEditor.isGlassWall(scene, hostWall)) {
      notifyState(() {
        uiController.editStatusMessage =
            RenderSceneQueries.glassWallOpeningMessage;
        openingTool.setHostWall(null);
      });
      viewportController.setOpeningDraft(null);
      return;
    }

    final point = modelPoint ?? RenderSceneEditor.wallCenterPoint(hostWall);
    if (point == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Unable to resolve opening offset on this wall.';
      });
      return;
    }
    updateOpeningDraftPreview(
      scene: scene,
      hostWall: hostWall,
      point: point,
      announce: true,
    );

    final openingDraft = viewportController.draftOpening;
    if (draftSession.interactionMode !=
            RenderSceneInteractionMode.addWallOpening &&
        openingDraft != null &&
        openingDraft.valid) {
      await commitOpeningDraft(scene, hostWall);
    }
  }

  RenderSceneProjectionMode? _pickElevationMarkerAt(
    RenderScene scene,
    RenderScenePoint modelPoint, {
    double tolerance = 2.0,
  }) {
    final bounds = scene.bounds;
    if (!bounds.isFinite || bounds.width <= 0.1 || bounds.depth <= 0.1) {
      return null;
    }
    final margin = math.max(bounds.width, bounds.depth) * 0.10 + 2.0;
    final centerX = bounds.center.x;
    final centerY = bounds.center.y;

    final markers = <RenderSceneProjectionMode, (double, double)>{
      RenderSceneProjectionMode.northElevation: (centerX, bounds.max.y + margin),
      RenderSceneProjectionMode.southElevation: (centerX, bounds.min.y - margin),
      RenderSceneProjectionMode.eastElevation: (bounds.max.x + margin, centerY),
      RenderSceneProjectionMode.westElevation: (bounds.min.x - margin, centerY),
    };

    for (final entry in markers.entries) {
      final dx = modelPoint.x - entry.value.$1;
      final dy = modelPoint.y - entry.value.$2;
      if (math.sqrt(dx * dx + dy * dy) <= tolerance) {
        return entry.key;
      }
    }
    return null;
  }

  RenderSceneSection? _pickSectionMarkerAt(
    RenderScene scene,
    RenderScenePoint modelPoint, {
    double tolerance = 0.65,
  }) {
    if (scene.sections.isEmpty) return null;
    RenderSceneSection? best;
    var bestDist = tolerance;
    for (final section in scene.sections) {
      final dxStart = modelPoint.x - section.start.x;
      final dyStart = modelPoint.y - section.start.y;
      final distStart = math.sqrt(dxStart * dxStart + dyStart * dyStart);

      final dxEnd = modelPoint.x - section.end.x;
      final dyEnd = modelPoint.y - section.end.y;
      final distEnd = math.sqrt(dxEnd * dxEnd + dyEnd * dyEnd);

      final minDist = math.min(distStart, distEnd);
      if (minDist < bestDist) {
        bestDist = minDist;
        best = section;
      }
    }
    return best;
  }

  static double distanceToLineSegment2D(
    double px,
    double py,
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final lenSq = dx * dx + dy * dy;
    if (lenSq < 1e-9) {
      final ex = px - x1;
      final ey = py - y1;
      return math.sqrt(ex * ex + ey * ey);
    }
    final t = (((px - x1) * dx + (py - y1) * dy) / lenSq).clamp(0.0, 1.0);
    final projX = x1 + t * dx;
    final projY = y1 + t * dy;
    final rx = px - projX;
    final ry = py - projY;
    return math.sqrt(rx * rx + ry * ry);
  }
}
