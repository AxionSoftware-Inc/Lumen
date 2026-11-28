import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/stair_authoring_geometry.dart';
import '../../application/room/room_placement_preview_planner.dart';
import '../../application/scene/render_scene_editor.dart';
import '../../application/unified_scene_mutation_coordinator.dart';
import '../authoring_workspace_bridge.dart';
import '../viewer_draft_session_controller.dart';
import 'stair_tool_controller.dart';

/// Coordinates stair path point collection and single-transaction commit.
class StairViewportHandler {
  const StairViewportHandler({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  StairToolController get stairTool => bridge.stairTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  bool isEngineBacked() =>
      bridge.isEngineBacked && bridge.engineRepository != null;
  RenderSceneLevel? activeLevel(RenderScene scene) => bridge.activeLevel(scene);
  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId) =>
      bridge.nextHigherLevel(scene, baseLevelId);
  RenderScenePoint draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      hub.surfaceEditing.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );
  Future<void> applyEngineSceneResult(
    dynamic result, {
    required String message,
  }) =>
      hub.state.applyEngineSceneResult(
        result as RenderSceneLoadResult,
        message: message,
      );
  Future<void> clearDraft() => hub.state.clearDraft();
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  void syncStairDraftPreview() {
    final scene = sessionState.scene;
    final pts = stairTool.previewLayoutPoints();
    if (scene == null || pts.isEmpty) {
      viewportController.setWallDraft(null, null);
    viewportController.setStairDraft(null);
      return;
    }
    final active = activeLevel(scene);
    final base = scene.levelById(stairTool.baseLevelId ?? active?.levelId) ??
        active;
    final activeTop =
        base == null ? null : nextHigherLevel(scene, base.levelId);
    final top =
        scene.levelById(stairTool.topLevelId ?? activeTop?.levelId) ??
            activeTop;
    final isShort = stairTool.heightMode == StairHeightMode.shortSteps;
    final storyRise = isShort
        ? stairTool.customRiseHeightMeters
        : (base != null && top != null
            ? (top.elevationMeters - base.elevationMeters).abs()
            : 3.0);
    final treadCount = isShort
        ? stairTool.stepCount
        : ((storyRise > 0.1 ? storyRise : 3.0) / 0.175).round().clamp(2, 60);
    var drawnRun = 0.0;
    for (var i = 1; i < pts.length; i++) {
      drawnRun += pts[i].distanceTo(pts[i - 1]);
    }
    final maxRun = StairAuthoringGeometry.requiredTotalRunMeters(
      riseMeters: storyRise,
      explicitTreadCount: isShort ? stairTool.stepCount : null,
    );
    final placedTreads = maxRun > 1e-4
        ? ((drawnRun / maxRun) * treadCount).round().clamp(0, treadCount)
        : 0;
    final shapeLabel = switch (stairTool.layoutKind) {
      1 => 'L-shakl',
      2 => 'U-shakl',
      3 => 'Ixtiyoriy (${pts.length} nuqta)',
      _ => 'To\'g\'ri',
    };
    viewportController.setWallDraft(null, null);
    viewportController.setStairDraft(
      RenderSceneStairDraft(
        pathPoints: pts,
        widthMeters: stairTool.widthMeters,
        landingDepthMeters: stairTool.landingDepthMeters,
        layoutKind: stairTool.layoutKind,
        treadCount: treadCount,
        label: '$shapeLabel · $placedTreads/$treadCount pog\'ona',
      ),
    );
  }

  /// Clamps [candidateEnd] so total stair run never exceeds the tread run
  /// required to reach the selected Top Level (or explicit short-step rise).
  RenderScenePoint clampStairPointToLevelRun(
    RenderScenePoint start,
    RenderScenePoint candidateEnd,
  ) {
    final scene = sessionState.scene;
    if (scene == null) return candidateEnd;
    final active = activeLevel(scene);
    final base = scene.levelById(stairTool.baseLevelId ?? active?.levelId) ??
        active;
    final activeTop =
        base == null ? null : nextHigherLevel(scene, base.levelId);
    final top =
        scene.levelById(stairTool.topLevelId ?? activeTop?.levelId) ??
            activeTop;
    final isShort = stairTool.heightMode == StairHeightMode.shortSteps;
    final storyRise = isShort
        ? stairTool.customRiseHeightMeters
        : (base != null && top != null
            ? (top.elevationMeters - base.elevationMeters).abs()
            : 3.0);
    final maxRun = StairAuthoringGeometry.requiredTotalRunMeters(
      riseMeters: storyRise,
      explicitTreadCount: isShort ? stairTool.stepCount : null,
    );
    var usedRun = 0.0;
    final committed = stairTool.pathPoints;
    for (var i = 1; i < committed.length; i++) {
      usedRun += committed[i].distanceTo(committed[i - 1]);
    }
    final remaining = (maxRun - usedRun).clamp(0.0, maxRun);
    if (remaining < 0.25) return start;
    return StairAuthoringGeometry.clampStairSegmentEnd(
      start: start,
      candidateEnd: candidateEnd,
      remainingRunMeters: remaining,
    );
  }

