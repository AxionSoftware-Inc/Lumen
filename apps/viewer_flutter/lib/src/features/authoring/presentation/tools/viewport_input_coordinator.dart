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
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/surface_authoring_geometry.dart';
import '../../application/geometry/datum_guide_editor.dart';
import '../../application/scene/render_scene_editor.dart';
import '../authoring_workspace_bridge.dart';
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
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  WallToolController get wallTool => bridge.wallTool;
  LevelToolController get levelTool => bridge.levelTool;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  StairToolController get stairTool => bridge.stairTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  bool getSnapDraftToGrid() => bridge.snapDraftToGrid;
  RenderScenePoint snapPoint(RenderScenePoint point) =>
      hub.surfaceEditing.snapPoint(point);
  RenderSceneObject? selectedObject(RenderScene? scene) =>
      hub.state.selectedObject(scene);
  RenderSceneLevel? pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  }) =>
      bridge.pickLevelAtElevation(
        scene,
        modelPoint,
        toleranceMeters: toleranceMeters,
      );
  Future<void> selectLevel(RenderSceneLevel level) =>
      hub.state.selectLevel(level);
  Future<void> setActiveLevel(int? levelId) => bridge.setActiveLevel(levelId);
  Future<void> selectObject(RenderSceneObject object) =>
      hub.state.selectObject(object);
  Future<void> clearSelection() => hub.state.clearSelection();
  Future<void> openElevationViewTab(RenderSceneProjectionMode mode) =>
      bridge.openElevationViewTab(mode);
  Future<void> openSectionViewTab(RenderSceneSection section) =>
      bridge.openSectionViewTab(section);
  Future<void> handleAddWallTap(RenderScenePoint? modelPoint) =>
      hub.wallDrafting.handleAddWallTap(modelPoint);
  Future<void> handleAddLevelTap(RenderScenePoint? modelPoint) =>
      hub.moveStart.handleAddLevelTap(modelPoint);
  void handleMoveLevelStart(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) =>
      hub.moveStart.handleMoveLevelStart(
        scene,
        modelPoint,
        pickedLevel: pickedLevel,
      );
  Future<void> handleMoveWallTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      hub.moveStart.handleMoveWallTap(scene, tappedObject, modelPoint);
  Future<void> handleMoveOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      hub.wallEditing.handleMoveOpeningTap(scene, tappedObject, modelPoint);
  Future<void> handleTrimExtendTap(
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      hub.wallEditing.handleTrimExtendTap(tappedObject, modelPoint);
  void updateRoomPlacementPreview(RenderSceneTapDetails details) =>
      hub.room.updatePreview(details);
  Future<void> commitRoomPlacement({RenderScenePoint? point}) =>
      hub.room.commitPlacement(
        point: point,
        context: bridge.isMounted() ? bridge.getContext() : null,
      );
  Future<void> handleSurfaceTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      hub.wallEditing.handleSurfaceTap(scene, tappedObject, modelPoint);
  Future<void> handleAddStairTap(RenderScenePoint? modelPoint) =>
      hub.stair.handleTap(modelPoint);
  Future<void> handleAddSectionTap(RenderScenePoint? modelPoint) =>
      bridge.handleAddSectionTap(modelPoint);
  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      hub.surfaceEditing.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );
  RenderScenePoint levelDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      hub.moveStart.levelDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );
  RenderScenePoint draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) =>
      hub.surfaceEditing.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
        excludeWallId: excludeWallId,
      );
  void syncWallArcDraft() => hub.wallDrafting.syncWallArcDraft();
  RenderSceneObject? resolveHostWall(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) =>
      hub.surfaceEditing.resolveHostWall(scene, tappedObject);
  void updateOpeningDraftPreview({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    bool announce = true,
  }) =>
      hub.wallEditing.updateOpeningDraftPreview(
        scene: scene,
        hostWall: hostWall,
        point: point,
        announce: announce,
      );
  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) =>
      hub.surfaceEditing.commitOpeningDraft(scene, hostWall);
  void updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) =>
      hub.wallEditing.updateMoveWallPreview(
        scene: scene,
        wall: wall,
        point: point,
      );
  void updateMoveOpeningPreview({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) =>
      hub.wallEditing.updateMoveOpeningPreview(
        scene: scene,
        opening: opening,
        point: point,
      );
  RenderScenePoint surfaceBoundarySnap(RenderScenePoint rawPoint) =>
      hub.surfaceEditing.surfaceBoundarySnap(rawPoint);
  void syncSurfaceDraftPreview() =>
      hub.surfaceEditing.syncSurfaceDraftPreview();
  void updateSectionDraftPreview(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      bridge.updateSectionDraftPreview(start, end);
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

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
      RenderSceneInteractionMode.addSlab: surfaceHandler,
      RenderSceneInteractionMode.addCeiling: surfaceHandler,
      RenderSceneInteractionMode.addRoof: surfaceHandler,
      RenderSceneInteractionMode.addColumn: ViewportAuthoringToolHandler(
        onTap: (_, details) =>
            bridge.handleAddColumnTap(details.modelPoint),
      ),
      RenderSceneInteractionMode.addBeam: ViewportAuthoringToolHandler(
        onTap: (_, details) => bridge.handleAddBeamTap(details.modelPoint),
        onHover: bridge.handleAddBeamHover,
      ),
      RenderSceneInteractionMode.addStair: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddStairTap(details.modelPoint),
        onHover: _handleAddStairHover,
      ),
      RenderSceneInteractionMode.addSection: ViewportAuthoringToolHandler(
        onTap: (_, details) => handleAddSectionTap(details.modelPoint),
        onHover: _handleAddSectionHover,
      ),
      RenderSceneInteractionMode.addCamera: const ViewportAuthoringToolHandler(),
    });
  }

  Future<void> handleSceneTap(RenderSceneTapDetails details) async {
    final scene = sessionState.scene;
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
    final projectionMode = sessionState.projectionMode;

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
    if (projectionMode.isElevation && modelPoint != null) {
      final descriptor = projectionMode.planarDescriptor;
      final elevationAxis = descriptor?.horizontalAxis == RenderSceneAxis.y
          ? DatumHorizontalAxis.y
          : DatumHorizontalAxis.x;
      final guides = DatumGuideEditor.guidesForScene(
        scene,
        isPlan: false,
        isElevation: true,
        elevationHorizontalAxis: elevationAxis,
      );
      final hit = DatumGuideEditor.pickDatumGuide(
        guides: guides,
        point: modelPoint,
        isElevation: true,
        elevationHorizontalAxis: elevationAxis,
        endpointTolerance: 0.65,
        bodyTolerance: 0.35,
        prioritizedGuideId: viewportController.selectedDatumGuideId,
      );
      if (hit != null && hit.guide.level != null) {
        await selectLevel(hit.guide.level!);
        return;
      }
    }
    if (projectionMode == RenderSceneProjectionMode.topDown &&
        modelPoint != null) {
      final guides = DatumGuideEditor.guidesForScene(
        scene,
        isPlan: true,
        isElevation: false,
      );
      final hit = DatumGuideEditor.pickDatumGuide(
        guides: guides,
        point: modelPoint,
        prioritizedGuideId: viewportController.selectedDatumGuideId,
      );
      if (hit != null) {
        if (hit.guide.kind == DatumGuideKind.section &&
            hit.guide.section != null) {
          if (viewportController.selectedDatumGuideId == hit.guide.id) {
            await openSectionViewTab(hit.guide.section!);
            notifyState(() {
              uiController.statusMessage =
                  '${hit.guide.section!.name} kesimi ochildi.';
            });
          } else {
            viewportController.setSelectedDatumGuideId(hit.guide.id);
            notifyState(() {
              uiController.statusMessage =
                  '${hit.guide.section!.name} tanlandi. Uzaytirish uchun nuqtasini torting, ochish uchun yana bosing.';
            });
          }
          return;
        }
        if (hit.guide.kind == DatumGuideKind.grid) {
          viewportController.setSelectedDatumGuideId(hit.guide.id);
          notifyState(() {
            uiController.statusMessage =
                'Grid ${hit.guide.label} tanlandi. Nuqtasidan tortib uzaytirish/qisqartirish mumkin.';
          });
          return;
        }
      }
      final pickedElevation = _pickElevationMarkerAt(scene, modelPoint);
      if (pickedElevation != null) {
        await openElevationViewTab(pickedElevation);
        notifyState(() {
          uiController.statusMessage =
              '${pickedElevation.shortLabel} elevation ochildi.';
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
          'Level draft: ${sessionState.units.formatLength(start.z)}';
    });
    viewportController.setWallDraft(start, snappedPoint);
  }

  void _handleOpeningHover(RenderSceneTapDetails details) {
    final scene = sessionState.scene;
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
    final scene = sessionState.scene;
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
    final scene = sessionState.scene;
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
    final rawSnapped = draftLinePoint(
      rawPoint: modelPoint,
      referenceStart: referencePoint,
    );
    final snapped =
        hub.stair.clampStairPointToLevelRun(referencePoint, rawSnapped);
    stairTool.preview(snapped);
    hub.stair.syncStairDraftPreview();
    notifyState(() {
      uiController.editStatusMessage =
          'Marsh uzunligi: ${sessionState.units.formatLength(referencePoint.distanceTo(snapped))}';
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
