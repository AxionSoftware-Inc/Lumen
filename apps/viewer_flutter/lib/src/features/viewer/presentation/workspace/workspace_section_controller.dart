import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';

/// Coordinates section-cut drafting, creation, deletion, and plan view-range
/// updates outside `_ViewerHomePageState`.
class WorkspaceSectionController {
  const WorkspaceSectionController({
    required this.uiController,
    required this.draftSession,
    required this.viewportController,
    required this.getScene,
    required this.setScene,
    required this.getActiveSectionView,
    required this.setActiveSectionView,
    required this.getProjectionMode,
    required this.getPlanViewRangeMeters,
    required this.setPlanViewRangeMetersState,
    required this.getVisibleKinds,
    required this.getSnapDraftToGrid,
    required this.snapPoint,
    required this.sceneForViewport,
    required this.getUnits,
    required this.setProjectionMode,
    required this.setInteractionMode,
    required this.openSectionViewTab,
    required this.closeOpenedViewTab,
    required this.markProjectDirty,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final RenderSceneViewportController viewportController;
  final RenderScene? Function() getScene;
  final void Function(RenderScene scene) setScene;
  final RenderSceneSection? Function() getActiveSectionView;
  final void Function(RenderSceneSection? section) setActiveSectionView;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final double Function() getPlanViewRangeMeters;
  final void Function(double value) setPlanViewRangeMetersState;
  final Set<String> Function() getVisibleKinds;
  final bool Function() getSnapDraftToGrid;
  final RenderScenePoint Function(RenderScenePoint point) snapPoint;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final ProjectUnitSettings Function() getUnits;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionMode;
  final Future<void> Function(RenderSceneInteractionMode mode) setInteractionMode;
  final Future<void> Function(RenderSceneSection section) openSectionViewTab;
  final Future<void> Function(String tabId) closeOpenedViewTab;
  final VoidCallback markProjectDirty;
  final void Function(VoidCallback fn) notifyState;

  Future<void> setPlanViewRangeMeters(double value) async {
    if (!value.isFinite || value <= 0.05) return;
    final clamped = value.clamp(0.1, 20.0);
    notifyState(() {
      setPlanViewRangeMetersState(clamped);
      uiController.statusMessage =
          'Plan view range: ${getUnits().formatLength(clamped)}';
    });
    final scene = getScene();
    if (scene != null && getProjectionMode() == RenderSceneProjectionMode.topDown) {
      await viewportController.updateRenderScene(sceneForViewport(scene));
      await viewportController.setVisibleKinds(getVisibleKinds());
    }
  }

  Future<void> startSectionDrafting() async {
    final scene = getScene();
    if (scene == null || uiController.workspaceBusy) return;

    if (getProjectionMode() != RenderSceneProjectionMode.topDown) {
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
    final scene = getScene();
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
          'Qirqim ($name): ${getUnits().formatLength(dist)}';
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

    final snappedPoint =
        getSnapDraftToGrid() ? snapPoint(modelPoint) : modelPoint;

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
    if (start.distanceTo(end) < 0.3) return;
    await commitSectionDraft(start, end);
  }

  Future<void> commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end, {
    BuildContext? context,
  }) async {
    final scene = getScene();
    if (scene == null) return;

    final name = nextAvailableSectionName();
    final newSection = RenderSceneSection(name: name, start: start, end: end);
    final nextScene = RenderSceneEditor.addSection(
      scene: scene,
      section: newSection,
    );

    viewportController.setSectionDraft(null);
    notifyState(() {
      setScene(nextScene);
      draftSession.draftSectionStart = null;
      draftSession.draftSectionEnd = null;
      draftSession.interactionMode = RenderSceneInteractionMode.select;
      markProjectDirty();
      uiController.statusMessage = 'Qirqim "$name" yaratildi';
      uiController.editStatusMessage = null;
    });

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
    final scene = getScene();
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
      setScene(nextScene);
      if (getActiveSectionView()?.name == section.name) {
        setActiveSectionView(null);
      }
      markProjectDirty();
      uiController.statusMessage = "${section.name} o'chirildi";
    });
    if (getActiveSectionView() == null) {
      await viewportController.setSectionView(null);
    }
    await viewportController.updateRenderScene(sceneForViewport(nextScene));
  }
}
