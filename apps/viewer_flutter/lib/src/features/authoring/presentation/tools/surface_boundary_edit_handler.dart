import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/geometry/plan_sketch_geometry.dart';
import '../../application/geometry/surface_authoring_geometry.dart';
import '../viewer_draft_session_controller.dart';
import 'surface_tool_controller.dart';
import 'viewport_input_coordinator.dart';

/// Handles 2D boundary reshaping for existing Floor, Ceiling, or Roof elements.
class SurfaceBoundaryEditHandler {
  const SurfaceBoundaryEditHandler({
    required this.uiController,
    required this.sessionState,
    required this.draftSession,
    required this.surfaceTool,
    required this.viewportController,
    required this.authoringCommands,
    required this.isMounted,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.surfaceKindLabel,
    required this.surfaceTargetKind,
    required this.surfaceBoundarySnap,
    required this.syncSurfaceDraftPreview,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.clearDraft,
    required this.setInteractionMode,
    required this.setProjectionMode,
    required this.selectLevel,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final ViewerDraftSessionController draftSession;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final bool Function() isMounted;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final String Function() surfaceKindLabel;
  final int Function() surfaceTargetKind;
  final RenderScenePoint Function(RenderScenePoint rawPoint) surfaceBoundarySnap;
  final void Function() syncSurfaceDraftPreview;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
  }) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message})
      applySceneChange;
  final Future<void> Function() clearDraft;
  final Future<void> Function(RenderSceneInteractionMode mode)
      setInteractionMode;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final Future<void> Function(RenderSceneLevel level) selectLevel;
  final void Function(VoidCallback fn) notifyState;

  /// Activates 2D sketch mode to reshape an existing Floor, Ceiling or Roof.
  Future<void> startEditingSurfaceBoundary(RenderSceneObject object) async {
    final points = SurfaceAuthoringGeometry.extractSurfaceFootprint(object);
    if (points.length < 3) return;

    final targetMode = switch (object.kindKey) {
      'roof' => RenderSceneInteractionMode.addRoof,
      'ceiling' => RenderSceneInteractionMode.addCeiling,
      _ => RenderSceneInteractionMode.addFloor,
    };

    if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
      await setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (object.levelId != null && sessionState.scene != null) {
      final lvl = sessionState.scene!.levelById(object.levelId!);
      if (lvl != null) {
        await selectLevel(lvl);
      }
    }

    await setInteractionMode(targetMode);

    notifyState(() {
      draftSession.editingSurfaceTarget = object;
      draftSession.draggingSurfaceVertexIndex = null;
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

  void handleBoundaryEditDragStart(RenderScenePoint point) {
    final points = surfaceTool.points;
    if (points.isEmpty) return;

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
        uiController.editStatusMessage =
            'Chiziqda yangi burchak nuqtasi yaratildi va siljitilmoqda.';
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
    final scene = sessionState.scene;
    if (target == null || scene == null) {
      await clearDraft();
      return;
    }
    final points = List<RenderScenePoint>.from(surfaceTool.points);
    if (points.length < 3) {
      notifyState(() {
        uiController.editStatusMessage =
            'Chegara kamida 3 ta nuqtadan iborat bo‘lishi kerak.';
      });
      return;
    }

    final repository = getEngineRepository();
    final targetElementId = target.elementId;

    if (isEngineBacked() &&
        repository != null &&
        sessionState.activeLevelId != null) {
      try {
        final rawAssembly =
            target.metadata['assembly_id'] ?? target.metadata['assemblyId'];
        final parsedAssembly = rawAssembly is int
            ? rawAssembly
            : (rawAssembly is num
                ? rawAssembly.toInt()
                : int.tryParse(rawAssembly?.toString() ?? ''));
        final assemblyId = parsedAssembly ??
            await surfaceTool.resolveDefaultAssemblyId(
              draftSession.interactionMode,
              authoringCommands,
            );

        final rawRoofType = target.metadata['roof_type'];
        final roofType = rawRoofType is int
            ? rawRoofType
            : (rawRoofType is num
                ? rawRoofType.toInt()
                : (int.tryParse(rawRoofType?.toString() ?? '') ?? 0));

        final rawThickness =
            target.metadata['thickness_meters'] ?? target.metadata['thickness'];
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
          levelId: target.levelId ?? sessionState.activeLevelId!,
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
          uiController.editStatusMessage =
              'Chegarani saqlashda xatolik: $error';
          uiController.statusMessage = uiController.editStatusMessage;
        });
      }
      return;
    }

    notifyState(() {
      uiController.editStatusMessage =
          '${surfaceKindLabel()} boundary editing requires the C++ native engine.';
      uiController.statusMessage = uiController.editStatusMessage;
    });
  }
}
