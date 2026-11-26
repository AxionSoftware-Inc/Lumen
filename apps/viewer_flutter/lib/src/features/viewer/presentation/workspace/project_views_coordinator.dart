import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../annotations/application/annotation_workspace_runtime.dart';
import '../../../annotations/domain/annotative_scale.dart';
import '../../../documentation/application/document_models.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../schedules/domain/project_schedule_kind.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_tab_lifecycle_controller.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_chrome.dart';

/// Coordinates opened view tabs, camera/schedule/sheet tabs, view presentation
/// persistence, and section-dialog entry.
class ProjectViewsCoordinator {
  ProjectViewsCoordinator({
    required this.uiController,
    required this.viewportController,
    required this.sceneViews,
    required this.viewWorkspace,
    required this.sheetWorkspace,
    required this.getContext,
    required this.isMounted,
    required this.getScene,
    required this.getActiveSectionView,
    required this.getProjectionMode,
    required this.getOrbitProjectionStyle,
    required this.setOrbitProjectionStyleState,
    required this.getDisplayStyle,
    required this.setDisplayStyleState,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.isWorkspaceBusy,
    required this.isTabCloseInFlight,
    required this.setTabCloseInFlightState,
    required this.setUsesProjectionDefaultDisplayStyleState,
    required this.runViewNavigation,
    required this.runStrictViewNavigation,
    required this.setActiveLevelNow,
    required this.setProjectionModeNow,
    required this.activateSectionView,
    required this.requestReturnToStart,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final RenderSceneViewportController viewportController;
  final SceneViewService sceneViews;
  final ViewWorkspaceStore viewWorkspace;
  final SheetWorkspaceController sheetWorkspace;
  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final RenderScene? Function() getScene;
  final RenderSceneSection? Function() getActiveSectionView;
  final RenderSceneProjectionMode Function() getProjectionMode;
  final RenderSceneOrbitProjectionStyle Function() getOrbitProjectionStyle;
  final void Function(RenderSceneOrbitProjectionStyle style) setOrbitProjectionStyleState;
  final RenderSceneDisplayStyle Function() getDisplayStyle;
  final void Function(RenderSceneDisplayStyle style) setDisplayStyleState;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final bool Function() isWorkspaceBusy;
  final bool Function() isTabCloseInFlight;
  final void Function(bool value) setTabCloseInFlightState;
  final void Function(bool value) setUsesProjectionDefaultDisplayStyleState;
  final Future<void> Function(Future<void> Function() operation) runViewNavigation;
  final Future<void> Function(Future<void> Function() operation) runStrictViewNavigation;
  final Future<void> Function(int levelId, {RenderSceneProjectionMode? targetProjectionMode}) setActiveLevelNow;
  final Future<void> Function(RenderSceneProjectionMode mode) setProjectionModeNow;
  final Future<void> Function(RenderSceneSection section, RenderSceneLoadResult result) activateSectionView;
  final Future<void> Function() requestReturnToStart;
  final void Function(VoidCallback fn) notifyState;

  OpenedViewTab? _tabById(String id) => viewWorkspace.tabById(id);

  void updateViewPresentation(
    String viewId, {
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    if (!isMounted()) return;
    final current = viewWorkspace.tabById(viewId);
    if (current == null) return;
    final updated = current.copyWith(
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
    viewWorkspace.savePresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    sheetWorkspace.updateViewPresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    if (updated.displayStyle == current.displayStyle &&
        updated.orbitProjectionStyle == current.orbitProjectionStyle) {
      return;
    }
    notifyState(() {});
  }

  void updateActiveViewPresentation({
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    final activeId = viewWorkspace.activeTabId;
    if (activeId == null) return;
    updateViewPresentation(
      activeId,
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
  }

  void updateActiveViewScale(int scale) {
    final activeId = viewWorkspace.activeTabId;
    if (activeId == null) return;
    viewWorkspace.updateTabScale(activeId, scale);
    AnnotationWorkspaceRuntime.annotativeScale = AnnotativeScale.fromRatio(scale);
    notifyState(() {});
  }

  Future<void> openViewFromReference(SheetViewReference reference) async {
    switch (reference.kind) {
      case SheetViewKind.floorPlan:
        if (reference.levelId != null) {
          await openFloorPlanViewTab(reference.levelId!);
        }
        break;
      case SheetViewKind.elevation:
        await openElevationViewTab(reference.projectionMode);
        break;
      case SheetViewKind.section:
        if (reference.section != null) {
          await openSectionViewTab(reference.section!);
        }
        break;
      case SheetViewKind.threeD:
        await open3dViewTab();
        break;
      case SheetViewKind.schedule:
        break;
    }
  }

  void saveActiveViewPresentation() {
    updateActiveViewPresentation(
      displayStyle: getDisplayStyle(),
      orbitProjectionStyle: getOrbitProjectionStyle(),
    );
    final activeId = viewWorkspace.activeTabId;
    if (activeId != null) {
      final currentTab = viewWorkspace.tabById(activeId);
      if (currentTab != null &&
          currentTab.kind == OpenedViewKind.threeD &&
          getProjectionMode() == RenderSceneProjectionMode.isometric) {
        final updatedTab = currentTab.copyWith(
          cameraState: viewportController.camera,
          displayStyle: getDisplayStyle(),
          orbitProjectionStyle: getOrbitProjectionStyle(),
        );
        viewWorkspace.replaceTab(updatedTab);
      }
    }
  }

  void onCameraChangedForActiveTab() {
    final activeId = viewWorkspace.activeTabId;
    if (activeId == null) return;
    final currentTab = viewWorkspace.tabById(activeId);
    if (currentTab != null && currentTab.isCameraView) {
      final updatedTab = currentTab.copyWith(
        cameraState: viewportController.camera,
      );
      viewWorkspace.replaceTab(updatedTab);
    }
  }

  Future<void> restoreViewPresentation(OpenedViewTab tab) async {
    notifyState(() {
      setDisplayStyleState(tab.displayStyle);
      setUsesProjectionDefaultDisplayStyleState(false);
      setOrbitProjectionStyleState(tab.orbitProjectionStyle);
    });
    await viewportController.setOrbitProjectionStyle(
      tab.orbitProjectionStyle,
    );
    await viewportController.setDisplayStyle(tab.displayStyle);
    if (tab.cameraState != null) {
      await viewportController.setOrbitOrientation(
        yawRadians: tab.cameraState!.yawRadians,
        pitchRadians: tab.cameraState!.pitchRadians,
      );
    }
  }

  Future<void> createCamera3dViewTab() async {
    final cameraCount = viewWorkspace.cameraViews.length + 1;
    var currentCamera = await viewportController.getLiveCamera();
    if (viewportController.projectionMode.isPlanar) {
      final planCenter = viewportController.planCamera.center;
      currentCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: getScene()?.bounds.center.z ?? planCenter.z,
        ),
        distance: currentCamera.distance,
        yawRadians: currentCamera.yawRadians,
        pitchRadians: currentCamera.pitchRadians,
        zoomScale: currentCamera.zoomScale,
      );
    }
    final tabId = 'camera-$cameraCount-${DateTime.now().millisecondsSinceEpoch}';
    final tab = OpenedViewTab(
      id: tabId,
      label: 'Kamera $cameraCount',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
      orbitProjectionStyle: getOrbitProjectionStyle(),
      displayStyle: getDisplayStyle(),
      cameraState: currentCamera,
    );
    viewWorkspace.registerCameraView(tab);
    await openViewTab(tab);
    if (!isMounted()) return;
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
    });
    ScaffoldMessenger.of(getContext()).showSnackBar(
      SnackBar(
        content: Text(
          '"Kamera $cameraCount" yaratildi. Viewportda kadrni moslang va Render tugmasini bosing.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> deleteCameraView(String cameraId) async {
    viewWorkspace.removeCameraView(cameraId);
    if (viewWorkspace.activeTabId == cameraId) {
      await open3dViewTab();
    }
    viewWorkspace.removeTab(cameraId);
    if (!isMounted()) return;
    notifyState(() {});
    ScaffoldMessenger.of(getContext()).showSnackBar(
      const SnackBar(
        content: Text('Kamera o‘chirildi'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  OpenedViewTab tabWithSavedPresentation(OpenedViewTab tab) {
    return viewWorkspace.withSavedPresentation(tab);
  }

  Future<void> openViewTab(OpenedViewTab tab) {
    if (isWorkspaceBusy() || !isMounted()) return Future<void>.value();
    return runViewNavigation(() => openViewTabNow(tab));
  }

  Future<void> openViewTabNow(OpenedViewTab tab) async {
    saveActiveViewPresentation();
    final requested = tabWithSavedPresentation(tab);
    final transition = ViewTabLifecycleController(viewWorkspace).open(
      requested,
      activate: activateViewTab,
    );
    if (isMounted()) notifyState(() {});
    try {
      await transition;
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = '${requested.label} could not be opened.';
      });
    }
  }

  Future<void> activateViewTab(OpenedViewTab tab) async {
    if (tab.kind != OpenedViewKind.sheet &&
        sheetWorkspace.activeSheet != null) {
      sheetWorkspace.closeSheet();
    }
    switch (tab.kind) {
      case OpenedViewKind.threeD:
        await setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.isometric,
        );
        if (tab.cameraState case final savedCamera?) {
          await viewportController.restoreCameraState(savedCamera);
        }
      case OpenedViewKind.floorPlan:
        final targetMode =
            tab.projectionMode ?? RenderSceneProjectionMode.topDown;
        if (tab.levelId != null) {
          await setActiveLevelNow(
            tab.levelId!,
            targetProjectionMode: targetMode,
          );
        }
        await setProjectionModeNow(targetMode);
      case OpenedViewKind.elevation:
        await setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.northElevation,
        );
      case OpenedViewKind.section:
        final section = tab.section;
        if (section != null) await openProjectSection(section);
      case OpenedViewKind.sheet:
        if (tab.sheetId != null) openSheet(tab.sheetId!);
      case OpenedViewKind.schedule:
        // Schedules are rendered in the main workspace from the current
        // authoritative scene; no camera or native navigation is required.
        break;
    }
    if (tab.kind != OpenedViewKind.sheet) {
      await restoreViewPresentation(tab);
    }
  }

  Future<void> openScheduleViewTab(ProjectScheduleKind kind) {
    final label = switch (kind) {
      ProjectScheduleKind.rooms => 'Room schedule',
      ProjectScheduleKind.quantities => 'Quantity takeoff',
      ProjectScheduleKind.doors => 'Door schedule',
      ProjectScheduleKind.windows => 'Window schedule',
      ProjectScheduleKind.walls => 'Wall schedule',
    };
    return openViewTab(OpenedViewTab(
      id: 'schedule-${kind.name}',
      label: label,
      kind: OpenedViewKind.schedule,
      scheduleKind: kind,
    ));
  }

  Future<void> open3dViewTab() {
    return openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.threeDViewId,
      label: '3D View',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    ));
  }

  Future<void> openFloorPlanViewTab(int levelId) async {
    final level = getScene()?.levelById(levelId);
    if (level == null) return;
    await openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.floorPlanId(levelId),
      label: '${level.name} plan',
      kind: OpenedViewKind.floorPlan,
      projectionMode: RenderSceneProjectionMode.topDown,
      levelId: levelId,
    ));
  }

  Future<void> openElevationViewTab(
    RenderSceneProjectionMode mode,
  ) {
    return openViewTab(OpenedViewTab(
      id: 'elevation-${mode.name}',
      label: mode.shortLabel,
      kind: OpenedViewKind.elevation,
      projectionMode: mode,
    ));
  }

  Future<void> openSectionViewTab(RenderSceneSection section) {
    return openViewTab(OpenedViewTab(
      id: 'section-${section.name}',
      label: section.name,
      kind: OpenedViewKind.section,
      projectionMode: projectionModeForSection(section),
      section: section,
    ));
  }

  Future<void> openSheetViewTab(String sheetId) {
    final sheet = sheetWorkspace.sheets.firstWhere(
      (item) => item.id == sheetId,
      orElse: () => const ProjectSheet(id: '', number: '', title: ''),
    );
    if (sheet.id.isEmpty) return Future<void>.value();
    return openViewTab(OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    ));
  }

