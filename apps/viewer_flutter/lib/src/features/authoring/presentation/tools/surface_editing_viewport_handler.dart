import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/domain/view/view_configuration.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/opening_authoring_geometry.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/surface_authoring_geometry.dart';
import '../../application/geometry/wall_authoring_geometry.dart';
import '../../application/geometry/wall_repair_geometry.dart';
import '../../application/scene/render_scene_editor.dart';
import '../viewer_draft_session_controller.dart';
import 'opening_tool_controller.dart';
import 'surface_tool_controller.dart';
import 'viewport_input_coordinator.dart';
import 'wall_tool_controller.dart';

/// Handles surface boundary drafting/editing, snapping, wall join repair, and
/// opening commit workflows.
class SurfaceEditingViewportHandler {
  const SurfaceEditingViewportHandler({
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.getScene,
    required this.getActiveLevelId,
    required this.getProjectionMode,
    required this.getUnits,
    required this.getSettings,
    required this.getSnapDraftToGrid,
    required this.getGridStepMeters,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.getWallSnapIndex,
    required this.getWallSnapIndexScene,
    required this.getWallSnapIndexLevelId,
    required this.getWallSnapIndexExcludeWallId,
    required this.setWallSnapIndexCache,
    required this.surfaceKindKey,
    required this.surfaceKindLabel,
    required this.surfaceTargetKind,
    required this.draftCanConfirm,
    required this.findWallNearPlanPoint,
    required this.selectedObject,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.clearDraft,
    required this.setInteractionMode,
    required this.setProjectionMode,
    required this.selectLevel,
    required this.toggleBoundaryClosed,
    required this.confirmDraft,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final int? Function() getActiveLevelId;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final ProjectUnitSettings Function() getUnits;
  final ViewerAppSettings Function() getSettings;
  final bool Function() getSnapDraftToGrid;
  final double Function() getGridStepMeters;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final WallSnapIndex? Function() getWallSnapIndex;
  final RenderScene? Function() getWallSnapIndexScene;
  final int? Function() getWallSnapIndexLevelId;
  final int? Function() getWallSnapIndexExcludeWallId;
  final void Function(WallSnapIndex? index, RenderScene? scene, int? levelId, int? excludeWallId) setWallSnapIndexCache;
  final String Function() surfaceKindKey;
  final String Function() surfaceKindLabel;
  final int Function() surfaceTargetKind;
  final bool Function() draftCanConfirm;
  final RenderSceneObject? Function(RenderScene scene, RenderScenePoint point) findWallNearPlanPoint;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final Future<void> Function(RenderSceneLoadResult result, {required String message}) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message}) applySceneChange;
  final Future<void> Function() clearDraft;
  final Future<void> Function(RenderSceneInteractionMode mode) setInteractionMode;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final Future<void> Function(RenderSceneLevel level) selectLevel;
  final void Function() toggleBoundaryClosed;
  final Future<void> Function() confirmDraft;
  final void Function(VoidCallback fn) notifyState;

  double levelElevationForActiveSurface(RenderScene scene) {
    return scene.levelById(getActiveLevelId())?.elevationMeters ??
        (getActiveLevelId() == null ? 0.0 : surfaceTool.floorTopMeters);
  }

