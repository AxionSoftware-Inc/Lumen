import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../annotations/application/annotation_workspace_runtime.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/scene/render_scene_ground_helper.dart';

/// Presents committed semantic [RenderScene] snapshots to the workspace and
/// viewport via a serialized latest-wins queue.
class AuthoringSceneCommitPresenter {
  const AuthoringSceneCommitPresenter({
    required this.uiController,
    required this.sessionState,
    required this.viewportController,
    required this.viewWorkspace,
    required this.sceneCommitQueue,
    required this.selectedObject,
    required this.resolveInitialLevelId,
    required this.defaultVisibleKindsForProjection,
    required this.sanitizeVisibleKinds,
    required this.ensurePlanCoreVisibility,
    required this.sceneForViewport,
    required this.scheduleRecoveryAutosave,
    required this.mergeCustomizationsIntoScene,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final RenderSceneViewportController viewportController;
  final ViewWorkspaceStore viewWorkspace;
  final AsyncSerialQueue sceneCommitQueue;
  final RenderSceneObject? Function(RenderScene? scene) selectedObject;
  final int? Function(RenderScene scene, {int? preferred})
      resolveInitialLevelId;
  final Set<String> Function(RenderScene scene) defaultVisibleKindsForProjection;
  final Set<String> Function({
    required RenderScene scene,
    required Set<String> visibleKinds,
  }) sanitizeVisibleKinds;
  final Set<String> Function(Set<String> kinds, RenderScene scene)
      ensurePlanCoreVisibility;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final void Function() scheduleRecoveryAutosave;
  final RenderScene Function(RenderScene baseScene) mergeCustomizationsIntoScene;
  final void Function(VoidCallback fn) notifyState;

  Future<void> applySceneChange(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
  }) {
    sessionState.sceneDataRevision++;
    final sceneDataRevision = sessionState.sceneDataRevision;
    return sceneCommitQueue.run(
      () => applySceneChangeNow(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
        sceneDataRevision: sceneDataRevision,
      ),
    );
  }

  Future<void> applySceneChangeNow(
    RenderScene nextScene, {
    required String message,
    bool authoritative = false,
    int? revealElementId,
    int? selectElementId,
    required int sceneDataRevision,
  }) async {
    if (sceneDataRevision != sessionState.sceneDataRevision) return;
    if (!authoritative) {
      notifyState(() {
        uiController.editStatusMessage =
            'The engine is not connected: preview is available, but the model is read-only.';
      });
      return;
    }
    final previousScene = sessionState.scene;
    final previousSelectedId = viewportController.selectedElementId;
    final previousSelectedLevelId = viewportController.selectedLevelId;
    final previousHighlightedId = viewportController.highlightedElementId;
    final selectedBefore = selectedObject(nextScene);
    final nextSelected = previousSelectedId != null
        ? nextScene.objectByStableId(previousSelectedId)
        : null;
    final resolvedLevelId = resolveInitialLevelId(
      nextScene,
      preferred: sessionState.activeLevelId,
    );
    viewWorkspace.clearSheetCache();
    viewportController.invalidateRetainedNativeScene();
    AnnotationWorkspaceRuntime.syncWithScene(nextScene);

    final nextViewportScene = sceneForViewport(nextScene);
    final nextVisibleKinds = sessionState.usesProjectionDefaultVisibility
        ? defaultVisibleKindsForProjection(nextScene)
        : sanitizeVisibleKinds(
            visibleKinds: sessionState.visibleKinds,
            scene: nextScene,
          );
    final resolvedVisibleKinds = ensurePlanCoreVisibility(
      nextVisibleKinds,
      nextScene,
    );
    final revealedKind = revealElementId == null
        ? null
        : nextScene.objectById(revealElementId)?.kindKey;
    if (revealedKind != null) {
      resolvedVisibleKinds.add(revealedKind);
    }

    notifyState(() {
      sessionState.scene = nextScene;
      sessionState.projectHasChanges = true;
      sessionState.activeLevelId = resolvedLevelId;
      sessionState.activeSectionView = null;
      uiController.statusMessage = message;
      uiController.editStatusMessage = message;
      uiController.loadError = null;
      sessionState.visibleKinds = resolvedVisibleKinds;
    });

    final wasElementDeleted =
        (previousSelectedId != null && nextSelected == null) ||
            viewportController.selectedElementIds.isEmpty;
    if (wasElementDeleted) {
      await viewportController.selectElements(const <String>{});
      await viewportController.highlightElement(null);
    } else if (previousSelectedId != null && nextSelected == null) {
      await viewportController.selectElement(null);
      await viewportController.highlightElement(null);
    }

    final hasNativeGeometry = viewportController.hasNativeGeometry ||
        viewportController.hasRetainedNativeScene;
    final isGroundOnlyDelete = wasElementDeleted &&
        sessionState.groundPlaneDeleted &&
        nextScene.objects
                .where((o) =>
                    o.kindKey != 'site' &&
                    o.metadata['is_ground_plane'] != true)
                .length ==
            previousScene?.objects
                .where((o) =>
                    o.kindKey != 'site' &&
                    o.metadata['is_ground_plane'] != true)
                .length;
    final preserveNative = (!wasElementDeleted || isGroundOnlyDelete) &&
        sessionState.projectionMode == RenderSceneProjectionMode.topDown &&
        hasNativeGeometry;
    await viewportController.updateRenderScene(
      nextViewportScene,
      preserveNativeGeometry: preserveNative,
      syncCompatibilitySceneWithNativeGeometry: preserveNative &&
          sessionState.projectionMode == RenderSceneProjectionMode.topDown,
      visibleKinds: sessionState.visibleKinds,
    );

    if (selectElementId != null &&
        nextScene.objectById(selectElementId) != null) {
      final selectedId = selectElementId.toString();
      await viewportController.selectElements(
        <String>{selectedId},
        activeElementId: selectedId,
      );
      await viewportController.highlightElement(selectedId);
      scheduleRecoveryAutosave();
      return;
    }

    if (previousSelectedLevelId != null &&
        nextScene.levelById(previousSelectedLevelId) != null) {
      await viewportController.selectLevel(previousSelectedLevelId);
      scheduleRecoveryAutosave();
      return;
    }

    if (nextSelected != null) {
      await viewportController.selectElement(
        nextSelected.elementId?.toString(),
      );
      await viewportController.highlightElement(
        nextSelected.elementId?.toString(),
      );
    } else if (previousSelectedId != null) {
      await viewportController.selectElement(null);
      await viewportController.highlightElement(null);
    } else if (selectedBefore != null) {
      await viewportController.selectElement(
        selectedBefore.elementId?.toString(),
      );
      await viewportController.highlightElement(
        selectedBefore.elementId?.toString(),
      );
    } else {
      await viewportController.highlightElement(previousHighlightedId);
    }
    scheduleRecoveryAutosave();
  }

  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) async {
    if (result.scene == null) {
      notifyState(() {
        uiController.editStatusMessage = result.errors.isNotEmpty
            ? result.errors.join('\n')
            : 'Engine update failed.';
      });
      return;
    }
    var nextScene = result.scene!;
    final groundInResult = RenderSceneGroundHelper.findGround(nextScene);
    if (!sessionState.groundPlaneDeleted && groundInResult != null) {
      sessionState.customGroundPlane = groundInResult;
      sessionState.customGroundElevation =
          (groundInResult.metadata['elevation'] as num?)?.toDouble();
      sessionState.customGroundColor =
          groundInResult.metadata['material_color']?.toString();
    }
    nextScene = mergeCustomizationsIntoScene(nextScene);
    await applySceneChange(
      nextScene,
      message: message,
      authoritative: true,
      revealElementId: revealElementId,
      selectElementId: selectElementId,
    );
  }
}
