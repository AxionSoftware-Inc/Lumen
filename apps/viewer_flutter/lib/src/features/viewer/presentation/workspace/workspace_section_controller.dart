import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';

/// Coordinates section-cut drafting, creation, deletion, and plan view-range
/// updates outside `_ViewerHomePageState`.
class WorkspaceSectionController {
  const WorkspaceSectionController({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  ViewerDraftSessionController get draftSession => runtime.draftSession;
  RenderSceneViewportController get viewportController =>
      runtime.viewportController;
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;
  bool getSnapDraftToGrid() => runtime.snapDraftToGrid;
  RenderScenePoint snapPoint(RenderScenePoint point) =>
      bundle.surfaceEditingHandler.snapPoint(point);
  RenderScene sceneForViewport(RenderScene scene) =>
      bundle.viewStateCoordinator.policy.sceneForViewport(scene);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode) =>
      bundle.viewCommandsController.setProjectionMode(mode);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      bundle.authoringStateCoordinator.setInteractionMode(mode);
  Future<void> openSectionViewTab(RenderSceneSection section) =>
      bundle.projectViewsCoordinator.openSectionViewTab(section);
  Future<void> closeOpenedViewTab(String tabId) =>
      bundle.projectViewsCoordinator.closeOpenedViewTab(tabId);
  void markProjectDirty() => sessionState.projectHasChanges = true;

  Future<void> setPlanViewRangeMeters(double value) async {
    if (!value.isFinite || value <= 0.05) return;
    final clamped = value.clamp(0.1, 20.0);
    notifyState(() {
      sessionState.planViewRangeMeters = clamped;
      uiController.statusMessage =
          'Plan view range: ${sessionState.units.formatLength(clamped)}';
    });
    final scene = sessionState.scene;
    if (scene != null && sessionState.projectionMode == RenderSceneProjectionMode.topDown) {
      await viewportController.updateRenderScene(sceneForViewport(scene));
      await viewportController.setVisibleKinds(sessionState.visibleKinds);
    }
  }

  Future<void> startSectionDrafting() async {
    final scene = sessionState.scene;
    if (scene == null || uiController.workspaceBusy) return;

    if (sessionState.projectionMode != RenderSceneProjectionMode.topDown) {
      await setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    await setInteractionMode(RenderSceneInteractionMode.addSection);
    notifyState(() {
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      uiController.editStatusMessage =
          'Qirqim (Section) chizish: rejadagi boshlang‘ich nuqtani bosing yoki torting.';
      uiController.statusMessage = uiController.editStatusMessage;
    });
    viewportController.setSectionDraft(null);
  }

  String nextAvailableSectionName() {
    final scene = sessionState.scene;
    final existingNames =
        scene?.sections.map((s) => s.name.trim().toLowerCase()).toSet() ??
            <String>{};
    for (var i = 1; i <= 100; i++) {
      if (!existingNames.contains('section $i')) {
        return 'Section $i';
      }
    }
    return 'Section ${(scene?.sections.length ?? 0) + 1}';
  }

  void updateSectionDraftPreview(
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    final name = nextAvailableSectionName();
    final draft = RenderSceneSection(name: name, start: start, end: end);
    draftSession.draftSectionEnd = end;
    viewportController.setSectionDraft(draft);
    notifyState(() {
      final dist = start.distanceTo(end);
      uiController.editStatusMessage =
          'Qirqim ($name): ${sessionState.units.formatLength(dist)}';
      uiController.statusMessage = uiController.editStatusMessage;
    });
  }

  Future<void> handleAddSectionTap(RenderScenePoint? modelPoint) async {
    if (modelPoint == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Qirqim nuqtasini belgilash uchun 2D rejani bosing.';
        uiController.statusMessage = uiController.editStatusMessage;
      });
      return;
    }

    final snappedPoint = bundle.surfaceEditingHandler.draftLinePoint(
      rawPoint: modelPoint,
      referenceStart: draftSession.draftSectionStart,
      useOrthogonalSnap: true,
    );

    if (draftSession.draftSectionStart == null) {
      notifyState(() {
        draftSession.draftSectionStart = snappedPoint;
        draftSession.draftSectionEnd = snappedPoint;
        uiController.editStatusMessage =
            'Boshlang‘ich nuqta qo‘yildi. Qirqim oxirgi nuqtasini bosing yoki torting.';
        uiController.statusMessage = uiController.editStatusMessage;
      });
      updateSectionDraftPreview(snappedPoint, snappedPoint);
      return;
    }

    final start = draftSession.draftSectionStart!;
    final end = snappedPoint;
    if (start.distanceTo(end) < 0.3) {
      notifyState(() {
        uiController.editStatusMessage =
            'Qirqim chizig‘i kamida 0.3 m bo‘lishi kerak.';
      });
      return;
    }
    await commitSectionDraft(start, end);
  }

  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end, {
    BuildContext? context,
  }) async {
    final scene = sessionState.scene;
    if (scene == null) return;

    final name = nextAvailableSectionName();
    final newSection = RenderSceneSection(name: name, start: start, end: end);
    final nextScene = RenderSceneEditor.addSection(
      scene: scene,
      section: newSection,
    );

    viewportController.setSectionDraft(null);
    notifyState(() {
      sessionState.scene = nextScene;
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      markProjectDirty();
      uiController.statusMessage = 'Qirqim "$name" yaratildi';
      uiController.editStatusMessage = null;
    });

    await setInteractionMode(RenderSceneInteractionMode.select);
    await viewportController.updateRenderScene(sceneForViewport(nextScene));

    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Qirqim "$name" yaratildi'),
          action: SnackBarAction(
            label: 'Ochish',
            onPressed: () => openSectionViewTab(newSection),
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> deleteSection(
    BuildContext context,
    RenderSceneSection section,
  ) async {
    final scene = sessionState.scene;
    if (scene == null || uiController.workspaceBusy || !context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Qirqimni o'chirish: ${section.name}"),
        content: Text(
          'Haqiqatan ham "${section.name}" qirqimini loyihadan o\'chirmoqchimisiz?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text("O'chirish"),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    unawaited(closeOpenedViewTab('section-${section.name}'));
    final nextScene = RenderSceneEditor.removeSection(
      scene: scene,
      sectionName: section.name,
    );
    notifyState(() {
      sessionState.scene = nextScene;
      if (sessionState.activeSectionView?.name == section.name) {
        sessionState.activeSectionView = null;
      }
      markProjectDirty();
      uiController.statusMessage = "${section.name} o'chirildi";
    });
    if (sessionState.activeSectionView == null) {
      await viewportController.setSectionView(null);
    }
    await viewportController.updateRenderScene(sceneForViewport(nextScene));
  }
}