  Future<void> handleTap(RenderScenePoint? modelPoint) async {
    final scene = sessionState.scene;
    if (scene == null || modelPoint == null) {
      notifyState(() => uiController.editStatusMessage =
          'Place the stair path points on the 2D plan.');
      return;
    }
    final active = activeLevel(scene);
    final top = active == null ? null : nextHigherLevel(scene, active.levelId);
    final isShortStair = stairTool.heightMode == StairHeightMode.shortSteps;
    if (active == null ||
        (!isShortStair && top == null && stairTool.topLevelId == null)) {
      notifyState(() =>
          uiController.editStatusMessage = 'A stair needs an active Base Level.');
      return;
    }
    final referencePoint = stairTool.pathPoints.lastOrNull ?? stairTool.start;
    final rawSnapped =
        draftLinePoint(rawPoint: modelPoint, referenceStart: referencePoint);
    final point = referencePoint == null
        ? rawSnapped
        : clampStairPointToLevelRun(referencePoint, rawSnapped);
    if (!stairTool.hasStart) {
      stairTool.begin(point);
      syncStairDraftPreview();
      notifyState(() => uiController.editStatusMessage =
          'Boshlang\'ich nuqta qo\'yildi. Keyingi nuqtani bosing.');
      return;
    }
    stairTool.addPoint(point);
    syncStairDraftPreview();
    if (stairTool.hasCompleteLayout) {
      await commitDraft();
    } else if (stairTool.layoutKind == 3) {
      notifyState(() => uiController.editStatusMessage =
          '${stairTool.pathPoints.length} nuqta qo\'shildi. Davom eting yoki Finish (✓) bosing.');
    } else if (stairTool.canAutoGenerateLayout) {
      final remaining =
          stairTool.requiredPointCount - stairTool.pathPoints.length;
      notifyState(() => uiController.editStatusMessage =
          '1-marsh belgilandi! Tugatish uchun Finish (✓) bosing yoki yana $remaining nuqta qo\'ying.');
    } else {
      final remaining =
          stairTool.requiredPointCount - stairTool.pathPoints.length;
      notifyState(() => uiController.editStatusMessage =
          'Yana $remaining ta nuqta qo\'ying (${stairTool.layoutKind == 1 ? 'L' : 'U'} zina).');
    }
  }

