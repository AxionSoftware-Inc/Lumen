import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/infrastructure/telemetry/app_telemetry.dart';
import '../../../elements/application/bim_element_registry.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/presentation/clipboard/bim_clipboard_service.dart';
import '../../../authoring/presentation/clipboard/paste_to_levels_dialog.dart';
import '../../application/navigation/view_navigation_coordinator.dart';
import '../../application/navigation/view_navigation_policy.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../../domain/view/view_configuration.dart';
import '../selection/select_by_category_dialog.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import '../viewport/render_scene_viewport_widget.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';

/// Coordinates camera fitting, projection/display style changes, section box,
/// clipboard copy/paste across levels, and category selection.
class ViewCommandsController {
  const ViewCommandsController({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  RenderSceneViewportController get viewportController =>
      runtime.viewportController;
  AuthoringCommandService get authoringCommands => bundle.authoringCommands;
  ViewWorkspaceStore get viewWorkspace => runtime.viewWorkspace;
  ViewNavigationCoordinator get viewNavigation => runtime.viewNavigation;
  BimClipboardService get clipboard => runtime.clipboard;
  SceneViewService get sceneViews => runtime.sceneViews;
  BuildContext Function() get getContext => runtime.getContext;
  bool Function() get isMounted => runtime.isMounted;
  ViewerEngineSession? getEngineRepository() => runtime.engineRepository;
  bool isEngineBacked() => runtime.engineBackedMode;
  bool isWorkspaceBusy() => runtime.workspaceBusy;
  String? getActiveViewTabId() => runtime.viewWorkspace.activeTabId;
  Future<void> runViewNavigation(Future<void> Function() operation) =>
      runtime.runViewNavigation(operation);
  OpenedViewTab? openedViewTabById(String id) =>
      runtime.viewWorkspace.tabById(id);
  RenderScene sceneForViewport(RenderScene scene) =>
      bundle.viewStateCoordinator.policy.sceneForViewport(scene);
  Set<String> defaultVisibleKindsForProjection(RenderScene scene) =>
      bundle.viewStateCoordinator.defaultVisibleKindsForProjection(scene);
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  }) =>
      bundle.viewStateCoordinator.policy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      );
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      bundle.viewStateCoordinator.policy.ensurePlanCoreVisibility(kinds, scene);
  RenderSceneDisplayStyle defaultDisplayStyleForProjection() =>
      bundle.viewStateCoordinator.policy.defaultDisplayStyle;
  void updateViewPresentation(
    String viewId, {
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
    RenderSceneDisplayStyle? displayStyle,
  }) =>
      bundle.projectViewsCoordinator.updateViewPresentation(
        viewId,
        orbitProjectionStyle: orbitProjectionStyle,
        displayStyle: displayStyle,
      );
  Future<void> applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool preserveViewport = false,
    bool nativeGeometryAlreadyLoaded = false,
    int? expectedSceneDataRevision,
  }) =>
      bundle.projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      bundle.authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;

  void ensureNavigationScene(
    RenderSceneLoadResult result, {
    required String label,
  }) {
    if (result.scene != null) return;
    final detail = result.errors.isEmpty
        ? 'The engine returned an empty RenderScene.'
        : result.errors.join('\n');
    throw StateError('$label failed: $detail');
  }

  Future<void> fitCamera() async {
    final requestedMode = sessionState.projectionMode;
    notifyState(() {
      uiController.statusMessage = requestedMode.fitLabel;
    });

    await viewportController.fitCamera();
    if (!isMounted() || sessionState.projectionMode != requestedMode) return;
    notifyState(() {
      uiController.statusMessage = requestedMode.statusLabel;
    });
  }

  Future<void> setProjectionMode(RenderSceneProjectionMode mode) {
    if (!isMounted() || isWorkspaceBusy()) return Future<void>.value();
    return runViewNavigation(() => setProjectionModeNow(mode));
  }

  Future<void> setViewCubeView(ViewportViewCubeView view) {
    final activeTab =
        getActiveViewTabId() == null ? null : openedViewTabById(getActiveViewTabId()!);
    if (!isMounted() ||
        isWorkspaceBusy() ||
        activeTab?.kind != OpenedViewKind.threeD) {
      return Future<void>.value();
    }
    // ViewCube navigation changes only the camera. It must not use the
    // workspace busy overlay used by scene/projection loads; the scene is
    // already resident in the native renderer.
    return viewNavigation.runLatest((isCurrent) async {
      notifyState(() {
        sessionState.activeSectionView = null;
        sessionState.projectionMode = RenderSceneProjectionMode.isometric;
        uiController.statusMessage = '3D ${view.label} view';
      });
      if (viewportController.projectionMode !=
          RenderSceneProjectionMode.isometric) {
        await viewportController.setProjectionMode(
          RenderSceneProjectionMode.isometric,
        );
      }
      final currentCamera = viewportController.camera;
      final isDirectOrbit = view.label == 'Orbit';
      final frameCount = isDirectOrbit ? 1 : 16;
      final yawDelta = _shortestOrbitAngleDelta(
        currentCamera.yawRadians,
        view.yawRadians,
      );
      for (var frame = 1; frame <= frameCount; frame++) {
        if (!isMounted() || !isCurrent()) return;
        final progress = isDirectOrbit
            ? 1.0
            : Curves.easeInOutCubic.transform(frame / frameCount);
        viewportController.previewOrbitOrientation(
          yawRadians: currentCamera.yawRadians + yawDelta * progress,
          pitchRadians: currentCamera.pitchRadians +
              (view.pitchRadians - currentCamera.pitchRadians) * progress,
        );
        if (frame < frameCount) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      }
      if (!isMounted() || !isCurrent()) return;
      // One authoritative final write makes face taps deterministic even if
      // the last frame callback was coalesced behind a renderer transaction.
      await viewportController.setOrbitOrientation(
        yawRadians: view.yawRadians,
        pitchRadians: view.pitchRadians,
      );
    });
  }

  void previewViewCubeOrbit(ViewportViewCubeView view) {
    final activeTab =
        getActiveViewTabId() == null ? null : openedViewTabById(getActiveViewTabId()!);
    if (!isMounted() ||
        isWorkspaceBusy() ||
        activeTab?.kind != OpenedViewKind.threeD) {
      return;
    }
    if (sessionState.projectionMode != RenderSceneProjectionMode.isometric) {
      notifyState(() {
        sessionState.activeSectionView = null;
        sessionState.projectionMode = RenderSceneProjectionMode.isometric;
        uiController.statusMessage = '3D orbit';
      });
      unawaited(
        viewportController.setProjectionMode(
          RenderSceneProjectionMode.isometric,
        ),
      );
    }
    viewportController.previewOrbitOrientation(
      yawRadians: view.yawRadians,
      pitchRadians: view.pitchRadians,
    );
  }

  Future<void> setProjectionModeNow(RenderSceneProjectionMode mode) async {
    final wasGeneratedSection = sessionState.activeSectionView != null;
    final previousProjectionMode = sessionState.projectionMode;
    if (wasGeneratedSection) {
      await viewportController.setSectionView(null);
    }
    final scene = sessionState.scene;
    final navigationScope = ViewNavigationPolicy.scopeFor(
      mode: mode,
      objectCount: scene?.objectCount ?? 0,
      generatedSection: wasGeneratedSection,
    );
    // A 3D-kind tab (default 3D or a user camera) already owns the isometric
    // projection. Re-resolving the "standard" tab here would silently swap a
    // camera tab back to the default 3D View.
    final activeViewTab = viewWorkspace.activeTab;
    final keepActiveThreeDTab = mode == RenderSceneProjectionMode.isometric &&
        activeViewTab != null &&
        activeViewTab.kind == OpenedViewKind.threeD;
    final standardTab =
        keepActiveThreeDTab ? null : standardViewTabForProjection(mode);
    final standardTabId = standardTab?.id;
    final shouldActivateStandardTab =
        standardTabId != null && standardTabId != getActiveViewTabId();
    if (sessionState.projectionMode == mode && !wasGeneratedSection) {
      if (shouldActivateStandardTab) {
        notifyState(() {
          if (viewWorkspace.tabById(standardTabId) == null) {
            viewWorkspace.addTab(standardTab!);
          }
          viewWorkspace.setActiveTab(standardTabId);
        });
      }
      // A nearby-level plan snapshot can still be active even though the
      // selected tab is already 3D/elevation. Re-fetch the intended scope so
      // the roof is not lost when the user returns to the same view tab.
      if (viewportController.hasNativeGeometry) {
        if (!sessionState.hasDeferredProjectDetails || !navigationScope.refreshSceneScope) {
          if (mode != RenderSceneProjectionMode.topDown &&
              !sessionState.visibleKinds.contains('roof')) {
            sessionState.visibleKinds = {
              ...sessionState.visibleKinds,
              ...BimElementRegistry.standard.architecturalKinds,
            };
          }
          if (isEngineBacked() &&
              getEngineRepository() != null &&
              mode != RenderSceneProjectionMode.topDown) {
            sceneViews.setFullSceneRenderScopePreference(true);
          }
          await viewportController.restoreNativeBimCachePresentation();
          await viewportController.setVisibleKinds(sessionState.visibleKinds);
          await viewportController.setProjectionMode(mode);
          await viewportController.setDisplayStyle(sessionState.displayStyle);
          await viewportController.fitCamera();
          return;
        }
      }
      final repository = getEngineRepository();
      if (isEngineBacked() &&
          repository != null &&
          scene != null &&
          navigationScope.refreshSceneScope) {
        final result = await sceneViews.setFullSceneRenderScope(
          navigationScope.useFullScene,
        );
        if (navigationScope.useFullScene) {
          sessionState.interiorDetailsLoaded = true;
        }
        await applyLoadResult(
          result,
          sourceLabel: navigationScope.sourceLabel,
        );
        ensureNavigationScene(result, label: navigationScope.sourceLabel);
      } else {
        // Project Browser can be used after a renderer reload. Reassert the
        // controller state even when the Flutter state already has this mode.
        await viewportController.setProjectionMode(mode);
      }
      return;
    }

    notifyState(() {
      // A normal plan, elevation, or 3D navigation intentionally leaves the
      // generated section snapshot and reloads the authoritative model view.
      sessionState.activeSectionView = null;
      sessionState.projectionMode = mode;
      if (shouldActivateStandardTab) {
        if (viewWorkspace.tabById(standardTabId) == null) {
          viewWorkspace.addTab(standardTab!);
        }
        viewWorkspace.setActiveTab(standardTabId);
      }
      uiController.statusMessage = mode.statusLabel;
      AppTelemetry.track(
        'view_changed',
        properties: <String, Object?>{'view': mode.name},
      );
      if (mode != RenderSceneProjectionMode.topDown) {
        // Transitioning back to 3D / Elevation: restore full architectural
        // visibility so that roofs and 3D elements are immediately shown.
        if (sessionState.usesProjectionDefaultVisibility || !sessionState.visibleKinds.contains('roof')) {
          sessionState.visibleKinds = {
            ...sessionState.visibleKinds,
            ...BimElementRegistry.standard.architecturalKinds,
          };
          sessionState.usesProjectionDefaultVisibility = true;
        }
      }
      if (scene != null && sessionState.usesProjectionDefaultVisibility) {
        sessionState.visibleKinds = defaultVisibleKindsForProjection(scene);
        if (mode != RenderSceneProjectionMode.topDown &&
            !sessionState.visibleKinds.contains('roof')) {
          sessionState.visibleKinds = {
            ...sessionState.visibleKinds,
            ...BimElementRegistry.standard.architecturalKinds,
          };
        }
      } else if (scene != null) {
        sessionState.visibleKinds = sanitizeVisibleKinds(
          visibleKinds: sessionState.visibleKinds,
          scene: sceneForViewport(scene),
        );
      }
      if (scene != null) {
        sessionState.visibleKinds = ensurePlanCoreVisibility(sessionState.visibleKinds, scene);
      }
      if (sessionState.usesProjectionDefaultDisplayStyle) {
        sessionState.displayStyle = defaultDisplayStyleForProjection();
      }
    });

    final repository = getEngineRepository();
    if (viewportController.backend == RenderSceneViewportBackend.native &&
        viewportController.hasNativeGeometry) {
      if (viewportController.projectionMode != mode) {
        await viewportController.setProjectionMode(mode);
        if (mode == RenderSceneProjectionMode.topDown) {
          if (sessionState.activeLevelId != null) {
            await viewportController.setActiveLevelId(sessionState.activeLevelId);
          }
        } else {
          await viewportController.setActiveLevelId(null);
        }
      }
      if (scene != null) {
        await viewportController.setVisibleKinds(sessionState.visibleKinds);
      }
      if (mode != RenderSceneProjectionMode.topDown) {
        await viewportController.restoreNativeBimCachePresentation();
        final isLargeScene = (scene?.objectCount ?? 0) >= 1500 ||
            ((scene?.indexCount ?? 0) ~/ 3) >= 250000;
        if (isEngineBacked() &&
            repository != null &&
            !sessionState.stagedProjectLoading &&
            !isLargeScene) {
          unawaited(() async {
            try {
              final fullResult = await sceneViews.setFullSceneRenderScope(true);
              if (isMounted() && sessionState.projectionMode.is3D) {
                sessionState.interiorDetailsLoaded = true;
                await applyLoadResult(
                  fullResult,
                  sourceLabel: 'Full 3D scene',
                  preserveViewport: true,
                  nativeGeometryAlreadyLoaded: !sessionState.projectHasChanges,
                );
              }
            } catch (_) {}
          }());
        }
      }
      if (isEngineBacked() && repository != null) {
        sceneViews.setFullSceneRenderScopePreference(
          mode != RenderSceneProjectionMode.topDown,
        );
      }
      if (scene != null) {
        await viewportController.setVisibleKinds(sessionState.visibleKinds);
      }
      await viewportController.setDisplayStyle(sessionState.displayStyle);
      await viewportController.fitCamera();
      return;
    }
    if (viewportController.hasRetainedNativeScene &&
        mode == RenderSceneProjectionMode.isometric) {
      // The full JSON scene is already resident in Filament from the last
      // 3D view. Restore its semantic overlay and switch projection without
      // asking the engine or rebuilding thousands of renderables.
      if (!sessionState.visibleKinds.contains('roof')) {
        sessionState.visibleKinds = {
          ...sessionState.visibleKinds,
          ...BimElementRegistry.standard.architecturalKinds,
        };
      }
      await viewportController.setProjectionMode(mode);
      await viewportController.restoreRetainedNativeScenePresentation();
      await viewportController.setVisibleKinds(sessionState.visibleKinds);
      await viewportController.setDisplayStyle(sessionState.displayStyle);
      await viewportController.fitCamera();
      return;
    }
    if (isEngineBacked() && repository != null) {
      final scope = ViewNavigationPolicy.scopeFor(
        mode: mode,
        objectCount: scene?.objectCount ?? 0,
        generatedSection: wasGeneratedSection,
      );
      if (!scope.refreshSceneScope) {
        if (scene != null && !viewportController.hasRetainedNativeScene) {
          final retainNativeScene = viewportController.hasRetainableNativeScene;
          if (mode == RenderSceneProjectionMode.topDown && retainNativeScene) {
            // 2D ga o'tganda native geometriya/kesh saqlanadi, lekin controller'dagi
            // sahna 2D qavat filtriga mos yangilanadi.
            await viewportController.updateRenderScene(
              sceneForViewport(scene),
              preserveNativeGeometry: true,
              syncCompatibilitySceneWithNativeGeometry: true,
              visibleKinds: sessionState.visibleKinds,
              payloadProjectionMode: mode,
            );
            await viewportController.setProjectionMode(mode);
            if (sessionState.activeLevelId != null) {
              await viewportController.setActiveLevelId(sessionState.activeLevelId);
            }
            await viewportController.setVisibleKinds(sessionState.visibleKinds);
          } else {
            await viewportController.updateRenderScene(
              sceneForViewport(scene),
              preserveNativeGeometry: retainNativeScene,
              syncCompatibilitySceneWithNativeGeometry: false,
              visibleKinds: sessionState.visibleKinds,
              payloadProjectionMode: mode,
            );
          }
        } else {
          await viewportController.setVisibleKinds(sessionState.visibleKinds);
        }
        sceneViews.setFullSceneRenderScopePreference(scope.useFullScene);
        await viewportController.setProjectionMode(mode);
        await viewportController.setDisplayStyle(sessionState.displayStyle);
        await viewportController.fitCamera();
        return;
      }
      final isLargeSceneForCache = (scene?.objectCount ?? 0) >= 1500 ||
          ((scene?.indexCount ?? 0) ~/ 3) >= 250000;
      if (mode != RenderSceneProjectionMode.topDown &&
          viewportController.backend == RenderSceneViewportBackend.native &&
          !viewportController.hasNativeGeometry &&
          (sessionState.stagedProjectLoading || isLargeSceneForCache)) {
        final cachePath = await bundle.stagedLoadingCoordinator
            .compileNativeBimCacheIfSupported(repository);
        if (cachePath != null && isMounted()) {
          final bridgeReady = await viewportController.waitForNativeBridge();
          if (bridgeReady && isMounted()) {
            final payload = await viewportController.prepareNativeBimCache(
              sourceIfcPath: 'session:${repository.hashCode}',
              cachePath: cachePath,
            );
            if (payload != null && isMounted()) {
              sceneViews.setFullSceneRenderScopePreference(scope.useFullScene);
              await viewportController.setProjectionMode(mode);
              await viewportController.setActiveLevelId(null);
              await viewportController.restoreNativeBimCachePresentation();
              if (scene != null) {
                await viewportController.setVisibleKinds(
                  sessionState.visibleKinds,
                );
              }
              await viewportController.setDisplayStyle(
                sessionState.displayStyle,
              );
              await viewportController.fitCamera();
              return;
            }
          }
        }
      }
      final result = await sceneViews.setFullSceneRenderScope(
        scope.useFullScene,
      );
      await applyLoadResult(
        result,
        sourceLabel: scope.sourceLabel,
      );
      ensureNavigationScene(result, label: scope.sourceLabel);
      return;
    }

    if (scene != null) {
      await viewportController.updateRenderScene(sceneForViewport(scene));
      await viewportController.setVisibleKinds(sessionState.visibleKinds);
    }
    await viewportController.setProjectionMode(mode);
    await viewportController.setDisplayStyle(sessionState.displayStyle);
    await viewportController.fitCamera();
  }

  OpenedViewTab? standardViewTabForProjection(
    RenderSceneProjectionMode mode,
  ) {
    switch (mode) {
      case RenderSceneProjectionMode.topDown:
        final levelId = sessionState.activeLevelId;
        if (levelId == null) return null;
        final level = sessionState.scene?.levelById(levelId);
        return OpenedViewTab(
          id: ViewWorkspaceStore.floorPlanId(levelId),
          label: '${level?.name ?? 'Level $levelId'} plan',
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
          levelId: levelId,
        );
      case RenderSceneProjectionMode.isometric:
        return OpenedViewTab(
          id: ViewWorkspaceStore.threeDViewId,
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
        );
      case RenderSceneProjectionMode.northElevation:
      case RenderSceneProjectionMode.southElevation:
      case RenderSceneProjectionMode.eastElevation:
      case RenderSceneProjectionMode.westElevation:
        return OpenedViewTab(
          id: 'elevation-${mode.name}',
          label: mode.shortLabel,
          kind: OpenedViewKind.elevation,
          projectionMode: mode,
        );
    }
  }

  Future<void> activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) async {
    if (result.scene == null) {
      notifyState(() {
        sessionState.activeSectionView = null;
      });
      await applyLoadResult(result, sourceLabel: section.name);
      ensureNavigationScene(result, label: section.name);
      return;
    }

    // A section keeps the authoritative full scene and selects its planar
    // descriptor from the authored line. Set that projection first, then
    // apply the scene once; normal elevation navigation would reload and
    // overwrite this cut view.
    final sectionProjection = projectionModeForSection(section);
    notifyState(() {
      sessionState.activeSectionView = section;
      sessionState.projectionMode = sectionProjection;
      uiController.statusMessage = 'Opening ${section.name} cut...';
      if (sessionState.usesProjectionDefaultDisplayStyle) {
        sessionState.displayStyle = defaultDisplayStyleForProjection();
      }
    });
    await applyLoadResult(result, sourceLabel: '${section.name} cut');
    await viewportController.setSectionView(section);
  }

  Future<void> setOrbitProjectionStyle(
    RenderSceneOrbitProjectionStyle style,
  ) async {
    if (sessionState.orbitProjectionStyle == style) {
      return;
    }

    final viewId = getActiveViewTabId();
    notifyState(() {
      sessionState.orbitProjectionStyle = style;
      uiController.statusMessage = style == RenderSceneOrbitProjectionStyle.perspective
          ? '3D perspective view'
          : '3D orthographic view';
    });

    await viewportController.setOrbitProjectionStyle(style);
    if (viewId != null) {
      updateViewPresentation(viewId, orbitProjectionStyle: style);
    }
    await viewportController.fitCamera();
  }

  Future<void> setDisplayStyle(RenderSceneDisplayStyle style) async {
    if (sessionState.displayStyle == style) {
      return;
    }

    final viewId = getActiveViewTabId();
    notifyState(() {
      sessionState.displayStyle = style;
      sessionState.usesProjectionDefaultDisplayStyle = false;
      uiController.statusMessage = switch (style) {
        RenderSceneDisplayStyle.shaded => 'Shaded display',
        RenderSceneDisplayStyle.solid => 'Solid display',
        RenderSceneDisplayStyle.wireframe => 'Wireframe display',
      };
    });

    await viewportController.setDisplayStyle(style);
    if (viewId != null) {
      updateViewPresentation(viewId, displayStyle: style);
    }
  }

  Future<void> showSectionBoxDialog() async {
    final bounds = viewportController.sceneBounds;
    if (!bounds.isFinite || sessionState.projectionMode.is3D == false) return;
    // Keep the box visibly outside the model, like Revit's Section Box, while
    // padding each axis independently so a tall building does not make the
    // whole cube unnecessarily huge in orbit.
    const marginX = 5.0;
    const marginY = 5.0;
    const marginZ = 5.0;
    final next = viewportController.hasSectionBox
        ? null
        : RenderSceneBounds(
            min: RenderScenePoint(
              x: bounds.min.x - marginX,
              y: bounds.min.y - marginY,
              z: bounds.min.z - marginZ,
            ),
            max: RenderScenePoint(
              x: bounds.max.x + marginX,
              y: bounds.max.y + marginY,
              z: bounds.max.z + marginZ,
            ),
          );
    await viewportController.setSectionBox(next);
    if (isMounted()) {
      notifyState(() => uiController.statusMessage = next == null
          ? '3D Section Box cleared'
          : '3D Section Box active — drag viewport handles');
    }
  }

  Future<void> copySelectedElements() async {
    final scene = sessionState.scene;
    if (scene == null) return;
    final selectedIds = viewportController.selectedElementIds
        .map((id) => int.tryParse(id))
        .whereType<int>()
        .toList();
    if (selectedIds.isEmpty) return;

    clipboard.copySelection(
      elementIds: selectedIds,
      scene: scene,
      activeLevelId: sessionState.activeLevelId,
    );

    if (isMounted()) {
      ScaffoldMessenger.of(getContext()).showSnackBar(
        SnackBar(
          content: Text('Nusxalandi: ${clipboard.data?.summaryUz}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> pasteToSelectedLevels() async {
    final scene = sessionState.scene;
    final clipData = clipboard.data;
    if (scene == null || clipData == null || !clipData.hasData || scene.levels.isEmpty) {
      return;
    }

    final targetLevels = await PasteToLevelsDialog.show(
      context: getContext(),
      clipboardData: clipData,
      levels: scene.levels,
      units: sessionState.units,
    );

    if (targetLevels == null || targetLevels.isEmpty) return;

    notifyState(() => uiController.isBusy = true);
    try {
      final RenderSceneLoadResult result;
      if (clipData.isEntireLevel && clipData.sourceLevelId != null) {
        result = await authoringCommands.copyLevelElements(
          sourceLevelId: clipData.sourceLevelId!,
          targetLevelIds: targetLevels,
        );
      } else {
        result = await authoringCommands.copyElementsToLevels(
          elementIds: clipData.elementIds,
          targetLevelIds: targetLevels,
        );
      }

      await applyEngineSceneResult(
        result,
        message: '${targetLevels.length} ta qavatga muvaffaqiyatli nusxalandi.',
      );

      if (isMounted()) {
        ScaffoldMessenger.of(getContext()).showSnackBar(
          SnackBar(
            content: Text(
              '${targetLevels.length} ta qavatga nusxalash yakunlandi.',
            ),
            backgroundColor: Colors.green.shade800,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Qavatlarga nusxalashda xatolik yuz berdi.';
      });
    } finally {
      if (isMounted()) notifyState(() => uiController.isBusy = false);
    }
  }

  Future<void> showSelectByCategoryDialog() async {
    final scene = sessionState.scene;
    if (scene == null) return;

    final selectedIds = await SelectByCategoryDialog.show(
      context: getContext(),
      scene: scene,
      activeLevelId: sessionState.activeLevelId,
      currentSelectedIds: viewportController.selectedElementIds,
    );

    if (selectedIds != null) {
      await viewportController.selectElements(selectedIds);
      if (isMounted()) {
        ScaffoldMessenger.of(getContext()).showSnackBar(
          SnackBar(
            content: Text('${selectedIds.length} ta element belgilandi.'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> selectElementsByKind(String kind) async {
    final scene = sessionState.scene;
    if (scene == null) return;
    final matching = <String>{};
    for (final obj in scene.objects) {
      if (obj.selectable &&
          obj.elementId != null &&
          obj.kind.toLowerCase() == kind.toLowerCase()) {
        if (sessionState.activeLevelId != null || obj.levelId == sessionState.activeLevelId) {
          matching.add(obj.elementId.toString());
        }
      }
    }
    if (matching.isEmpty) {
      for (final obj in scene.objects) {
        if (obj.selectable &&
            obj.elementId != null &&
            obj.kind.toLowerCase() == kind.toLowerCase()) {
          matching.add(obj.elementId.toString());
        }
      }
    }
    if (matching.isNotEmpty) {
      await viewportController.selectElements(matching);
      if (isMounted()) {
        ScaffoldMessenger.of(getContext()).showSnackBar(
          SnackBar(
            content: Text('${matching.length} ta $kind belgilandi.'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

}

double _shortestOrbitAngleDelta(double from, double to) {
  var delta = (to - from) % (math.pi * 2.0);
  if (delta > math.pi) delta -= math.pi * 2.0;
  if (delta <= -math.pi) delta += math.pi * 2.0;
  return delta;
}