  /// Repairs the current touch-drawn wall boundary without guessing a room
  /// rectangle. Native auto-join handles small endpoint noise first; the
  /// bounded geometry pass then trims/extends only the closest selected (or
  /// active-level) endpoint pairs. The operation stays atomic per pair and
  /// leaves ambiguous/long gaps for an explicit user Trim/Extend action.
  Future<void> repairWallJoins() async {
    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null || getActiveLevelId() == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Wall repair requires the Android native engine.';
      });
      return;
    }

    final pickedIds =
        surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls &&
                surfaceTool.wallIds.isNotEmpty
            ? surfaceTool.wallIds.toSet()
            : null;
    var scene = getScene();
    if (scene == null) return;
    var repairs = 0;
    var skipped = 0;
    final excludedPairs = <String>{};
    final maximumSuccessfulRepairs = pickedIds == null ? 8 : 1;
    try {
      var result = await authoringCommands.autoJoinWalls();
      await applyEngineSceneResult(
        result,
        message: 'Wall joins checked.',
      );
      scene = result.scene;

      // A noisy hand-drawn corner can be larger than the native join
      // tolerance but still be an obvious endpoint-to-endpoint repair. Apply
      // a small bounded number so a dense plan cannot cascade unexpectedly.
      for (var attempt = 0;
          attempt < 16 && repairs < maximumSuccessfulRepairs && scene != null;
          attempt++) {
        final candidate = WallRepairGeometry.bestCandidate(
          scene,
          wallIds: pickedIds,
          levelId: getActiveLevelId(),
          excludedPairs: excludedPairs,
        );
        if (candidate == null) break;
        try {
          result = await authoringCommands.trimExtendWalls(
            firstWallId: candidate.firstWallId,
            firstUsesStart: candidate.firstEndpoint == PlanSketchEndpoint.start,
            secondWallId: candidate.secondWallId,
            secondUsesStart:
                candidate.secondEndpoint == PlanSketchEndpoint.start,
          );
          repairs++;
          await applyEngineSceneResult(
            result,
            message: 'Wall gap repaired ($repairs).',
          );
          scene = result.scene;
        } catch (_) {
          // The engine can reject a geometrically plausible pair when the
          // operation would leave one wall too short. Skip only that pair and
          // keep looking for other safe repairs in the same boundary.
          excludedPairs.add(candidate.key);
          skipped++;
        }
      }

      // Recompute rooms after the topology pass so Auto Room immediately sees
      // the repaired graph. This also refreshes the room preview under the
      // user's finger without leaving the Floor/Ceiling tool.
      result = await authoringCommands.detectRooms();
      await applyEngineSceneResult(
        result,
        message: repairs == 0
            ? skipped == 0
                ? 'Wall joins are ready. No unsafe gap was found.'
                : '$skipped unsafe pair(s) skipped; room boundaries updated.'
            : '$repairs ta wall gap tuzatildi'
                '${skipped == 0 ? '' : ', $skipped pair(s) skipped'}; room boundaries updated.',
      );
      scene = result.scene;
      if (surfaceTool.drawMode == RenderSceneSurfaceDrawMode.pickWalls &&
          scene != null) {
        syncSurfaceDraftFromWalls(scene);
      }
      if (!isMounted()) return;
      notifyState(() {
        uiController.editStatusMessage = draftCanConfirm()
            ? 'Contour closed. Use Finish or Auto Room.'
            : repairs == 0
                ? 'Contour is open. Tap the two closest wall endpoints or use Trim / Extend.'
                : 'Contour is open. Use Trim / Extend to close the remaining gap.';
      });
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.editStatusMessage = 'Wall repair failed: $error';
        uiController.statusMessage = uiController.editStatusMessage;
      });
    }
  }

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

  RenderScenePoint surfaceBoundarySnap(RenderScenePoint rawPoint) {
    final wallSnap = wallSnapIndexFor();
    if (wallSnap != null) {
      final wallPoint = WallAuthoringGeometry.snapBoundaryPointToWalls(
        rawPoint,
        snapIndex: wallSnap,
      );
      if (wallPoint != null) return wallPoint;
    }
    // Boundary authoring must not fall back to a wall centre-line endpoint.
    // If no inner/outer corner is close enough, keep only the existing grid
    // rule and leave the point where the user actually drew it.
    return getSnapDraftToGrid() ? snapPoint(rawPoint) : rawPoint;
  }

  /// Starts one live, straight boundary segment. Only the first touch of the
  /// entire contour is committed immediately; every later touch is previewed
  /// until the finger is released.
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

  /// Keeps the current segment as a single live cursor point. This runs for
  /// every pointer move, so no model point is allocated for finger jitter.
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
        uiController.editStatusMessage = 'Release to place this straight boundary segment.';
      });
    }
    syncSurfaceDraftPreview();
  }

  /// Commits exactly one endpoint for the current finger gesture. Releasing
  /// near the first point closes the contour and auto-finishes the draft.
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

  RenderSceneObject? resolveHostWall(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) {
    if (tappedObject != null && tappedObject.kindKey == 'wall') {
      return tappedObject;
    }

    final selected = selectedObject(scene);
    if (selected != null && selected.kindKey == 'wall') {
      return selected;
    }

    return openingTool.hostWall;
  }

  RenderScenePoint snapPoint(RenderScenePoint point, [double? step]) {
    return WallAuthoringGeometry.snapPoint(
      point,
      enabled: getSnapDraftToGrid(),
      stepMeters: step ?? getGridStepMeters(),
    );
  }

  WallSnapIndex? wallSnapIndexFor({int? excludeWallId}) {
    final scene = getScene();
    if (scene == null) return null;
    var levelId = getActiveLevelId();
    if (excludeWallId != null) {
      for (final object in scene.objects) {
        if (object.kindKey == 'wall' && object.elementId == excludeWallId) {
          levelId = object.levelId ?? levelId;
          break;
        }
      }
    }
    if (getWallSnapIndexScene() == scene &&
        getWallSnapIndexLevelId() == levelId &&
        getWallSnapIndexExcludeWallId() == excludeWallId) {
      return getWallSnapIndex();
    }
    final nextIndex = WallSnapIndex.fromScene(
      scene,
      levelId: levelId,
      excludeWallId: excludeWallId,
    );
    setWallSnapIndexCache(nextIndex, scene, levelId, excludeWallId);
    return nextIndex;
  }

  RenderScenePoint draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) {
    final tolerance = (getSettings().snapTolerancePixels / 40.0).clamp(0.1, 1.0);
    return WallAuthoringGeometry.resolveLineEndpoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
      scene: getScene(),
      activeLevelId: getActiveLevelId(),
      snapToGrid: getSnapDraftToGrid(),
      gridStepMeters: getGridStepMeters(),
      snapToleranceMeters: tolerance,
      endpointSnap: getSettings().snappingEnabled && getSettings().endpointSnap,
      midpointSnap: getSettings().snappingEnabled && getSettings().midpointSnap,
      projectionMode: getProjectionMode(),
      useOrthogonalSnap: useOrthogonalSnap && getSettings().snappingEnabled,
      wallOrthogonalSnap:
          draftSession.interactionMode == RenderSceneInteractionMode.addWall ||
              draftSession.interactionMode == RenderSceneInteractionMode.moveWall,
      excludeWallId: excludeWallId,
      snapIndex: (draftSession.interactionMode == RenderSceneInteractionMode.addWall ||
              draftSession.interactionMode == RenderSceneInteractionMode.moveWall)
          ? wallSnapIndexFor(excludeWallId: excludeWallId)
          : null,
    );
  }

  /// Resolves a wall-tool point according to the active construction mode.
  /// Straight walls use endpoint/orthogonal snapping; Rectangle needs the
  /// unmodified second corner so both X and Y dimensions remain available.
  RenderScenePoint wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) {
    if (wallTool.drawMode == WallDrawMode.rectangle ||
        wallTool.drawMode == WallDrawMode.arc) {
      return WallAuthoringGeometry.snapPoint(
        rawPoint,
        enabled: getSnapDraftToGrid(),
        stepMeters: WallAuthoringGeometry.wallGridStepMeters,
      );
    }
    return draftLinePoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
    );
  }

  double snapDouble(double value, double step) {
    return WallAuthoringGeometry.snapDouble(
      value,
      enabled: getSnapDraftToGrid(),
      step: step,
    );
  }


  Future<void> commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) async {
    if (RenderSceneEditor.isGlassWall(scene, hostWall)) {
      notifyState(() {
        uiController.editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
      });
      viewportController.setOpeningDraft(null);
      return;
    }

    final openingDraft = viewportController.draftOpening;
    if (openingDraft != null && !openingDraft.valid) {
      notifyState(() {
        uiController.editStatusMessage = openingDraft.message;
      });
      return;
    }

    final offset = openingTool.offsetMeters;
    final repository = getEngineRepository();
    final isWallOpening =
        draftSession.interactionMode == RenderSceneInteractionMode.addWallOpening;
    final isDoor = draftSession.interactionMode == RenderSceneInteractionMode.addDoor;
    final kindName = isWallOpening
        ? 'Wall opening'
        : (isDoor ? 'Door' : 'Window');

    if (isEngineBacked() && repository != null && hostWall.elementId != null) {
      try {
        final result = isWallOpening
            ? (openingTool.sillHeightMeters > 0
                ? await authoringCommands.createWindow(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                    sillHeightMeters: openingTool.sillHeightMeters,
                  )
                : await authoringCommands.createDoor(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                  ))
            : (isDoor
                ? await authoringCommands.createDoor(
                    name: 'Door',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                  )
                : await authoringCommands.createWindow(
                    name: 'Window',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: openingTool.widthMeters,
                    heightMeters: openingTool.heightMeters,
                    sillHeightMeters: openingTool.sillHeightMeters,
                  ));
        await applyEngineSceneResult(
          result,
          message: '$kindName created.',
        );
        await clearDraft();
      } catch (error) {
        // Native overlap/host validation is expected user feedback, not an
        // unhandled pointer-future exception. Keep the draft alive so the
        // user can move the opening and retry without losing the preview.
        if (isMounted()) {
          notifyState(() {
            uiController.editStatusMessage =
                '$kindName could not be created: $error';
          });
        }
      }
      return;
    }
    final nextScene = isWallOpening
        ? RenderSceneEditor.addWallOpening(
            scene: scene,
            hostWall: hostWall,
            offsetMeters: offset,
            widthMeters: openingTool.widthMeters,
            heightMeters: openingTool.heightMeters,
            sillHeightMeters: openingTool.sillHeightMeters,
            levelId: hostWall.levelId ?? getActiveLevelId(),
          )
        : (isDoor
            ? RenderSceneEditor.addDoor(
                scene: scene,
                hostWall: hostWall,
                offsetMeters: offset,
                widthMeters: openingTool.widthMeters,
                heightMeters: openingTool.heightMeters,
                levelId: hostWall.levelId ?? getActiveLevelId(),
              )
            : RenderSceneEditor.addWindow(
                scene: scene,
                hostWall: hostWall,
                offsetMeters: offset,
                widthMeters: openingTool.widthMeters,
                heightMeters: openingTool.heightMeters,
                sillHeightMeters: openingTool.sillHeightMeters,
                levelId: hostWall.levelId ?? getActiveLevelId(),
              ));
    await applySceneChange(
      nextScene,
      message: '$kindName created.',
    );
    final created =
        nextScene.objects.isNotEmpty ? nextScene.objects.last : null;
    if (created != null) {
      await viewportController.selectElement(created.elementId?.toString());
      await viewportController.highlightElement(created.elementId?.toString());
    }
    await clearDraft();
  }

  void syncOpeningDraft() {
    final hostWall = openingTool.hostWall;
    if (hostWall == null) {
      viewportController.setOpeningDraft(null);
      return;
    }

    final offset = openingTool.offsetMeters;
    final kind = draftSession.interactionMode == RenderSceneInteractionMode.addDoor ||
            (draftSession.interactionMode == RenderSceneInteractionMode.moveOpening &&
                draftSession.draftMoveTarget?.kindKey == 'door')
        ? 'Door'
        : 'Window';
    final sillHeight = kind == 'Window' ? openingTool.sillHeightMeters : 0.0;
    final valid = OpeningAuthoringGeometry.isValid(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: sillHeight,
    );
    final validationMessage = OpeningAuthoringGeometry.validationMessage(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: openingTool.widthMeters,
      heightMeters: openingTool.heightMeters,
      sillHeightMeters: sillHeight,
    );

    viewportController.setOpeningDraft(
      RenderSceneOpeningDraft(
        kind: kind,
        hostWallId: hostWall.elementId,
        offsetMeters: offset,
        widthMeters: openingTool.widthMeters,
        heightMeters: openingTool.heightMeters,
        sillHeightMeters: sillHeight,
        valid: valid,
        message: valid
            ? 'Ready to create $kind.'
            : (validationMessage ?? 'Adjust the opening dimensions.'),
      ),
    );
  }

  void syncSurfaceDraftFromWalls(RenderScene scene) {
    // Tablet touch authoring can leave a small endpoint gap even when the
    // wall faces visibly meet. Try the precise topology first, then a
    // bounded architectural tolerance so Finish is not disabled for a room
    // whose walls were drawn with a finger. The fallback still requires all
    // picked segments to form one closed loop; it cannot create a bounding
    // rectangle from an incomplete selection.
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
      final polygon = (draftSession.interactionMode == RenderSceneInteractionMode.addRoof &&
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
    // Pick Walls must never fall back to the union bounding rectangle. A
    // two-wall partial selection is not a room footprint and would silently
    // create the wrong floor for L-, U- or angled plans.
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
      final roomWallIds = RenderSceneEditor.roomBoundaryWallIds(room).toSet();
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

  /// Activates 2D sketch mode to reshape an existing Floor, Ceiling or Roof.
  Future<void> startEditingSurfaceBoundary(RenderSceneObject object) async {
    final points = SurfaceAuthoringGeometry.extractSurfaceFootprint(object);
    if (points.length < 3) return;

    final targetMode = switch (object.kindKey) {
      'roof' => RenderSceneInteractionMode.addRoof,
      'ceiling' => RenderSceneInteractionMode.addCeiling,
      _ => RenderSceneInteractionMode.addFloor,
    };

    if (getProjectionMode() != RenderSceneProjectionMode.topDown) {
      await setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (object.levelId != null && getScene() != null) {
      final lvl = getScene()!.levelById(object.levelId!);
      if (lvl != null) {
        await selectLevel(lvl);
      }
    }

    await setInteractionMode(targetMode);

    notifyState(() {
      draftSession.editingSurfaceTarget = object;
      draftSession.draggingSurfaceVertexIndex = null;
      surfaceTool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      surfaceTool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      surfaceTool.replacePoints(points);
      surfaceTool.closeBoundary();
      surfaceTool.start = points.firstOrNull;
      surfaceTool.end = points.firstOrNull;
      uiController.editStatusMessage =
          'Chegara tahrirlanmoqda: burchak nuqtalarini yoki chiziqlarni torting. Yakunlash uchun Saqlash (Finish) tugmasini bosing.';
      uiController.statusMessage = uiController.editStatusMessage;
    });

    syncSurfaceDraftPreview();
  }

  /// Activates opening drawing mode on a selected host wall.
  Future<void> startWallOpeningAuthoring(RenderSceneObject hostWall) async {
    final scene = getScene();
    if (scene != null && RenderSceneQueries.isGlassWall(scene, hostWall)) {
      notifyState(() {
        uiController.editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
      });
      return;
    }

    if (getProjectionMode() != RenderSceneProjectionMode.topDown) {
      await setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (hostWall.levelId != null && scene != null) {
      final lvl = scene.levelById(hostWall.levelId!);
      if (lvl != null) {
        await selectLevel(lvl);
      }
    }

    final wallLength = RenderSceneEditor.wallLength(hostWall) ?? 3.0;
    final wallHeight = RenderSceneEditor.wallHeight(hostWall) ?? 2.7;
    final initialWidth = math.min(1.2, math.max(0.6, wallLength * 0.4));
    final initialHeight = math.min(2.1, wallHeight);
    final initialOffset = wallLength * 0.5;

    openingTool.setWidth(initialWidth);
    openingTool.setHeight(initialHeight);
    openingTool.setSillHeight(0.0);
    openingTool.setOffset(initialOffset);
    openingTool.setHostWall(hostWall);

    await setInteractionMode(RenderSceneInteractionMode.addWallOpening);

    notifyState(() {
      openingTool.setHostWall(hostWall);
      openingTool.setWidth(initialWidth);
      openingTool.setHeight(initialHeight);
      openingTool.setSillHeight(0.0);
      openingTool.setOffset(initialOffset);
      uiController.editStatusMessage =
          'Devorda o‘yiq uzunligini chizing yoki sozlang va Yakunlash (Finish) tugmasini bosing.';
      uiController.statusMessage = uiController.editStatusMessage;
    });

    syncOpeningDraft();
  }

  void handleBoundaryEditDragStart(RenderScenePoint point) {
    final points = surfaceTool.points;
    if (points.isEmpty) return;

    // 1. Check if user grabbed an existing vertex handle
    int? bestVertexIndex;
    double bestVertexDist = 0.65;
    for (var i = 0; i < points.length; i++) {
      final dist = PlanSketchGeometry.planDistance(points[i], point);
      if (dist < bestVertexDist) {
        bestVertexDist = dist;
        bestVertexIndex = i;
      }
    }
    if (bestVertexIndex != null) {
      draftSession.draggingSurfaceVertexIndex = bestVertexIndex;
      notifyState(() {
        uiController.editStatusMessage =
            '${bestVertexIndex! + 1}-burchak nuqtasi tanlandi. Siljitish uchun torting.';
      });
      return;
    }

    // 2. Check if user grabbed a line segment (edge)
    int? bestEdgeIndex;
    double bestEdgeDist = 0.45;
    for (var i = 0; i < points.length; i++) {
      final p1 = points[i];
      final p2 = points[(i + 1) % points.length];
      final dist = ViewportInputCoordinator.distanceToLineSegment2D(
        point.x,
        point.y,
        p1.x,
        p1.y,
        p2.x,
        p2.y,
      );
      if (dist < bestEdgeDist) {
        bestEdgeDist = dist;
        bestEdgeIndex = i;
      }
    }
    if (bestEdgeIndex != null) {
      final snapped = surfaceBoundarySnap(point);
      final insertIndex = bestEdgeIndex + 1;
      points.insert(insertIndex, snapped);
      draftSession.draggingSurfaceVertexIndex = insertIndex;
      syncSurfaceDraftPreview();
      notifyState(() {
        uiController.editStatusMessage = 'Chiziqda yangi burchak nuqtasi yaratildi va siljitilmoqda.';
      });
    }
  }

  void handleBoundaryEditDragUpdate(RenderScenePoint point) {
    final idx = draftSession.draggingSurfaceVertexIndex;
    if (idx != null && idx >= 0 && idx < surfaceTool.points.length) {
      final snapped = surfaceBoundarySnap(point);
      surfaceTool.points[idx] = snapped;
      if (idx == 0) {
        surfaceTool.start = snapped;
      }
      if (idx == surfaceTool.points.length - 1) {
        surfaceTool.end = snapped;
      }
      syncSurfaceDraftPreview();
      notifyState(() {
        uiController.editStatusMessage =
            '${idx + 1}-nuqta: (${snapped.x.toStringAsFixed(2)}, ${snapped.y.toStringAsFixed(2)})';
      });
    }
  }

  void handleBoundaryEditDragEnd() {
    if (draftSession.draggingSurfaceVertexIndex != null) {
      draftSession.draggingSurfaceVertexIndex = null;
      if (surfaceTool.points.isNotEmpty) {
        surfaceTool.end = surfaceTool.points.last;
      }
      syncSurfaceDraftPreview();
      notifyState(() {
        uiController.editStatusMessage =
            'Chegara o‘zgartirildi. Keyingi nuqtani chizing yoki Yakunlang.';
      });
    }
  }

  Future<void> commitEditingSurfaceBoundary() async {
    final target = draftSession.editingSurfaceTarget;
    final scene = getScene();
    if (target == null || scene == null) {
      await clearDraft();
      return;
    }
    final points = List<RenderScenePoint>.from(surfaceTool.points);
    if (points.length < 3) {
      notifyState(() {
        uiController.editStatusMessage = 'Chegara kamida 3 ta nuqtadan iborat bo‘lishi kerak.';
      });
      return;
    }

    final repository = getEngineRepository();
    final targetElementId = target.elementId;

    if (isEngineBacked() && repository != null && getActiveLevelId() != null) {
      try {
        final rawAssembly = target.metadata['assembly_id'] ?? target.metadata['assemblyId'];
        final parsedAssembly = rawAssembly is int
            ? rawAssembly
            : (rawAssembly is num
                ? rawAssembly.toInt()
                : int.tryParse(rawAssembly?.toString() ?? ''));
        final assemblyId = parsedAssembly ??
            (draftSession.interactionMode == RenderSceneInteractionMode.addRoof
                ? (surfaceTool.roofAssemblyId != 0
                    ? surfaceTool.roofAssemblyId
                    : (await authoringCommands.defaultAssemblyId('Roof') ?? 0))
                : draftSession.interactionMode == RenderSceneInteractionMode.addFloor &&
                        surfaceTool.floorAssemblyId != 0
                    ? surfaceTool.floorAssemblyId
                    : (await authoringCommands.defaultAssemblyId(
                          draftSession.interactionMode == RenderSceneInteractionMode.addFloor
                              ? 'Floor'
                              : 'Ceiling',
                        ) ?? 0));

        final rawRoofType = target.metadata['roof_type'];
        final roofType = rawRoofType is int
            ? rawRoofType
            : (rawRoofType is num
                ? rawRoofType.toInt()
                : (int.tryParse(rawRoofType?.toString() ?? '') ?? 0));

        final rawThickness = target.metadata['thickness_meters'] ??
            target.metadata['thickness'];
        final thickness = rawThickness is num
            ? rawThickness.toDouble()
            : (double.tryParse(rawThickness?.toString() ?? '') ??
                surfaceTool.thicknessMeters);

        final rawOffset = target.metadata['vertical_offset_meters'] ??
            target.metadata['vertical_offset'] ??
            target.metadata['elevation_offset'];
        final verticalOffset = rawOffset is num
            ? rawOffset.toDouble()
            : (double.tryParse(rawOffset?.toString() ?? '') ?? 0.0);

        final result = await authoringCommands.createProfile(
          targetKind: surfaceTargetKind(),
          draftMode: 0,
          levelId: target.levelId ?? getActiveLevelId()!,
          points: points,
          wallIds: const <int>[],
          closed: true,
          thicknessMeters: thickness,
          heightMeters: surfaceTool.heightMeters,
          verticalOffsetMeters: verticalOffset,
          assemblyId: assemblyId,
          roofType: roofType,
        );

        final createdId = authoringCommands.lastCreatedElementId;
        if (targetElementId != null && targetElementId != createdId) {
          try {
            await authoringCommands.deleteElement(targetElementId);
          } catch (_) {}
        }

        await applyEngineSceneResult(
          result,
          message: '${surfaceKindLabel()} chegarasi yangilandi.',
        );
        if (createdId != null) {
          await viewportController.selectElement(createdId.toString());
          await viewportController.highlightElement(createdId.toString());
        }
        await clearDraft();
      } catch (error) {
        if (!isMounted()) return;
        notifyState(() {
          uiController.editStatusMessage = 'Chegarani saqlashda xatolik: $error';
          uiController.statusMessage = uiController.editStatusMessage;
        });
      }
      return;
    }

    final nextScene = RenderSceneEditor.updateSurfaceBoundary(
      scene: scene,
      object: target,
      polygon: points,
    );
    await applySceneChange(
      nextScene,
      message: '${surfaceKindLabel()} chegarasi yangilandi.',
    );
    if (targetElementId != null) {
      await viewportController.selectElement(targetElementId.toString());
      await viewportController.highlightElement(targetElementId.toString());
    }
    await clearDraft();
  }

}
