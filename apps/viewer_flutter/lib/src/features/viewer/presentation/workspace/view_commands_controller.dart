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

/// Coordinates camera fitting, projection/display style changes, section box,
/// clipboard copy/paste across levels, and category selection.
class ViewCommandsController {
  ViewCommandsController({
    required this.uiController,
    required this.viewportController,
    required this.authoringCommands,
    required this.viewWorkspace,
    required this.viewNavigation,
    required this.clipboard,
    required this.sceneViews,
    required this.getContext,
    required this.isMounted,
    required this.getUnits,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.isWorkspaceBusy,
    required this.hasDeferredProjectDetails,
    required this.isInteriorDetailsLoaded,
    required this.setInteriorDetailsLoadedState,
    required this.getScene,
    required this.getVisibleKinds,
    required this.setVisibleKindsState,
    required this.getActiveLevelId,
    required this.getActiveSectionView,
    required this.setActiveSectionViewState,
    required this.getProjectionMode,
    required this.setProjectionModeState,
    required this.getOrbitProjectionStyle,
    required this.setOrbitProjectionStyleState,
    required this.getDisplayStyle,
    required this.setDisplayStyleState,
    required this.getActiveViewTabId,
    required this.runViewNavigation,
    required this.openedViewTabById,
    required this.sceneForViewport,
    required this.usesProjectionDefaultVisibility,
    required this.setUsesProjectionDefaultVisibility,
    required this.defaultVisibleKindsForProjection,
    required this.sanitizeVisibleKinds,
    required this.ensurePlanCoreVisibility,
    required this.usesProjectionDefaultDisplayStyle,
    required this.setUsesProjectionDefaultDisplayStyleState,
    required this.defaultDisplayStyleForProjection,
    required this.updateViewPresentation,
    required this.applyLoadResult,
    required this.applyEngineSceneResult,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final RenderSceneViewportController viewportController;
  final AuthoringCommandService authoringCommands;
  final ViewWorkspaceStore viewWorkspace;
  final ViewNavigationCoordinator viewNavigation;
  final BimClipboardService clipboard;
  final SceneViewService sceneViews;
  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final ProjectUnitSettings Function() getUnits;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() isWorkspaceBusy;
  final bool Function() hasDeferredProjectDetails;
  final bool Function() isInteriorDetailsLoaded;
  final void Function(bool value) setInteriorDetailsLoadedState;
  final RenderScene? Function() getScene;
  final Set<String> Function() getVisibleKinds;
  final void Function(Set<String> kinds) setVisibleKindsState;
  final int? Function() getActiveLevelId;
  final RenderSceneSection? Function() getActiveSectionView;
  final void Function(RenderSceneSection? section) setActiveSectionViewState;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final void Function(RenderSceneProjectionMode mode) setProjectionModeState;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final void Function(RenderSceneOrbitProjectionStyle style) setOrbitProjectionStyleState;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyleState;
  final String? Function() getActiveViewTabId;
  final Future<void> Function(Future<void> Function() operation) runViewNavigation;
  final OpenedViewTab? Function(String id) openedViewTabById;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final bool Function() usesProjectionDefaultVisibility;
  final void Function(bool value) setUsesProjectionDefaultVisibility;
  final Set<String> Function(RenderScene scene) defaultVisibleKindsForProjection;
  final Set<String> Function({required RenderScene scene, required Set<String> visibleKinds}) sanitizeVisibleKinds;
  final Set<String> Function(Set<String> kinds, RenderScene scene) ensurePlanCoreVisibility;
  final bool Function() usesProjectionDefaultDisplayStyle;
  final void Function(bool value) setUsesProjectionDefaultDisplayStyleState;
  final RenderSceneDisplayStyle Function() defaultDisplayStyleForProjection;
  final void Function(String viewId, {RenderSceneOrbitProjectionStyle? orbitProjectionStyle, RenderSceneDisplayStyle? displayStyle}) updateViewPresentation;
  final Future<void> Function(RenderSceneLoadResult result, {required String sourceLabel, bool resetProjectChanges, bool preserveViewport, bool nativeGeometryAlreadyLoaded}) applyLoadResult;
  final Future<void> Function(RenderSceneLoadResult result, {required String message}) applyEngineSceneResult;
  final void Function(VoidCallback fn) notifyState;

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
    final requestedMode = getProjectionMode();
    notifyState(() {
      uiController.statusMessage = requestedMode.fitLabel;
    });

    await viewportController.fitCamera();
    if (!isMounted() || getProjectionMode() != requestedMode) return;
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
        setActiveSectionViewState(null);
        setProjectionModeState(RenderSceneProjectionMode.isometric);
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
    if (getProjectionMode() != RenderSceneProjectionMode.isometric) {
      notifyState(() {
        setActiveSectionViewState(null);
        setProjectionModeState(RenderSceneProjectionMode.isometric);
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
    final wasGeneratedSection = getActiveSectionView() != null;
    final previousProjectionMode = getProjectionMode();
    if (wasGeneratedSection) {
      await viewportController.setSectionView(null);
    }
    final scene = getScene();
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
    if (getProjectionMode() == mode && !wasGeneratedSection) {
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
        if (!hasDeferredProjectDetails() || !navigationScope.refreshSceneScope) {
          if (mode != RenderSceneProjectionMode.topDown &&
              !getVisibleKinds().contains('roof')) {
            setVisibleKindsState({
              ...getVisibleKinds(),
              ...BimElementRegistry.standard.architecturalKinds,
            });
          }
          await viewportController.restoreNativeBimCachePresentation();
          await viewportController.setVisibleKinds(getVisibleKinds());
          await viewportController.setProjectionMode(mode);
          await viewportController.setDisplayStyle(getDisplayStyle());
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
          setInteriorDetailsLoadedState(true);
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
      setActiveSectionViewState(null);
      setProjectionModeState(mode);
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
        if (usesProjectionDefaultVisibility() || !getVisibleKinds().contains('roof')) {
          setVisibleKindsState({
            ...getVisibleKinds(),
            ...BimElementRegistry.standard.architecturalKinds,
          });
          setUsesProjectionDefaultVisibility(true);
        }
      }
      if (scene != null && usesProjectionDefaultVisibility()) {
        setVisibleKindsState(defaultVisibleKindsForProjection(scene));
        if (mode != RenderSceneProjectionMode.topDown &&
            !getVisibleKinds().contains('roof')) {
          setVisibleKindsState({
            ...getVisibleKinds(),
            ...BimElementRegistry.standard.architecturalKinds,
          });
        }
      } else if (scene != null) {
        setVisibleKindsState(sanitizeVisibleKinds(
          visibleKinds: getVisibleKinds(),
          scene: sceneForViewport(scene),
        ));
      }
      if (scene != null) {
        setVisibleKindsState(ensurePlanCoreVisibility(getVisibleKinds(), scene));
      }
      if (usesProjectionDefaultDisplayStyle()) {
        setDisplayStyleState(defaultDisplayStyleForProjection());
      }
    });

    final repository = getEngineRepository();
    if (viewportController.backend == RenderSceneViewportBackend.native &&
        viewportController.hasNativeGeometry) {
      if (viewportController.projectionMode != mode) {
        await viewportController.setProjectionMode(mode);
        if (getActiveLevelId() != null) {
          await viewportController.setActiveLevelId(getActiveLevelId());
        }
      }
      if (mode != RenderSceneProjectionMode.topDown) {
        await viewportController.restoreNativeBimCachePresentation();
        if (isEngineBacked() && repository != null) {
          unawaited(() async {
            try {
              final fullResult = await sceneViews.setFullSceneRenderScope(true);
              if (isMounted() && getProjectionMode().is3D) {
                setInteriorDetailsLoadedState(true);
                await applyLoadResult(
                  fullResult,
                  sourceLabel: 'Full 3D scene',
                  preserveViewport: true,
                  nativeGeometryAlreadyLoaded: true,
                );
              }
            } catch (_) {}
          }());
        }
      }
      if (scene != null) {
        await viewportController.setVisibleKinds(getVisibleKinds());
      }
      await viewportController.setDisplayStyle(getDisplayStyle());
      await viewportController.fitCamera();
      return;
    }
    if (viewportController.hasRetainedNativeScene &&
        mode == RenderSceneProjectionMode.isometric) {
      // The full JSON scene is already resident in Filament from the last
      // 3D view. Restore its semantic overlay and switch projection without
      // asking the engine or rebuilding thousands of renderables.
      if (!getVisibleKinds().contains('roof')) {
        setVisibleKindsState({
          ...getVisibleKinds(),
          ...BimElementRegistry.standard.architecturalKinds,
        });
      }
      await viewportController.setProjectionMode(mode);
      await viewportController.restoreRetainedNativeScenePresentation();
      await viewportController.setVisibleKinds(getVisibleKinds());
      await viewportController.setDisplayStyle(getDisplayStyle());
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
              visibleKinds: getVisibleKinds(),
              payloadProjectionMode: mode,
            );
            await viewportController.setProjectionMode(mode);
            if (getActiveLevelId() != null) {
              await viewportController.setActiveLevelId(getActiveLevelId());
            }
            await viewportController.setVisibleKinds(getVisibleKinds());
          } else {
            await viewportController.updateRenderScene(
              sceneForViewport(scene),
              preserveNativeGeometry: retainNativeScene,
              syncCompatibilitySceneWithNativeGeometry: false,
              visibleKinds: getVisibleKinds(),
              payloadProjectionMode: mode,
            );
          }
        } else {
          await viewportController.setVisibleKinds(getVisibleKinds());
        }
        await viewportController.setProjectionMode(mode);
        await viewportController.setDisplayStyle(getDisplayStyle());
        await viewportController.fitCamera();
        return;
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
      await viewportController.setVisibleKinds(getVisibleKinds());
    }
    await viewportController.setProjectionMode(mode);
    await viewportController.setDisplayStyle(getDisplayStyle());
    await viewportController.fitCamera();
  }