  Future<void> commitDraft() async {
    if (stairTool.layoutKind != 0 &&
        stairTool.layoutKind != 3 &&
        !stairTool.hasCompleteLayout &&
        stairTool.canAutoGenerateLayout) {
      stairTool.applyGuidedLayout();
    }
    final scene = sessionState.scene;
    final start = stairTool.start;
    final end = stairTool.end;
    final pathPoints = stairTool.pathPoints;
    final isShortStair = stairTool.heightMode == StairHeightMode.shortSteps;
    final activeBase = scene == null ? null : activeLevel(scene);
    final base = scene == null
        ? null
        : scene.levelById(stairTool.baseLevelId ?? activeBase?.levelId) ??
            activeBase;
    final activeTop =
        base == null || scene == null ? null : nextHigherLevel(scene, base.levelId);
    final top = scene == null
        ? null
        : scene.levelById(stairTool.topLevelId ?? activeTop?.levelId) ??
            activeTop;
    if (scene == null || start == null || end == null || base == null) return;
    if (!isShortStair &&
        (top == null || top.elevationMeters <= base.elevationMeters + 0.05)) {
      notifyState(() => uiController.editStatusMessage =
          "Qavatlararo zina uchun Yuqori qavat (Top Level) Asosiy qavatdan baland bo'lishi kerak.");
      return;
    }
    if (!isEngineBacked()) {
      notifyState(() => uiController.editStatusMessage =
          'Stair productionda engine-backed mode talab qiladi.');
      return;
    }

    final units = sessionState.units;
    late final dynamic result;
    late final int treadCount;
    late final double riseMeters;

    if (stairTool.layoutKind != 0) {
      final metrics = StairAuthoringGeometry.layoutMetrics(
        pathPoints: pathPoints,
        requiredPointCount: stairTool.requiredPointCount,
        baseLevel: base,
        topLevel: isShortStair ? null : top,
        explicitTreadCount: isShortStair ? stairTool.stepCount : null,
        explicitTotalRiseMeters:
            isShortStair ? stairTool.customRiseHeightMeters : null,
      );
      if (metrics == null) {
        notifyState(() => uiController.editStatusMessage =
            'Stair path must contain complete flights and be at least 0.5 m long.');
        return;
      }
      treadCount = metrics.treadCount;
      riseMeters = metrics.totalRiseMeters;
      result = await authoringCommands.createStairLayout(
        baseLevelId: base.levelId,
        topLevelId: isShortStair ? base.levelId : (top?.levelId ?? base.levelId),
        pathPoints: pathPoints,
        widthMeters: stairTool.widthMeters,
        totalRiseMeters: metrics.totalRiseMeters,
        riserCount: metrics.riserCount,
        treadCount: metrics.treadCount,
        landingDepthMeters: stairTool.landingDepthMeters,
        layoutKind: stairTool.layoutKind,
        railingEnabled: stairTool.railingEnabled,
      );
    } else {
      final preview = StairAuthoringGeometry.preview(
        start: start,
        end: end,
        baseLevel: base,
        topLevel: isShortStair ? null : top,
        explicitTreadCount: isShortStair ? stairTool.stepCount : null,
        explicitTotalRiseMeters:
            isShortStair ? stairTool.customRiseHeightMeters : null,
      );
      if (preview == null) {
        final run = start.distanceTo(end);
        notifyState(() => uiController.editStatusMessage = run < 0.5
            ? 'A stair run must be at least ${units.formatLength(0.5)}.'
            : 'Top Level must be above Base Level.');
        return;
      }
      treadCount = preview.treadCount;
      riseMeters = preview.riseMeters;
      result = await authoringCommands.createStair(
        baseLevelId: base.levelId,
        topLevelId: isShortStair ? base.levelId : (top?.levelId ?? base.levelId),
        start: preview.start,
        direction: preview.direction,
        widthMeters: stairTool.widthMeters,
        totalRiseMeters: preview.riseMeters,
        totalRunMeters: preview.runMeters,
        riserCount: preview.riserCount,
        treadCount: preview.treadCount,
      );
    }

    final levelLabel = isShortStair
        ? '${base.name} ($treadCount pog\'ona, ${units.formatLength(riseMeters)})'
        : '${base.name} → ${top?.name ?? base.name}';
    await applyEngineSceneResult(result, message: 'Stair created: $levelLabel.');
    final id = authoringCommands.lastCreatedElementId;
    viewportController.setWallDraft(null, null);
    viewportController.setStairDraft(null);
    await clearDraft();
    if (id != null) {
      await viewportController.selectElement(id.toString());
    }
  }
}

/// Coordinates Revit-like local room enclosure preview and release commit.
class RoomViewportHandler {
  const RoomViewportHandler({
    required this.bridge,
    required this.hub,
  });

  final AuthoringWorkspaceBridge bridge;
  final AuthoringCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  UnifiedSceneMutationCoordinator get mutationCoordinator =>
      bridge.mutationCoordinator;
  Future<void> clearDraft() => hub.state.clearDraft();
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  List<RenderScenePoint> _buildInvalidRoomMarker(
    RenderScenePoint point, [
    double size = 0.9,
  ]) {
    final half = size * 0.5;
    return <RenderScenePoint>[
      RenderScenePoint(x: point.x - half, y: point.y - half, z: point.z),
      RenderScenePoint(x: point.x + half, y: point.y - half, z: point.z),
      RenderScenePoint(x: point.x + half, y: point.y + half, z: point.z),
      RenderScenePoint(x: point.x - half, y: point.y + half, z: point.z),
    ];
  }

