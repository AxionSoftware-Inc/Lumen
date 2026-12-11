import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/disciplines/bim_discipline.dart';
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
import '../../viewer/application/viewport/viewer_viewport_scene_policy.dart';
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
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/import/large_project_load_policy.dart';
import '../application/project_lifecycle_service.dart';
import '../application/project_persistence_service.dart';
import '../application/project_session_controller.dart';
import '../application/revit_views_hydration.dart';
import '../application/start_screen/start_screen_models.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';
import 'project_workspace_bridge.dart';

/// Coordinates initial project load, blank/JSON/reload lifecycle, viewport and
/// workspace state listeners, and authoritative load result application.
class ProjectLifecycleCoordinator {
  ProjectLifecycleCoordinator({
    required this.bridge,
    required this.hub,
  });

  final ProjectWorkspaceBridge bridge;
  final ProjectCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  ViewerDraftSessionController get draftSession => bridge.draftSession;
  WallToolController get wallTool => bridge.wallTool;
  LevelToolController get levelTool => bridge.levelTool;
  OpeningToolController get openingTool => bridge.openingTool;
  SurfaceToolController get surfaceTool => bridge.surfaceTool;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  SelectionController get selectionController => bridge.selectionController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  ProjectPersistenceService get projectPersistence => bridge.projectPersistence;
  ProjectLifecycleService<ViewerEngineSession> get projectLifecycle =>
      bridge.projectLifecycle;
  ProjectSessionController<ViewerEngineSession> get projectSession =>
      bridge.projectSession;
  SceneViewService get sceneViews => bridge.sceneViews;
  ViewWorkspaceStore get viewWorkspace => bridge.viewWorkspace;
  SheetWorkspaceController get sheetWorkspace => bridge.sheetWorkspace;
  ArchitecturalStyleController get styleController => bridge.styleController;
  ViewerHomePage Function() get getWidget => bridge.getWidget;
  RenderSceneSource getSource() => bridge.getWidget().source;
  bool Function() get isMounted => bridge.isMounted;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  Future<void> loadIfc(String path, {required String projectName}) =>
      hub.modelImport.loadModelPath(path, projectName: projectName);
  Future<void> createTemplate(WorkspaceTemplate template) =>
      hub.samples.createTemplate(template.name);
  Future<void> loadBundledSample() => hub.samples.loadBundledSample();
  OpenedViewTab? openedViewTabById(String id) =>
      bridge.viewWorkspace.tabById(id);
  Future<void> activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) =>
      bridge.activateSectionView(section, result);
  Future<String?> compileNativeBimCacheIfSupported(
    ViewerEngineSession session,
  ) =>
      hub.stagedLoading.compileNativeBimCacheIfSupported(session);
  void hydrateSecondaryScene({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      hub.stagedLoading.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
  void scheduleStagedProjectLoading({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      hub.stagedLoading.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );
  RenderScene mergeCustomizationsIntoScene(RenderScene baseScene) =>
      bridge.mergeCustomizationsIntoScene(baseScene);
  RenderSceneDisplayStyle defaultDisplayStyleForProjection() =>
      bridge.defaultDisplayStyleForProjection();
  int? resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      bridge.resolveInitialLevelId(scene, preferred: preferred);
  Set<String> defaultVisibleKindsForProjection(RenderScene scene) =>
      bridge.defaultVisibleKindsForProjection(scene);
  Set<String> sanitizeVisibleKinds({
    required RenderScene scene,
    required Set<String> visibleKinds,
  }) =>
      bridge.sanitizeVisibleKinds(scene: scene, visibleKinds: visibleKinds);
  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      bridge.ensurePlanCoreVisibility(kinds, scene);
  RenderScene sceneForViewport(RenderScene scene) =>
      bridge.sceneForViewport(scene);
  void refreshHistoryState() => hub.storage.refreshHistoryState();
  void setDisplayStyle(RenderSceneDisplayStyle style) =>
      bridge.setDisplayStyle(style);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode) =>
      bridge.setInteractionMode(mode);
  Future<void> clearSelection() => bridge.clearSelection();
  Future<void> cancelDraft() => bridge.cancelDraft();
  void closeActiveSheet() => bridge.closeActiveSheet();
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  Future<void> startInitialLoad() async {
    await restoreSavedInitialView();
    if (!isMounted()) return;

    final initialTemplate = getWidget().initialTemplate;
    final initialIfcPath = getWidget().initialIfcPath;
    final initialProjectJson = getWidget().initialProjectJson;
    if (getWidget().initialVisualizationSample) {
      unawaited(hub.modelImport.loadBundledVisualizationSample());
    } else if (getWidget().initialBlankProject) {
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
      sessionState.restoredInitialView =
          viewFromStartScreenPreview(previews[projectKey]);
    } catch (_) {
      // A missing/corrupt UX cache must never delay or prevent project entry.
      sessionState.restoredInitialView = null;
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
    sessionState.sceneLoadGeneration++;
    sessionState.stagedProjectLoading = false;
    sessionState.interiorDetailsLoaded = false;
    sessionState.currentProjectName = 'New Project';
    sessionState.hasUserNamedProject = false;
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      sessionState.activeSectionView = null;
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
      sessionState.stagedProjectLoading = false;
      sessionState.interiorDetailsLoaded = false;
      projectSession.activate(launch.session);
      uiController.engineLoadDiagnostic = null;

      final isImperial = sessionState.settings.lengthUnit == 'foot' ||
          sessionState.settings.lengthUnit == 'inch';
      await projectPersistence.setUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: sessionState.settings.lengthUnit,
        angle: sessionState.settings.angleUnit,
      );
      sessionState.units = ProjectUnitSettings(
        system: isImperial ? 'imperial' : 'metric',
        length: sessionState.settings.lengthUnit,
        angle: sessionState.settings.angleUnit,
      );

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
    if (sessionState.lastViewportUiSignature == nextSignature) return;
    sessionState.lastViewportUiSignature = nextSignature;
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
    if (!sessionState.projectionMode.is3D) return;
    if (styleController.isEnabled) {
      final targetStyle = switch (styleController.options.mode) {
        ArchitecturalRenderMode.clay => RenderSceneDisplayStyle.solid,
        ArchitecturalRenderMode.shadedWithEdges =>
          RenderSceneDisplayStyle.shaded,
        ArchitecturalRenderMode.hiddenLine => RenderSceneDisplayStyle.wireframe,
      };
      if (sessionState.displayStyle != targetStyle) {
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
    if (uiController.showSidePanel &&
        uiController.sidePanelTab == WorkspaceSidePanelTab.inspector) {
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
    final signature =
        '$activeId:$count:${active?.number}:${active?.title}:${active?.placements.length}';
    if (sessionState.lastObservedSheetWorkspaceSignature != signature) {
      sessionState.lastObservedSheetWorkspaceSignature = signature;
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
    sessionState.sceneLoadGeneration++;
    final generation = sessionState.sceneLoadGeneration;
    var sourceBytes = json.length;
    if (sourceBytes == 0 && sourcePath != null && sourcePath.isNotEmpty) {
      final file = File(sourcePath);
      if (file.existsSync()) {
        sourceBytes = file.lengthSync();
      }
    }
    sessionState.stagedProjectLoading = LargeProjectLoadPolicy.shouldStage(
      sourceBytes: sourceBytes,
    );
    sessionState.interiorDetailsLoaded = false;
    sessionState.currentProjectName = projectName;
    sessionState.hasUserNamedProject =
        sourcePath != null && sourcePath.trim().isNotEmpty;
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      sessionState.activeSectionView = null;
      uiController.statusMessage = 'Opening $projectName...';
    });

    try {
      // Free existing native scene/cache memory and previous C++ EngineSession
      // BEFORE allocating the next large BIM session to prevent OOM / ANR spikes.
      try {
        await viewportController.releaseNativeGpuMemory();
      } catch (_) {}
      projectSession.dispose();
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
      final cacheCompileFuture =
          compileNativeBimCacheIfSupported(launch.session);
      final primarySceneFuture = sceneViews.refreshPrimary();
      final fastCachePath = await cacheCompileFuture;
      final result = await primarySceneFuture;
      sessionState.stagedProjectLoading = fastCachePath == null &&
          LargeProjectLoadPolicy.shouldStage(
            scene: result.scene,
          );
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
      } else if (sessionState.stagedProjectLoading) {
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
      sessionState.sceneLoadGeneration++;
      notifyState(() {
        uiController.isBusy = true;
        uiController.loadError = null;
        uiController.statusMessage = sessionState.activeSectionView == null
            ? 'Refreshing engine-backed scene...'
            : 'Refreshing ${sessionState.activeSectionView!.name}...';
      });
      try {
        final activeSection = sessionState.activeSectionView;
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
        expectedSceneDataRevision != sessionState.sceneDataRevision) {
      return;
    }
    if (!preserveViewport) {
      sessionState.sceneDataRevision++;
    }
    final rawScene = result.scene;
    final baseScene = rawScene == null
        ? null
        : nativeGeometryAlreadyLoaded || isEngineBacked()
            ? rawScene
            : RenderSceneEditor.normalizeSceneGeometry(rawScene);
    if (resetProjectChanges) {
      sessionState.groundPlaneDeleted = false;
      sessionState.customGroundPlane = null;
      sessionState.customGroundElevation = null;
      sessionState.customGroundColor = null;
    }
    final scene = baseScene == null
        ? null
        : resetProjectChanges
            ? RenderSceneEditor.ensureDefaultGround(
                baseScene,
                userDeletedGround: sessionState.groundPlaneDeleted,
              )
            : mergeCustomizationsIntoScene(baseScene);
    viewWorkspace.clearSheetCache();
    final resetViewWorkspace = resetProjectChanges && !preserveViewport;
    final hadEmptyScene = sessionState.scene?.objects.isEmpty ?? true;

    notifyState(() {
      if (scene != null || !preserveViewport) {
        sessionState.scene = scene;
      }
      if (resetProjectChanges) {
        sessionState.projectHasChanges = false;
      }
      if (scene == null && preserveViewport) {
        uiController.engineLoadDiagnostic =
            result.errors.isNotEmpty ? result.errors.join('\n') : null;
        uiController.loadError = null;
        uiController.statusMessage = '$sourceLabel · core scene ready';
      } else {
        uiController.loadError =
            result.errors.isNotEmpty ? result.errors.join('\n') : null;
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
            preferredView: getWidget().initialVisualizationSample
                ? OpenedViewTab(
                    id: ViewWorkspaceStore.threeDViewId,
                    label: '3D View',
                    kind: OpenedViewKind.threeD,
                    projectionMode: RenderSceneProjectionMode.isometric,
                  )
                : sessionState.restoredInitialView,
          );
          sessionState.restoredInitialView = null;
          viewWorkspace.setActiveTab(viewWorkspace.activeTabId);
          sessionState.projectionMode =
              openedViewTabById(viewWorkspace.activeTabId ?? '')
                      ?.projectionMode ??
                  RenderSceneProjectionMode.topDown;
          sessionState.usesProjectionDefaultVisibility = true;
          sessionState.usesProjectionDefaultDisplayStyle = true;
          for (final cam in RevitViewsHydration.hydrateCameras(scene)) {
            viewWorkspace.registerCameraView(cam);
          }
          sheetWorkspace.replaceSheets(
            RevitViewsHydration.hydrateSheets(
              scene,
              projectName: sessionState.currentProjectName,
            ),
          );
        } else if (!resetProjectChanges && preserveViewport) {
          // Deferred secondary hydration delivers metadata-only Revit proxy
          // records (`view_3d`, `sheet`) when omitted from the fast primary stage.
          if (viewWorkspace.cameraViews.isEmpty &&
              scene.importedCameras.isNotEmpty) {
            for (final cam in RevitViewsHydration.hydrateCameras(scene)) {
              viewWorkspace.registerCameraView(cam);
            }
          }
          if (sheetWorkspace.sheets.isEmpty &&
              scene.importedSheets.isNotEmpty) {
            sheetWorkspace.replaceSheets(
              RevitViewsHydration.hydrateSheets(
                scene,
                projectName: sessionState.currentProjectName,
              ),
            );
          }
        }
        if (resetViewWorkspace || (hadEmptyScene && scene.objects.isNotEmpty)) {
          var mepCount = 0;
          var nonUnderlayArchCount = 0;
          for (final obj in scene.objects) {
            if (obj.kindKey == 'level' ||
                obj.kindKey == 'grid' ||
                obj.kindKey == 'room' ||
                obj.metadata['is_context_underlay'] == 'true') {
              continue;
            }
            if (ViewerViewportScenePolicy.isMepObject(obj)) {
              mepCount++;
            } else {
              nonUnderlayArchCount++;
            }
          }
          if (mepCount > 0 && mepCount >= nonUnderlayArchCount) {
            uiController.activeDiscipline = BimDiscipline.mep;
          } else if (resetViewWorkspace) {
            uiController.activeDiscipline = BimDiscipline.architecture;
          }
        }
        if (sessionState.usesProjectionDefaultDisplayStyle) {
          sessionState.displayStyle = defaultDisplayStyleForProjection();
        }
        sessionState.activeLevelId = resolveInitialLevelId(
          scene,
          // A new project gets a clean view context. Existing scene refreshes
          // retain the user's current level, including after an edit or
          // undo/redo.
          preferred: resetViewWorkspace
              ? viewWorkspace.activeTab?.levelId
              : sessionState.activeLevelId,
        );
        final activeLevel = scene.levelById(sessionState.activeLevelId) ??
            (scene.levels.isNotEmpty ? scene.levels.first : null);
        surfaceTool.floorTopMeters = activeLevel?.elevationMeters ?? 0.0;
        surfaceTool.heightMeters = activeLevel?.defaultWallHeightMeters ??
            RenderSceneEditor.defaultWallHeightMeters;
        if (sessionState.usesProjectionDefaultVisibility ||
            sessionState.visibleKinds.isEmpty) {
          sessionState.visibleKinds = defaultVisibleKindsForProjection(scene);
          sessionState.usesProjectionDefaultVisibility = true;
        } else {
          sessionState.visibleKinds = sanitizeVisibleKinds(
            visibleKinds: sessionState.visibleKinds,
            scene: sceneForViewport(scene),
          );
        }
        sessionState.visibleKinds =
            ensurePlanCoreVisibility(sessionState.visibleKinds, scene);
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

    viewportController.setActiveDiscipline(uiController.activeDiscipline);
    await viewportController.setActiveLevelId(sessionState.activeLevelId);
    if (preserveViewport || nativeGeometryAlreadyLoaded) {
      await viewportController.setProjectionMode(sessionState.projectionMode);
    }
    await viewportController
        .setOrbitProjectionStyle(sessionState.orbitProjectionStyle);
    await viewportController.setDisplayStyle(sessionState.displayStyle);
    if (!preserveViewport) {
      draftSession.interactionMode = RenderSceneInteractionMode.select;
      await viewportController.setInteractionMode(draftSession.interactionMode);
      viewportController.clearDraft();
    }

    if (nativeGeometryAlreadyLoaded) {
      await viewportController.loadNativeSceneSummary(
        sceneForViewport(scene),
        visibleKinds: sessionState.visibleKinds,
      );
    } else if (preserveViewport) {
      final preserveNativeScene = viewportController.hasNativeGeometry ||
          viewportController.hasRetainedNativeScene;
      await viewportController.updateRenderScene(
        sceneForViewport(scene),
        resetView: false,
        preserveNativeGeometry: preserveNativeScene,
        syncCompatibilitySceneWithNativeGeometry: preserveNativeScene &&
            sessionState.projectionMode == RenderSceneProjectionMode.topDown,
        visibleKinds: sessionState.visibleKinds,
      );
    } else {
      await viewportController.loadRenderScene(
        sceneForViewport(scene),
        visibleKinds: sessionState.visibleKinds,
        payloadProjectionMode: sessionState.projectionMode,
      );
      await viewportController.setProjectionMode(sessionState.projectionMode);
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
    final isImperial = sessionState.settings.lengthUnit == 'foot' ||
        sessionState.settings.lengthUnit == 'inch';
    final userPreferredSettings = ProjectUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: sessionState.settings.lengthUnit,
      angle: sessionState.settings.angleUnit,
    );

    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null) {
      if (isMounted() && sessionState.units != userPreferredSettings) {
        notifyState(() {
          sessionState.units = userPreferredSettings;
        });
      }
      return;
    }
    try {
      final raw = await projectPersistence.getUnitSettings();
      var settings = ProjectUnitSettings.fromMap(raw);
      final rawLength = raw['length']?.toString();
      final hasCustomLength =
          rawLength != null && rawLength.isNotEmpty && rawLength != 'meter';
      if ((raw.isEmpty || !hasCustomLength) &&
          sessionState.settings.lengthUnit != 'meter') {
        settings = userPreferredSettings;
        await projectPersistence.setUnitSettings(
          system: settings.system,
          length: settings.length,
          angle: settings.angle,
        );
      }
      if (!isMounted()) return;
      if (sessionState.units != settings) {
        notifyState(() {
          sessionState.units = settings;
        });
      }
    } catch (_) {
      // Unit display is a presentation preference. Keep the last known value
      // if an optional read fails; authoring remains in metres internally.
    }
  }
}
