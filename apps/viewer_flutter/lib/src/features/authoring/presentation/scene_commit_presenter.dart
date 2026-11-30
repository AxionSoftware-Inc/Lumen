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
    var appliedIncrementalPatch = false;
    if (previousScene != null && viewportController.hasNativeGeometry) {
      final previousViewportScene = sceneForViewport(previousScene);
      final diff = _computeSceneDiff(previousViewportScene, nextViewportScene);
      if (diff != null) {
        appliedIncrementalPatch = await viewportController.patchSceneElements(
          removedIds: diff.removedIds,
          updatedObjects: diff.updatedObjects,
          nextScene: nextViewportScene,
        );
      }
    }
    if (!appliedIncrementalPatch) {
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
    }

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

  static const int _maxIncrementalPatchObjects = 64;

  static _SceneDiff? _computeSceneDiff(
    RenderScene previousScene,
    RenderScene nextScene,
  ) {
    final prevById = <int, RenderSceneObject>{};
    for (final obj in previousScene.objects) {
      final id = obj.elementId;
      if (id == null) return null;
      prevById[id] = obj;
    }
    final nextById = <int, RenderSceneObject>{};
    for (final obj in nextScene.objects) {
      final id = obj.elementId;
      if (id == null) return null;
      nextById[id] = obj;
    }
    final removedIds = <int>{};
    for (final id in prevById.keys) {
      if (!nextById.containsKey(id)) {
        removedIds.add(id);
        if (removedIds.length > _maxIncrementalPatchObjects) return null;
      }
    }
    final updatedObjects = <RenderSceneObject>[];
    for (final entry in nextById.entries) {
      final prev = prevById[entry.key];
      if (prev == null || !_sameRenderSceneObject(prev, entry.value)) {
        updatedObjects.add(entry.value);
        if (removedIds.length + updatedObjects.length >
            _maxIncrementalPatchObjects) {
          return null;
        }
      }
    }
    return _SceneDiff(
      removedIds: removedIds,
      updatedObjects: updatedObjects,
    );
  }

  static bool _sameRenderSceneObject(
    RenderSceneObject a,
    RenderSceneObject b,
  ) {
    if (identical(a, b)) return true;
    if (a.revision != b.revision ||
        a.kind != b.kind ||
        a.levelId != b.levelId ||
        a.selectable != b.selectable ||
        a.visibleByDefault != b.visibleByDefault ||
        a.materialCategory != b.materialCategory) {
      return false;
    }
    final ab = a.bounds;
    final bb = b.bounds;
    if (ab.min.x != bb.min.x ||
        ab.min.y != bb.min.y ||
        ab.min.z != bb.min.z ||
        ab.max.x != bb.max.x ||
        ab.max.y != bb.max.y ||
        ab.max.z != bb.max.z) {
      return false;
    }
    if (a.mesh.positions.length != b.mesh.positions.length ||
        a.mesh.indices.length != b.mesh.indices.length ||
        a.metadata.length != b.metadata.length) {
      return false;
    }
    for (final entry in a.metadata.entries) {
      if (!b.metadata.containsKey(entry.key) ||
          b.metadata[entry.key] != entry.value) {
        return false;
      }
    }
    for (var i = 0; i < a.mesh.positions.length; i++) {
      final ap = a.mesh.positions[i];
      final bp = b.mesh.positions[i];
      if (ap.x != bp.x || ap.y != bp.y || ap.z != bp.z) {
        return false;
      }
    }
    return true;
  }
}

class _SceneDiff {
  const _SceneDiff({
    required this.removedIds,
    required this.updatedObjects,
  });

  final Set<int> removedIds;
  final List<RenderSceneObject> updatedObjects;
}