  void updatePreview(RenderSceneTapDetails details) {
    if (details.pointerCount > 1) return;
    final scene = sessionState.scene;
    final point = details.modelPoint;
    if (scene == null || point == null) return;

    final plan = RoomPlacementPreviewPlanner.plan(
      scene: scene,
      point: point,
      activeLevelId: sessionState.activeLevelId,
      pickedObject: details.pickedObject,
    );
    final area = plan.areaSquareMeters;

    notifyState(() {
      draftSession.draftRoom = plan.room;
      draftSession.draftRoomPoint = point;
      draftSession.draftRoomValid = plan.valid;
      uiController.editStatusMessage = plan.valid
          ? 'Valid room: ${area == null ? '--' : '${area.round()}'} m². Qo‘yish uchun bosing/qo‘yib yuboring (Release to place).'
          : 'Xona joylashuvi xato: devorlar bilan to‘liq o‘ralmagan (Not Enclosed).';
      uiController.statusMessage = uiController.editStatusMessage;
    });

    final List<RenderScenePoint> draftPoints;
    final String draftLabel;
    final double? draftArea;
    final String kind;

    if (plan.valid && plan.previewPoints.isNotEmpty) {
      kind = 'room-valid';
      draftPoints = plan.previewPoints;
      draftLabel = plan.room?.metadata['name']?.toString() ??
          plan.room?.metadata['room_name']?.toString() ??
          'Xona';
      draftArea = area;
    } else {
      kind = 'room-invalid';
      draftPoints = _buildInvalidRoomMarker(point);
      draftLabel = 'Yopiq emas';
      draftArea = null;
    }

    viewportController.setSurfaceDraft(
      RenderSceneSurfaceDraft(
        kind: kind,
        points: draftPoints,
        closed: true,
        label: draftLabel,
        areaSquareMeters: draftArea,
      ),
    );
  }

  RenderSceneObject _resolveCommittedRoom(
    RenderScene resultScene,
    RenderSceneObject roomPreview,
    RenderScenePoint? targetPoint,
  ) {
    final activeLevelId = sessionState.activeLevelId;
    return (targetPoint != null
            ? RenderSceneEditor.roomContainingPoint(
                resultScene,
                targetPoint,
                levelId: activeLevelId,
              )
            : null) ??
        (targetPoint != null
            ? RenderSceneEditor.roomContainingPoint(resultScene, targetPoint)
            : null) ??
        (roomPreview.elementId != null
            ? resultScene.objectById(roomPreview.elementId)
            : null) ??
        (roomPreview.bounds.isFinite
            ? RenderSceneEditor.roomContainingPoint(
                resultScene,
                roomPreview.bounds.center,
              )
            : null) ??
        resultScene.objects.where((o) => o.kindKey == 'room').firstOrNull ??
        roomPreview;
  }

  Future<void> commitPlacement({
    RenderScenePoint? point,
    BuildContext? context,
  }) async {
    final scene = sessionState.scene;
    final roomPreview = draftSession.draftRoom;
    final targetPoint = point ?? draftSession.draftRoomPoint;
    if (scene == null || !draftSession.draftRoomValid || roomPreview == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Xona joylashtirilmadi: hudud devorlar bilan to‘liq o‘ralmagan (Not Enclosed).';
        uiController.statusMessage = uiController.editStatusMessage;
      });
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '⚠️ Xona joylashtirilmadi: Hudud devorlar bilan to‘liq o‘ralmagan (Not Enclosed). Devorlar tutashganini tekshiring.',
            ),
            backgroundColor: Color(0xFFD97706),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    try {
      await mutationCoordinator.execute(
        scene: scene,
        message: 'Room placed and room quantities updated.',
        engineAction: (commands) => commands.detectRooms(),
        fallbackAction: (s) => RenderSceneRoomDetector.detectRooms(s),
      );
      final updatedScene = sessionState.scene ?? scene;
      final committedRoom =
          _resolveCommittedRoom(updatedScene, roomPreview, targetPoint);

      final id = committedRoom.elementId;
      if (id != null) {
        await viewportController.selectElement(id.toString());
        await viewportController.highlightElement(id.toString());
      }
      await clearDraft();

      if (context != null && context.mounted) {
        final roomName = committedRoom.metadata['name']?.toString() ??
            committedRoom.metadata['room_name']?.toString() ??
            'Xona';
        final roomArea = committedRoom.metadata['area_m2'];
        final areaStr =
            roomArea is num ? '${roomArea.toStringAsFixed(1)} m²' : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✓ Xona qo‘yildi: $roomName${areaStr.isNotEmpty ? " ($areaStr)" : ""}',
            ),
            backgroundColor: const Color(0xFF059669),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (error) {
      notifyState(() {
        uiController.editStatusMessage = 'Room placement failed: $error';
        uiController.statusMessage = uiController.editStatusMessage;
      });
    }
  }
}