  OpenedViewTab? standardViewTabForProjection(
    RenderSceneProjectionMode mode,
  ) {
    switch (mode) {
      case RenderSceneProjectionMode.topDown:
        final levelId = getActiveLevelId();
        if (levelId == null) return null;
        final level = getScene()?.levelById(levelId);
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
        return null;
    }
  }

  Future<void> activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) async {
    if (result.scene == null) {
      notifyState(() {
        setActiveSectionViewState(null);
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
      setActiveSectionViewState(section);
      setProjectionModeState(sectionProjection);
      uiController.statusMessage = 'Opening ${section.name} cut...';
      if (usesProjectionDefaultDisplayStyle()) {
        setDisplayStyleState(defaultDisplayStyleForProjection());
      }
    });
    await applyLoadResult(result, sourceLabel: '${section.name} cut');
    await viewportController.setSectionView(section);
  }

  Future<void> setOrbitProjectionStyle(
    RenderSceneOrbitProjectionStyle style,
  ) async {
    if (getOrbitProjectionStyle() == style) {
      return;
    }

    final viewId = getActiveViewTabId();
    notifyState(() {
      setOrbitProjectionStyleState(style);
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
    if (getDisplayStyle() == style) {
      return;
    }

    final viewId = getActiveViewTabId();
    notifyState(() {
      setDisplayStyleState(style);
      setUsesProjectionDefaultDisplayStyleState(false);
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
    if (!bounds.isFinite || getProjectionMode().is3D == false) return;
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
    final scene = getScene();
    if (scene == null) return;
    final selectedIds = viewportController.selectedElementIds
        .map((id) => int.tryParse(id))
        .whereType<int>()
        .toList();
    if (selectedIds.isEmpty) return;

    clipboard.copySelection(
      elementIds: selectedIds,
      scene: scene,
      activeLevelId: getActiveLevelId(),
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
    final scene = getScene();
    final clipData = clipboard.data;
    if (scene == null || clipData == null || !clipData.hasData || scene.levels.isEmpty) {
      return;
    }

    final targetLevels = await PasteToLevelsDialog.show(
      context: getContext(),
      clipboardData: clipData,
      levels: scene.levels,
      units: getUnits(),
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
    final scene = getScene();
    if (scene == null) return;

    final selectedIds = await SelectByCategoryDialog.show(
      context: getContext(),
      scene: scene,
      activeLevelId: getActiveLevelId(),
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
    final scene = getScene();
    if (scene == null) return;
    final matching = <String>{};
    for (final obj in scene.objects) {
      if (obj.selectable &&
          obj.elementId != null &&
          obj.kind.toLowerCase() == kind.toLowerCase()) {
        if (getActiveLevelId() != null || obj.levelId == getActiveLevelId()) {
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
