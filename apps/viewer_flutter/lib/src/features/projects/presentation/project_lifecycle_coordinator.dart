import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../../core/presentation/design_system/arvela_brand.dart';
import '../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../annotations/application/annotation_workspace_runtime.dart';
import '../../authoring/application/authoring_command_service.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../../authoring/presentation/tools/level_tool_controller.dart';
import '../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../documentation/presentation/sheet_workspace_controller.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/application/workspace/opened_view_tab.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/infrastructure/render_scene_source.dart';
import '../../viewer/presentation/selection_controller.dart';
import '../../../viewer_app.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/workspace/workspace_chrome.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_persistence_service.dart';
import '../application/project_session_controller.dart';
import '../application/start_screen/start_screen_models.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';

/// Coordinates initial project load, blank/JSON/reload lifecycle, viewport and
/// workspace state listeners, and authoritative load result application.
class ProjectLifecycleCoordinator {
  ProjectLifecycleCoordinator({
    required this.uiController,
    required this.draftSession,
    required this.wallTool,
    required this.levelTool,
    required this.openingTool,
    required this.surfaceTool,
    required this.viewportController,
    required this.selectionController,
    required this.authoringCommands,
    required this.projectPersistence,
    required this.projectLifecycle,
    required this.projectSession,
    required this.sceneViews,
    required this.viewWorkspace,
    required this.sheetWorkspace,
    required this.styleController,
    required this.getWidget,
    required this.getSource,
    required this.isMounted,
    required this.getScene,
    required this.setScene,
    required this.getVisibleKinds,
    required this.setVisibleKindsState,
    required this.getActiveLevelId,
    required this.setActiveLevelIdState,
    required this.getActiveSectionView,
    required this.setActiveSectionViewState,
    required this.getProjectionMode,
    required this.setProjectionModeState,
    required this.getOrbitProjectionStyle,
    required this.setOrbitProjectionStyleState,
    required this.getDisplayStyle,
    required this.setDisplayStyleState,
    required this.getSettings,
    required this.getUnits,
    required this.setUnitsState,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.getCurrentProjectName,
    required this.setCurrentProjectNameState,
    required this.getHasUserNamedProject,
    required this.setHasUserNamedProjectState,
    required this.setProjectHasChangesState,
    required this.incrementSceneDataRevision,
    required this.getSceneLoadGeneration,
    required this.incrementSceneLoadGeneration,
    required this.isStagedProjectLoading,
    required this.setStagedProjectLoadingState,
    required this.setInteriorDetailsLoadedState,
    required this.usesProjectionDefaultVisibility,
    required this.setUsesProjectionDefaultVisibilityState,
    required this.usesProjectionDefaultDisplayStyle,
    required this.setUsesProjectionDefaultDisplayStyleState,
    required this.setCustomGroundPlaneState,
    required this.setCustomGroundElevationState,
    required this.setCustomGroundColorState,
    required this.setGroundPlaneDeletedState,
    required this.getGroundPlaneDeleted,
    required this.getSceneDataRevision,
    required this.getRestoredInitialView,
    required this.setRestoredInitialViewState,
    required this.getLastViewportUiSignature,
    required this.setLastViewportUiSignatureState,
    required this.getLastObservedSheetWorkspaceSignature,
    required this.setLastObservedSheetWorkspaceSignatureState,
    required this.loadIfc,
    required this.createTemplate,
    required this.loadBundledSample,
    required this.openedViewTabById,
    required this.activateSectionView,
    required this.compileNativeBimCacheIfSupported,
    required this.hydrateSecondaryScene,
    required this.scheduleStagedProjectLoading,
    required this.mergeCustomizationsIntoScene,
    required this.defaultDisplayStyleForProjection,
    required this.resolveInitialLevelId,
    required this.defaultVisibleKindsForProjection,
    required this.sanitizeVisibleKinds,
    required this.ensurePlanCoreVisibility,
    required this.sceneForViewport,
    required this.refreshHistoryState,
    required this.setDisplayStyle,
    required this.setInteractionMode,
    required this.clearSelection,
    required this.cancelDraft,
    required this.closeActiveSheet,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final ViewerDraftSessionController draftSession;
  final WallToolController wallTool;
  final LevelToolController levelTool;
  final OpeningToolController openingTool;
  final SurfaceToolController surfaceTool;
  final RenderSceneViewportController viewportController;
  final SelectionController selectionController;
  final AuthoringCommandService authoringCommands;
  final ProjectPersistenceService projectPersistence;
  final ProjectLifecycleService<ViewerEngineSession> projectLifecycle;
  final ProjectSessionController<ViewerEngineSession> projectSession;
  final SceneViewService sceneViews;
  final ViewWorkspaceStore viewWorkspace;
  final SheetWorkspaceController sheetWorkspace;
  final ArchitecturalStyleController styleController;
  final ViewerHomePage Function() getWidget;
  final RenderSceneSource Function() getSource;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final void Function(RenderScene? scene) setScene;
  final Set<String> Function() getVisibleKinds;
  final void Function(Set<String> kinds) setVisibleKindsState;
  final int? Function() getActiveLevelId;
  final void Function(int? id) setActiveLevelIdState;
  final RenderSceneSection? Function() getActiveSectionView;
  final void Function(RenderSceneSection? section) setActiveSectionViewState;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final void Function(RenderSceneProjectionMode mode) setProjectionModeState;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final void Function(RenderSceneOrbitProjectionStyle style) setOrbitProjectionStyleState;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyleState;
  final ViewerAppSettings Function() getSettings;
  final ProjectUnitSettings Function() getUnits;
  final void Function(ProjectUnitSettings units) setUnitsState;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final String Function() getCurrentProjectName;
  final void Function(String name) setCurrentProjectNameState;
  final bool Function() getHasUserNamedProject;
  final void Function(bool value) setHasUserNamedProjectState;
  final void Function(bool value) setProjectHasChangesState;
  final void Function() incrementSceneDataRevision;
  final int Function() getSceneLoadGeneration;
  final void Function() incrementSceneLoadGeneration;
  final bool Function() isStagedProjectLoading;
  final void Function(bool value) setStagedProjectLoadingState;
  final void Function(bool value) setInteriorDetailsLoadedState;
  final bool Function() usesProjectionDefaultVisibility;
  final void Function(bool value) setUsesProjectionDefaultVisibilityState;
  final bool Function() usesProjectionDefaultDisplayStyle;
  final void Function(bool value) setUsesProjectionDefaultDisplayStyleState;
  final void Function(RenderSceneObject? plane) setCustomGroundPlaneState;
  final void Function(double? elevation) setCustomGroundElevationState;
  final void Function(String? color) setCustomGroundColorState;
  final void Function(bool value) setGroundPlaneDeletedState;
  final bool Function() getGroundPlaneDeleted;
  final int Function() getSceneDataRevision;
  final OpenedViewTab? Function() getRestoredInitialView;
  final void Function(OpenedViewTab? tab) setRestoredInitialViewState;
  final String? Function() getLastViewportUiSignature;
  final void Function(String? sig) setLastViewportUiSignatureState;
  final String? Function() getLastObservedSheetWorkspaceSignature;
  final void Function(String? sig) setLastObservedSheetWorkspaceSignatureState;
  final Future<void> Function(String path, {required String projectName}) loadIfc;
  final Future<void> Function(WorkspaceTemplate template) createTemplate;
  final Future<void> Function() loadBundledSample;
  final OpenedViewTab? Function(String id) openedViewTabById;
  final Future<void> Function(RenderSceneSection section, RenderSceneLoadResult result) activateSectionView;
  final Future<String?> Function(ViewerEngineSession session) compileNativeBimCacheIfSupported;
  final void Function({required ViewerEngineSession session, required int generation, required String sourceLabel}) hydrateSecondaryScene;
  final void Function({required ViewerEngineSession session, required int generation, required String sourceLabel}) scheduleStagedProjectLoading;
  final RenderScene Function(RenderScene baseScene) mergeCustomizationsIntoScene;
  final RenderSceneDisplayStyle Function() defaultDisplayStyleForProjection;
  final int? Function(RenderScene scene, {int? preferred}) resolveInitialLevelId;
  final Set<String> Function(RenderScene scene) defaultVisibleKindsForProjection;
  final Set<String> Function({required RenderScene scene, required Set<String> visibleKinds}) sanitizeVisibleKinds;
  final Set<String> Function(Set<String> kinds, RenderScene scene) ensurePlanCoreVisibility;
  final RenderScene Function(RenderScene scene) sceneForViewport;
  final void Function() refreshHistoryState;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyle;
  final Future<void> Function(RenderSceneInteractionMode mode) setInteractionMode;
  final Future<void> Function() clearSelection;
  final Future<void> Function() cancelDraft;
  final void Function() closeActiveSheet;
  final void Function(VoidCallback fn) notifyState;

  Future<void> startInitialLoad() async {
    await restoreSavedInitialView();
    if (!isMounted()) return;

    final initialTemplate = getWidget().initialTemplate;
    final initialIfcPath = getWidget().initialIfcPath;
    final initialProjectJson = getWidget().initialProjectJson;
    if (getWidget().initialBlankProject) {
      unawaited(createBlankProject());
    } else if (initialTemplate != null) {
      unawaited(
        createTemplate(initialTemplate),
      );
    } else if (initialIfcPath != null) {
      unawaited(
        loadIfc(
          initialIfcPath,
          projectName: getWidget().initialProjectName ?? 'IFC sample project',
        ),
      );
    } else if (initialProjectJson != null) {
      unawaited(
        loadProjectJson(
          initialProjectJson,
          projectName: getWidget().initialProjectName ?? 'Opened project',
          sourcePath: getWidget().initialProjectPath,
        ),
      );
    } else {
      unawaited(loadBundledSample());
    }
  }

  Future<void> restoreSavedInitialView() async {
    final repository = getWidget().projectPreviewRepository;
    final projectKey = getWidget().projectPreviewKey?.trim();
    if (repository == null || projectKey == null || projectKey.isEmpty) return;
    try {
      final previews = await repository.load();
      setRestoredInitialViewState(viewFromStartScreenPreview(previews[projectKey]));
    } catch (_) {
      // A missing/corrupt UX cache must never delay or prevent project entry.
      setRestoredInitialViewState(null);
    }
  }

  OpenedViewTab? viewFromStartScreenPreview(
    StartScreenProjectPreview? preview,
  ) {
    if (preview == null) return null;
    final kindName = preview.viewKind;
    OpenedViewKind? kind;
    if (kindName != null) {
      for (final value in OpenedViewKind.values) {
        if (value.name == kindName) {
          kind = value;
          break;
        }
      }
    }
    if (kind == null) return null;

    RenderSceneProjectionMode? projection;
    final projectionName = preview.viewProjectionMode;
    if (projectionName != null) {
      for (final value in RenderSceneProjectionMode.values) {
        if (value.name == projectionName) {
          projection = value;
          break;
        }
      }
    }

    switch (kind) {
      case OpenedViewKind.threeD:
        return OpenedViewTab(
          id: ViewWorkspaceStore.threeDViewId,
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
        );
      case OpenedViewKind.floorPlan:
        final levelId = preview.viewLevelId;
        if (levelId == null) return null;
        return OpenedViewTab(
          id: ViewWorkspaceStore.floorPlanId(levelId),
          label: preview.viewLabel.trim().isEmpty
              ? 'Level $levelId plan'
              : preview.viewLabel.trim(),
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
          levelId: levelId,
        );
      case OpenedViewKind.elevation:
        if (projection == null ||
            projection == RenderSceneProjectionMode.topDown ||
            projection == RenderSceneProjectionMode.isometric) {
          return null;
        }
        final id = preview.viewId?.trim();
        return OpenedViewTab(
          id: id == null || id.isEmpty ? 'elevation-${projection.name}' : id,
          label: preview.viewLabel.trim().isEmpty
              ? projection.shortLabel
              : preview.viewLabel.trim(),
          kind: OpenedViewKind.elevation,
          projectionMode: projection,
        );
      case OpenedViewKind.section:
      case OpenedViewKind.sheet:
      case OpenedViewKind.schedule:
        // These views require project-owned descriptors that are not part of
        // the compact start-screen preference. Fall back to the first plan.
        return null;
    }
  }

  Future<void> createBlankProject() async {
    if (uiController.isBusy) return;
    incrementSceneLoadGeneration();
    setStagedProjectLoadingState(false);
    setInteriorDetailsLoadedState(false);
    setCurrentProjectNameState('New Project');
    setHasUserNamedProjectState(false);
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      setActiveSectionViewState(null);
      uiController.statusMessage = 'Creating a new project...';
    });
    try {
      final launch = await projectLifecycle.createBlankProject(
        existingSession: getEngineRepository(),
        projectName: 'New Project',
      );
      if (!isMounted()) {
        if (launch.createdSession) launch.session.dispose();
        return;
      }
      setStagedProjectLoadingState(false);
      setInteriorDetailsLoadedState(false);
      projectSession.activate(launch.session);
      uiController.engineLoadDiagnostic = null;

      final isImperial =
          getSettings().lengthUnit == 'foot' || getSettings().lengthUnit == 'inch';
      await projectPersistence.setUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: getSettings().lengthUnit,
        angle: getSettings().angleUnit,
      );
      setUnitsState(ProjectUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: getSettings().lengthUnit,
        angle: getSettings().angleUnit,
      ));