  Future<void> selectOpenedViewTab(String tabId) {
    if (isWorkspaceBusy() || !isMounted()) return Future<void>.value();
    return runViewNavigation(() => selectOpenedViewTabNow(tabId));
  }

  Future<void> selectOpenedViewTabNow(String tabId) async {
    final target = viewWorkspace.tabById(tabId);
    if (target == null || viewWorkspace.activeTabId == tabId) return;
    saveActiveViewPresentation();
    final transition = ViewTabLifecycleController(viewWorkspace).select(
      tabId,
      activate: activateViewTab,
    );
    if (isMounted()) notifyState(() {});
    try {
      await transition;
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = '${target.label} could not be opened.';
      });
    }
  }

  Future<void> closeOpenedViewTab(String tabId) async {
    if (!isMounted() || isWorkspaceBusy() || isTabCloseInFlight()) return;
    setTabCloseInFlightState(true);
    try {
      await runStrictViewNavigation(() => closeOpenedViewTabNow(tabId));
    } finally {
      setTabCloseInFlightState(false);
    }
  }

  Future<void> closeOpenedViewTabNow(String tabId) async {
    if (viewWorkspace.tabs.length <= 1) {
      if (viewWorkspace.tabs.any((tab) => tab.id == tabId)) {
        await requestReturnToStart();
      }
      return;
    }
    saveActiveViewPresentation();
    ViewTabCloseResult? result;
    try {
      result = await ViewTabLifecycleController(viewWorkspace).close(
        tabId,
        activate: activateViewTab,
      );
    } catch (error) {
      if (isMounted()) {
        notifyState(() {
          uiController.loadError = error.toString();
          uiController.statusMessage = 'View tab could not be closed.';
        });
      }
      return;
    }
    if (result == null || !result.found) return;
    final closing = result.closing;
    if (closing?.kind == OpenedViewKind.sheet &&
        sheetWorkspace.activeSheetId == closing?.sheetId) {
      sheetWorkspace.closeSheet();
    }
    if (isMounted()) notifyState(() {});
  }

  void createSheet() {
    final sheet = sheetWorkspace.createSheet();
    final tab = OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    );
    notifyState(() {
      viewWorkspace.addTab(tab);
      viewWorkspace.setActiveTab(tab.id);
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      uiController.statusMessage = '${sheet.number} sheet opened.';
    });
  }

  void deleteSheet(String sheetId) {
    unawaited(closeOpenedViewTab('sheet-$sheetId'));
    sheetWorkspace.deleteSheet(sheetId);
    notifyState(() {
      uiController.statusMessage = 'Varaq o\'chirildi.';
    });
  }

  void duplicateSheet(String sheetId) {
    final duplicate = sheetWorkspace.duplicateSheet(sheetId);
    if (duplicate != null) {
      final tab = OpenedViewTab(
        id: 'sheet-${duplicate.id}',
        label: '${duplicate.number} - ${duplicate.title}',
        kind: OpenedViewKind.sheet,
        sheetId: duplicate.id,
      );
      notifyState(() {
        viewWorkspace.addTab(tab);
        viewWorkspace.setActiveTab(tab.id);
        uiController.statusMessage = '${duplicate.number} nusxa yaratildi.';
      });
    }
  }

  void openSheet(String sheetId) {
    sheetWorkspace.openSheet(sheetId);
    final sheet = sheetWorkspace.activeSheet;
    notifyState(() {
      uiController.showSidePanel = true;
      uiController.sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      uiController.statusMessage =
          sheet == null ? uiController.statusMessage : '${sheet.number} · ${sheet.title}';
    });
  }

  void closeActiveSheet() {
    final sheetId = sheetWorkspace.activeSheetId;
    if (sheetId != null) unawaited(closeOpenedViewTab('sheet-$sheetId'));
  }

  Future<bool> placeSheetView(
    SheetViewReference view,
    double normalizedX,
    double normalizedY,
  ) async {
    final currentScene = getScene();
    if (currentScene == null || sheetWorkspace.activeSheet == null) {
      return false;
    }
    if (sheetWorkspace.activeSheet!.placements
        .any((placement) => placement.view.id == view.id)) {
      return false;
    }

    notifyState(() {
      uiController.statusMessage = 'Preparing ${view.label} for the sheet...';
    });
    try {
      RenderScene resolvedScene;
      if (view.kind == SheetViewKind.section &&
          view.section != null &&
          isEngineBacked()) {
        final result = await sceneViews.section(
          view.section!.start,
          view.section!.end,
        );
        resolvedScene = result.scene ?? currentScene;
      } else {
        var source = viewWorkspace.sheetSourceScene;
        if (source == null) {
          if (isEngineBacked()) {
            final result = await sceneViews.setFullSceneRenderScope(true);
            source = result.scene ?? currentScene;
          } else {
            source = currentScene;
          }
          viewWorkspace.cacheSheetSource(source);
        }
        resolvedScene = view.kind == SheetViewKind.floorPlan
            ? source.filteredByLevel(view.levelId)
            : source;
      }

      viewWorkspace.cacheSheetScene(view.id, resolvedScene);
      final placed = sheetWorkspace.placeView(
        view: view,
        centerX: normalizedX,
        centerY: normalizedY,
      );
      if (isMounted()) {
        notifyState(() {
          uiController.statusMessage = placed
              ? '${view.label} placed on the sheet.'
              : '${view.label} bu sheetda allaqachon bor.';
        });
      }
      return placed;
    } catch (error) {
      if (isMounted()) {
        notifyState(() {
          uiController.statusMessage = '${view.label} could not be placed on the sheet.';
          uiController.loadError = error.toString();
        });
      }
      return false;
    }
  }

  Future<void> openProjectSection(RenderSceneSection section) async {
    final currentScene = getScene();
    if (!isMounted() || currentScene == null) {
      throw StateError('Section view requires an active project scene.');
    }
    notifyState(() {
      uiController.isBusy = true;
      uiController.statusMessage = 'Opening ${section.name}...';
      uiController.loadError = null;
    });
    try {
      final result = isEngineBacked() && getEngineRepository() != null
          ? await sceneViews.setFullSceneRenderScope(true)
          : RenderSceneLoadResult(
              scene: currentScene,
              warnings: const <String>[],
              errors: const <String>[],
            );
      await activateSectionView(section, result);
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Section failed.';
      });
      rethrow;
    }
  }

}