      await applyLoadResult(
        launch.renderScene!,
        sourceLabel: 'New Project',
        resetProjectChanges: true,
      );
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'New project could not be created.';
        uiController.isBusy = false;
      });
    }
  }

  void onViewportChanged() {
    final selectedIds = viewportController.selectedElementIds.toList()..sort();
    final nextSignature = <String>[
      selectedIds.join(','),
      viewportController.activeElementId ?? '',
      viewportController.selectedLevelId?.toString() ?? '',
      viewportController.highlightedElementId ?? '',
      viewportController.nativeBridgeError ?? '',
    ].join('\u001f');
    if (getLastViewportUiSignature() == nextSignature) return;
    setLastViewportUiSignatureState(nextSignature);
    if (isMounted()) {
      notifyState(() {
        final bridgeError = viewportController.nativeBridgeError;
        if (bridgeError != null) {
          uiController.engineLoadDiagnostic = bridgeError;
          uiController.statusMessage = 'Flutter viewport fallback is active.';
        }
      });
    }
  }

  void onStyleControllerChanged() {
    if (!getProjectionMode().is3D) return;
    if (styleController.isEnabled) {
      final targetStyle = switch (styleController.options.mode) {
        ArchitecturalRenderMode.clay => RenderSceneDisplayStyle.solid,
        ArchitecturalRenderMode.shadedWithEdges =>
          RenderSceneDisplayStyle.shaded,
        ArchitecturalRenderMode.hiddenLine => RenderSceneDisplayStyle.wireframe,
      };
      if (getDisplayStyle() != targetStyle) {
        setDisplayStyle(targetStyle);
      }
    }
  }

  void onSelectionChangedForWorkspace() {
    if (!isMounted()) return;
    if (selectionController.isEmpty) {
      if (uiController.showSidePanel &&
          uiController.sidePanelTab != WorkspaceSidePanelTab.projectBrowser) {
        notifyState(() {
          uiController.showSidePanel = true;
          uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
        });
      }
      return;
    }
    if (uiController.showSidePanel && uiController.sidePanelTab == WorkspaceSidePanelTab.inspector) {
      return;
    }

    // Native object taps update the shared SelectionController directly. Keep
    // the Revit-style workflow consistent with Flutter-side level/object taps:
    // a new selection opens Properties, while the user can still switch back
    // to Project Browser afterward without being pulled away on rebuilds.
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
    });
  }

  void onSheetWorkspaceChanged() {
    final activeId = sheetWorkspace.activeSheetId;
    final count = sheetWorkspace.sheets.length;
    final active = sheetWorkspace.activeSheet;
    // Placement moves/pans/resizes are painted and laid out by the sheet canvas
    // itself. Rebuilding root HomePage on every gesture frame causes jank;
    // only trigger app-level rebuilds on semantic sheet changes (open/close, add/remove, rename).
    final signature = '$activeId:$count:${active?.number}:${active?.title}:${active?.placements.length}';
    if (getLastObservedSheetWorkspaceSignature() != signature) {
      setLastObservedSheetWorkspaceSignatureState(signature);
      if (isMounted()) notifyState(() {});
    }
  }

  Future<void> handleEscapePressed() async {
    if (sheetWorkspace.activeSheet != null) {
      closeActiveSheet();
      return;
    }
    final hasDraft = wallTool.hasStart ||
        levelTool.hasDraft ||
        draftSession.draftWallStart != null ||
        draftSession.draftWallEnd != null ||
        surfaceTool.start != null ||
        surfaceTool.end != null ||
        surfaceTool.wallIds.isNotEmpty ||
        openingTool.hostWall != null ||
        viewportController.draftOpening != null ||
        viewportController.draftSurface != null;

    if (hasDraft) {
      await cancelDraft();
      return;
    }

    if (draftSession.interactionMode != RenderSceneInteractionMode.select) {
      await setInteractionMode(RenderSceneInteractionMode.select);
      return;
    }

    if (viewportController.selectedElementId != null) {
      await clearSelection();
    }
  }


  Future<void> loadProjectJson(
    String json, {
    required String projectName,
    String? sourcePath,
  }) async {
    if (uiController.isBusy) return;
    incrementSceneLoadGeneration();
    final generation = getSceneLoadGeneration();
    setStagedProjectLoadingState(LargeProjectLoadPolicy.shouldStage(
      sourceBytes: json.length,
    ));
    setInteriorDetailsLoadedState(false);
    setCurrentProjectNameState(projectName);
    setHasUserNamedProjectState(sourcePath != null && sourcePath.trim().isNotEmpty);
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      setActiveSectionViewState(null);
      uiController.statusMessage = 'Opening $projectName...';
    });

    try {
      final launch = await projectLifecycle.loadJson(
        projectName: projectName,
        json: json,
        sourcePath: sourcePath,
      );
      if (!isMounted()) {
        launch.session.dispose();
        return;
      }
      projectSession.activate(launch.session);
      uiController.engineLoadDiagnostic = null;
      final cacheCompileFuture = compileNativeBimCacheIfSupported(launch.session);
      final primarySceneFuture = sceneViews.refreshPrimary();
      final fastCachePath = await cacheCompileFuture;
      final result = await primarySceneFuture;
      setStagedProjectLoadingState(fastCachePath == null && LargeProjectLoadPolicy.shouldStage(
        scene: result.scene,
      ));
      await applyLoadResult(
        result,
        sourceLabel: projectName,
        resetProjectChanges: true,
        nativeGeometryAlreadyLoaded: fastCachePath != null,
      );
      if (fastCachePath != null) {
        final sourceKey = 'session:${launch.session.hashCode}';
        final bridgeReady = await viewportController.waitForNativeBridge();
        if (bridgeReady && isMounted()) {
          await viewportController.prepareNativeBimCache(
            sourceIfcPath: sourceKey,
            cachePath: fastCachePath,
          );
        }
        hydrateSecondaryScene(
          session: launch.session,
          generation: generation,
          sourceLabel: projectName,
        );
      } else if (isStagedProjectLoading()) {
        scheduleStagedProjectLoading(
          session: launch.session,
          generation: generation,
          sourceLabel: projectName,
        );
      } else {
        hydrateSecondaryScene(
          session: launch.session,
          generation: generation,
          sourceLabel: projectName,
        );
      }
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Could not open the project.';
        uiController.isBusy = false;
      });
    }
  }


  Future<void> reloadCurrentScene() async {
    if (isEngineBacked() && getEngineRepository() != null) {
      incrementSceneLoadGeneration();
      notifyState(() {
        uiController.isBusy = true;
        uiController.loadError = null;
        uiController.statusMessage = getActiveSectionView() == null
            ? 'Refreshing engine-backed scene...'
            : 'Refreshing ${getActiveSectionView()!.name}...';
      });
      try {
        final activeSection = getActiveSectionView();
        if (activeSection != null) {
          final result = await sceneViews.setFullSceneRenderScope(true);
          await activateSectionView(activeSection, result);
        } else {
          final result = await sceneViews.refresh();
          await applyLoadResult(
            result,
            sourceLabel: 'Current project',
          );
        }
      } catch (error) {
        notifyState(() {
          uiController.loadError = error.toString();
          uiController.statusMessage = 'Failed to refresh engine-backed scene.';
          uiController.isBusy = false;
        });
      }
      return;
    }
    await loadBundledSample();
  }

  Future<void> applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool nativeGeometryAlreadyLoaded = false,
    bool preserveViewport = false,
    int? expectedSceneDataRevision,
  }) async {
    if (expectedSceneDataRevision != null &&
        expectedSceneDataRevision != getSceneDataRevision()) {
      return;
    }
    if (!preserveViewport) {
      incrementSceneDataRevision();
    }
    final rawScene = result.scene;
    final baseScene = rawScene == null
        ? null
        : nativeGeometryAlreadyLoaded || isEngineBacked()
            ? rawScene
            : RenderSceneEditor.normalizeSceneGeometry(rawScene);
    if (resetProjectChanges) {
      setGroundPlaneDeletedState(false);
      setCustomGroundPlaneState(null);
      setCustomGroundElevationState(null);
      setCustomGroundColorState(null);
    }
    final scene = baseScene == null
        ? null
        : resetProjectChanges
            ? RenderSceneEditor.ensureDefaultGround(
                baseScene,
                userDeletedGround: getGroundPlaneDeleted(),
              )
            : mergeCustomizationsIntoScene(baseScene);
    viewWorkspace.clearSheetCache();
    final resetViewWorkspace = resetProjectChanges && !preserveViewport;

    notifyState(() {
      if (scene != null || !preserveViewport) {
        setScene(scene);
      }
      if (resetProjectChanges) {
        setProjectHasChangesState(false);
      }
      if (scene == null && preserveViewport) {
        uiController.engineLoadDiagnostic =
            result.errors.isNotEmpty ? result.errors.join('\n') : null;
        uiController.loadError = null;
        uiController.statusMessage = '$sourceLabel · core scene ready';
      } else {
        uiController.loadError = result.errors.isNotEmpty ? result.errors.join('\n') : null;
        uiController.statusMessage = scene == null
            ? 'RenderScene load failed.'
            : '$sourceLabel · ${scene.objectCount} objects';
      }
      uiController.isBusy = false;

      if (scene != null) {
        if (resetViewWorkspace) {
          // Project entry is the single boundary that owns default view
          // state. Authoring refreshes, undo/redo, and detail hydration keep
          // the user's opened tabs and camera mode intact.
          viewWorkspace.resetForScene(
            scene,
            preferredView: getRestoredInitialView(),
          );
          setRestoredInitialViewState(null);
          viewWorkspace.setActiveTab(viewWorkspace.activeTabId);
          setProjectionModeState(openedViewTabById(viewWorkspace.activeTabId ?? '')?.projectionMode ??
                  RenderSceneProjectionMode.topDown);
          setUsesProjectionDefaultVisibilityState(true);
          setUsesProjectionDefaultDisplayStyleState(true);
        }
        if (usesProjectionDefaultDisplayStyle()) {
          setDisplayStyleState(defaultDisplayStyleForProjection());
        }
        setActiveLevelIdState(resolveInitialLevelId(
          scene,
          // A new project gets a clean view context. Existing scene refreshes
          // retain the user's current level, including after an edit or
          // undo/redo.
          preferred: resetViewWorkspace
              ? viewWorkspace.activeTab?.levelId
              : getActiveLevelId(),
        ));
        final activeLevel = scene.levelById(getActiveLevelId()) ??
            (scene.levels.isNotEmpty ? scene.levels.first : null);
        surfaceTool.floorTopMeters = activeLevel?.elevationMeters ?? 0.0;
        surfaceTool.heightMeters = activeLevel?.defaultWallHeightMeters ??
            RenderSceneEditor.defaultWallHeightMeters;
        if (usesProjectionDefaultVisibility() || getVisibleKinds().isEmpty) {
          setVisibleKindsState(defaultVisibleKindsForProjection(scene));
          setUsesProjectionDefaultVisibilityState(true);
        } else {
          setVisibleKindsState(sanitizeVisibleKinds(
            visibleKinds: getVisibleKinds(),
            scene: sceneForViewport(scene),
          ));
        }
        setVisibleKindsState(ensurePlanCoreVisibility(getVisibleKinds(), scene));
      }
    });

    if (scene == null) {
      if (!preserveViewport) {
        await viewportController.clearScene();
      }
      refreshHistoryState();
      await refreshProjectUnitSettings();
      return;
    }

    await viewportController.setActiveLevelId(getActiveLevelId());
    if (preserveViewport || nativeGeometryAlreadyLoaded) {
      await viewportController.setProjectionMode(getProjectionMode());
    }
    await viewportController.setOrbitProjectionStyle(getOrbitProjectionStyle());
    await viewportController.setDisplayStyle(getDisplayStyle());
    if (!preserveViewport) {
      draftSession.interactionMode = RenderSceneInteractionMode.select;
      await viewportController.setInteractionMode(draftSession.interactionMode);
      viewportController.clearDraft();
    }

    if (nativeGeometryAlreadyLoaded) {
      await viewportController.loadNativeSceneSummary(
        sceneForViewport(scene),
        visibleKinds: getVisibleKinds(),
      );
    } else if (preserveViewport) {
      final preserveNativeScene = viewportController.hasNativeGeometry ||
          viewportController.hasRetainedNativeScene;
      await viewportController.updateRenderScene(
        sceneForViewport(scene),
        resetView: false,
        preserveNativeGeometry: preserveNativeScene,
        syncCompatibilitySceneWithNativeGeometry: preserveNativeScene &&
            getProjectionMode() == RenderSceneProjectionMode.topDown,
        visibleKinds: getVisibleKinds(),
      );
    } else {
      await viewportController.loadRenderScene(
        sceneForViewport(scene),
        visibleKinds: getVisibleKinds(),
        payloadProjectionMode: getProjectionMode(),
      );
      await viewportController.setProjectionMode(getProjectionMode());
      await viewportController.fitCamera();
    }
    if (kDebugMode &&
        viewportController.backend == RenderSceneViewportBackend.native) {
      final diagnostics = await viewportController.nativeDiagnostics();
      if (diagnostics != null && isMounted() && uiController.showDiagnostics) {
        final input = diagnostics['inputObjects'] ?? 0;
        final renderables = diagnostics['renderables'] ?? 0;
        final faceBatches = diagnostics['faceBatches'] ?? renderables;
        final instanceGroups = diagnostics['instanceGroups'] ?? 0;
        final instancedObjects = diagnostics['instancedObjects'] ?? 0;
        final edgeBatches = diagnostics['edgeBatches'] ?? 0;
        final drawCalls = diagnostics['estimatedDrawCalls'] ?? renderables;
        final frames = diagnostics['renderedFrames'] ?? 0;
        final materialReady = diagnostics['materialReady'] == true;
        notifyState(() {
          uiController.statusMessage =
              'Filament: input=$input · renderables=$renderables · '
              'face batches=$faceBatches · instances=$instancedObjects/$instanceGroups · '
              'edge batches=$edgeBatches · '
              'draws=$drawCalls · frames=$frames · '
              'material=${materialReady ? 'ready' : 'FAILED'}';
        });
      }
    }
    refreshHistoryState();
    await refreshProjectUnitSettings();
  }

  Future<void> refreshProjectUnitSettings() async {
    final isImperial =
        getSettings().lengthUnit == 'foot' || getSettings().lengthUnit == 'inch';
    final userPreferredSettings = ProjectUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: getSettings().lengthUnit,
      angle: getSettings().angleUnit,
    );

    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null) {
      if (isMounted() && getUnits() != userPreferredSettings) {
        notifyState(() {
          setUnitsState(userPreferredSettings);
        });
      }
      return;
    }
    try {
      final raw = await projectPersistence.getUnitSettings();
      var settings = ProjectUnitSettings.fromMap(raw);
      final rawLength = raw['length']?.toString();
      final hasCustomLength = rawLength != null && rawLength.isNotEmpty && rawLength != 'meter';
      if ((raw.isEmpty || !hasCustomLength) && getSettings().lengthUnit != 'meter') {
        settings = userPreferredSettings;
        await projectPersistence.setUnitSettings(
          system: settings.system,
          length: settings.length,
          angle: settings.angle,
        );
      }
      if (!isMounted()) return;
      if (getUnits() != settings) {
        notifyState(() {
          setUnitsState(settings);
        });
      }
    } catch (_) {
      // Unit display is a presentation preference. Keep the last known value
      // if an optional read fails; authoring remains in metres internally.
    }
  }

}
