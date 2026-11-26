// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerProjectViews on _ViewerHomePageState {
  OpenedViewTab? _openedViewTabById(String id) => _viewWorkspace.tabById(id);

  void _updateViewPresentation(
    String viewId, {
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    if (!mounted) return;
    final current = _viewWorkspace.tabById(viewId);
    if (current == null) return;
    final updated = current.copyWith(
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
    _viewWorkspace.savePresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    _sheetWorkspace.updateViewPresentation(
      viewId,
      displayStyle: updated.displayStyle,
      orbitProjectionStyle: updated.orbitProjectionStyle,
    );
    if (updated.displayStyle == current.displayStyle &&
        updated.orbitProjectionStyle == current.orbitProjectionStyle) {
      return;
    }
    _updateViewportState(() {});
  }

  void _updateActiveViewPresentation({
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    final activeId = _activeViewTabId;
    if (activeId == null) return;
    _updateViewPresentation(
      activeId,
      displayStyle: displayStyle,
      orbitProjectionStyle: orbitProjectionStyle,
    );
  }

  void _updateActiveViewScale(int scale) {
    final activeId = _activeViewTabId;
    if (activeId == null) return;
    _viewWorkspace.updateTabScale(activeId, scale);
    AnnotationWorkspaceRuntime.annotativeScale = AnnotativeScale.fromRatio(scale);
    _updateViewportState(() {});
  }

  Future<void> _openViewFromReference(SheetViewReference reference) async {
    switch (reference.kind) {
      case SheetViewKind.floorPlan:
        if (reference.levelId != null) {
          await _openFloorPlanViewTab(reference.levelId!);
        }
        break;
      case SheetViewKind.elevation:
        await _openElevationViewTab(reference.projectionMode);
        break;
      case SheetViewKind.section:
        if (reference.section != null) {
          await _openSectionViewTab(reference.section!);
        }
        break;
      case SheetViewKind.threeD:
        await _open3dViewTab();
        break;
      case SheetViewKind.schedule:
        break;
    }
  }

  void _saveActiveViewPresentation() {
    _updateActiveViewPresentation(
      displayStyle: _displayStyle,
      orbitProjectionStyle: _orbitProjectionStyle,
    );
    final activeId = _activeViewTabId;
    if (activeId != null) {
      final currentTab = _openedViewTabById(activeId);
      if (currentTab != null &&
          currentTab.kind == OpenedViewKind.threeD &&
          _projectionMode == RenderSceneProjectionMode.isometric) {
        final updatedTab = currentTab.copyWith(
          cameraState: _viewportController.camera,
          displayStyle: _displayStyle,
          orbitProjectionStyle: _orbitProjectionStyle,
        );
        _viewWorkspace.replaceTab(updatedTab);
      }
    }
  }

  void _onCameraChangedForActiveTab() {
    final activeId = _activeViewTabId;
    if (activeId == null) return;
    final currentTab = _openedViewTabById(activeId);
    if (currentTab != null && currentTab.isCameraView) {
      final updatedTab = currentTab.copyWith(
        cameraState: _viewportController.camera,
      );
      _viewWorkspace.replaceTab(updatedTab);
    }
  }

  Future<void> _restoreViewPresentation(OpenedViewTab tab) async {
    _updateViewportState(() {
      _displayStyle = tab.displayStyle;
      _usesProjectionDefaultDisplayStyle = false;
      _orbitProjectionStyle = tab.orbitProjectionStyle;
    });
    await _viewportController.setOrbitProjectionStyle(
      tab.orbitProjectionStyle,
    );
    await _viewportController.setDisplayStyle(tab.displayStyle);
    if (tab.cameraState != null) {
      await _viewportController.setOrbitOrientation(
        yawRadians: tab.cameraState!.yawRadians,
        pitchRadians: tab.cameraState!.pitchRadians,
      );
    }
  }

  Future<void> _createCamera3dViewTab() async {
    final cameraCount = _viewWorkspace.cameraViews.length + 1;
    var currentCamera = await _viewportController.getLiveCamera();
    if (_viewportController.projectionMode.isPlanar) {
      final planCenter = _viewportController.planCamera.center;
      currentCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: _scene?.bounds.center.z ?? planCenter.z,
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
      orbitProjectionStyle: _orbitProjectionStyle,
      displayStyle: _displayStyle,
      cameraState: currentCamera,
    );
    _viewWorkspace.registerCameraView(tab);
    await _openViewTab(tab);
    if (!mounted) return;
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.inspector;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '"Kamera $cameraCount" yaratildi. Viewportda kadrni moslang va Render tugmasini bosing.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _deleteCameraView(String cameraId) async {
    _viewWorkspace.removeCameraView(cameraId);
    if (_activeViewTabId == cameraId) {
      await _open3dViewTab();
    }
    _viewWorkspace.removeTab(cameraId);
    if (!mounted) return;
    _updateViewportState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kamera o‘chirildi'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  OpenedViewTab _tabWithSavedPresentation(OpenedViewTab tab) {
    return _viewWorkspace.withSavedPresentation(tab);
  }

  Future<void> _openViewTab(OpenedViewTab tab) {
    if (_workspaceBusy || !mounted) return Future<void>.value();
    return _runViewNavigation(() => _openViewTabNow(tab));
  }

  Future<void> _openViewTabNow(OpenedViewTab tab) async {
    _saveActiveViewPresentation();
    final requested = _tabWithSavedPresentation(tab);
    final transition = ViewTabLifecycleController(_viewWorkspace).open(
      requested,
      activate: _activateViewTab,
    );
    if (mounted) _updateViewportState(() {});
    try {
      await transition;
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = '${requested.label} could not be opened.';
      });
    }
  }

  Future<void> _activateViewTab(OpenedViewTab tab) async {
    if (tab.kind != OpenedViewKind.sheet &&
        _sheetWorkspace.activeSheet != null) {
      _sheetWorkspace.closeSheet();
    }
    switch (tab.kind) {
      case OpenedViewKind.threeD:
        await _setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.isometric,
        );
        if (tab.cameraState case final savedCamera?) {
          await _viewportController.restoreCameraState(savedCamera);
        }
      case OpenedViewKind.floorPlan:
        final targetMode =
            tab.projectionMode ?? RenderSceneProjectionMode.topDown;
        if (tab.levelId != null) {
          await _setActiveLevelNow(
            tab.levelId,
            targetProjectionMode: targetMode,
          );
        }
        await _setProjectionModeNow(targetMode);
      case OpenedViewKind.elevation:
        await _setProjectionModeNow(
          tab.projectionMode ?? RenderSceneProjectionMode.northElevation,
        );
      case OpenedViewKind.section:
        final section = tab.section;
        if (section != null) await _openProjectSection(section);
      case OpenedViewKind.sheet:
        if (tab.sheetId != null) _openSheet(tab.sheetId!);
      case OpenedViewKind.schedule:
        // Schedules are rendered in the main workspace from the current
        // authoritative scene; no camera or native navigation is required.
        break;
    }
    if (tab.kind != OpenedViewKind.sheet) {
      await _restoreViewPresentation(tab);
    }
  }

  Future<void> _openScheduleViewTab(ProjectScheduleKind kind) {
    final label = switch (kind) {
      ProjectScheduleKind.rooms => 'Room schedule',
      ProjectScheduleKind.quantities => 'Quantity takeoff',
      ProjectScheduleKind.doors => 'Door schedule',
      ProjectScheduleKind.windows => 'Window schedule',
      ProjectScheduleKind.walls => 'Wall schedule',
    };
    return _openViewTab(OpenedViewTab(
      id: 'schedule-${kind.name}',
      label: label,
      kind: OpenedViewKind.schedule,
      scheduleKind: kind,
    ));
  }

  Future<void> _open3dViewTab() {
    return _openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.threeDViewId,
      label: '3D View',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    ));
  }

  Future<void> _openFloorPlanViewTab(int levelId) async {
    final level = _scene?.levelById(levelId);
    if (level == null) return;
    await _openViewTab(OpenedViewTab(
      id: ViewWorkspaceStore.floorPlanId(levelId),
      label: '${level.name} plan',
      kind: OpenedViewKind.floorPlan,
      projectionMode: RenderSceneProjectionMode.topDown,
      levelId: levelId,
    ));
  }

  Future<void> _openElevationViewTab(
    RenderSceneProjectionMode mode,
  ) {
    return _openViewTab(OpenedViewTab(
      id: 'elevation-${mode.name}',
      label: mode.shortLabel,
      kind: OpenedViewKind.elevation,
      projectionMode: mode,
    ));
  }

  Future<void> _openSectionViewTab(RenderSceneSection section) {
    return _openViewTab(OpenedViewTab(
      id: 'section-${section.name}',
      label: section.name,
      kind: OpenedViewKind.section,
      projectionMode: projectionModeForSection(section),
      section: section,
    ));
  }

  Future<void> _openSheetViewTab(String sheetId) {
    final sheet = _sheetWorkspace.sheets.firstWhere(
      (item) => item.id == sheetId,
      orElse: () => const ProjectSheet(id: '', number: '', title: ''),
    );
    if (sheet.id.isEmpty) return Future<void>.value();
    return _openViewTab(OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    ));
  }

  Future<void> _selectOpenedViewTab(String tabId) {
    if (_workspaceBusy || !mounted) return Future<void>.value();
    return _runViewNavigation(() => _selectOpenedViewTabNow(tabId));
  }

  Future<void> _selectOpenedViewTabNow(String tabId) async {
    final target = _viewWorkspace.tabById(tabId);
    if (target == null || _activeViewTabId == tabId) return;
    _saveActiveViewPresentation();
    final transition = ViewTabLifecycleController(_viewWorkspace).select(
      tabId,
      activate: _activateViewTab,
    );
    if (mounted) _updateViewportState(() {});
    try {
      await transition;
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = '${target.label} could not be opened.';
      });
    }
  }

  Future<void> _closeOpenedViewTab(String tabId) async {
    if (!mounted || _workspaceBusy || _tabCloseInFlight) return;
    _tabCloseInFlight = true;
    try {
      await _runStrictViewNavigation(() => _closeOpenedViewTabNow(tabId));
    } finally {
      _tabCloseInFlight = false;
    }
  }

  Future<void> _closeOpenedViewTabNow(String tabId) async {
    if (_openedViewTabs.length <= 1) {
      if (_openedViewTabs.any((tab) => tab.id == tabId)) {
        await _requestReturnToStart();
      }
      return;
    }
    _saveActiveViewPresentation();
    ViewTabCloseResult? result;
    try {
      result = await ViewTabLifecycleController(_viewWorkspace).close(
        tabId,
        activate: _activateViewTab,
      );
    } catch (error) {
      if (mounted) {
        _updateViewportState(() {
          _loadError = error.toString();
          _statusMessage = 'View tab could not be closed.';
        });
      }
      return;
    }
    if (result == null || !result.found) return;
    final closing = result.closing;
    if (closing?.kind == OpenedViewKind.sheet &&
        _sheetWorkspace.activeSheetId == closing?.sheetId) {
      _sheetWorkspace.closeSheet();
    }
    if (mounted) _updateViewportState(() {});
  }

  void _createSheet() {
    final sheet = _sheetWorkspace.createSheet();
    final tab = OpenedViewTab(
      id: 'sheet-${sheet.id}',
      label: '${sheet.number} - ${sheet.title}',
      kind: OpenedViewKind.sheet,
      sheetId: sheet.id,
    );
    _updateViewportState(() {
      _viewWorkspace.addTab(tab);
      _activeViewTabId = tab.id;
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      _statusMessage = '${sheet.number} sheet opened.';
    });
  }

  void _deleteSheet(String sheetId) {
    unawaited(_closeOpenedViewTab('sheet-$sheetId'));
    _sheetWorkspace.deleteSheet(sheetId);
    _updateViewportState(() {
      _statusMessage = 'Varaq o\'chirildi.';
    });
  }

  void _duplicateSheet(String sheetId) {
    final duplicate = _sheetWorkspace.duplicateSheet(sheetId);
    if (duplicate != null) {
      final tab = OpenedViewTab(
        id: 'sheet-${duplicate.id}',
        label: '${duplicate.number} - ${duplicate.title}',
        kind: OpenedViewKind.sheet,
        sheetId: duplicate.id,
      );
      _updateViewportState(() {
        _viewWorkspace.addTab(tab);
        _activeViewTabId = tab.id;
        _statusMessage = '${duplicate.number} nusxa yaratildi.';
      });
    }
  }

  void _openSheet(String sheetId) {
    _sheetWorkspace.openSheet(sheetId);
    final sheet = _sheetWorkspace.activeSheet;
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      _statusMessage =
          sheet == null ? _statusMessage : '${sheet.number} · ${sheet.title}';
    });
  }

  void _closeActiveSheet() {
    final sheetId = _sheetWorkspace.activeSheetId;
    if (sheetId != null) unawaited(_closeOpenedViewTab('sheet-$sheetId'));
  }

  Future<bool> _placeSheetView(
    SheetViewReference view,
    double normalizedX,
    double normalizedY,
  ) async {
    final currentScene = _scene;
    if (currentScene == null || _sheetWorkspace.activeSheet == null) {
      return false;
    }
    if (_sheetWorkspace.activeSheet!.placements
        .any((placement) => placement.view.id == view.id)) {
      return false;
    }

    _updateViewportState(() {
      _statusMessage = 'Preparing ${view.label} for the sheet...';
    });
    try {
      RenderScene resolvedScene;
      if (view.kind == SheetViewKind.section &&
          view.section != null &&
          _engineBackedMode) {
        final result = await _sceneViews.section(
          view.section!.start,
          view.section!.end,
        );
        resolvedScene = result.scene ?? currentScene;
      } else {
        var source = _sheetSourceScene;
        if (source == null) {
          if (_engineBackedMode) {
            final result = await _sceneViews.setFullSceneRenderScope(true);
            source = result.scene ?? currentScene;
          } else {
            source = currentScene;
          }
          _viewWorkspace.cacheSheetSource(source);
        }
        resolvedScene = view.kind == SheetViewKind.floorPlan
            ? source.filteredByLevel(view.levelId)
            : source;
      }

      _viewWorkspace.cacheSheetScene(view.id, resolvedScene);
      final placed = _sheetWorkspace.placeView(
        view: view,
        centerX: normalizedX,
        centerY: normalizedY,
      );
      if (mounted) {
        _updateViewportState(() {
          _statusMessage = placed
              ? '${view.label} placed on the sheet.'
              : '${view.label} bu sheetda allaqachon bor.';
        });
      }
      return placed;
    } catch (error) {
      if (mounted) {
        _updateViewportState(() {
          _statusMessage = '${view.label} could not be placed on the sheet.';
          _loadError = error.toString();
        });
      }
      return false;
    }
  }

  Future<void> _openProjectSection(RenderSceneSection section) async {
    final currentScene = _scene;
    if (!mounted || currentScene == null) {
      throw StateError('Section view requires an active project scene.');
    }
    _updateViewportState(() {
      _isBusy = true;
      _statusMessage = 'Opening ${section.name}...';
      _loadError = null;
    });
    try {
      final result = _engineBackedMode && _engineRepository != null
          ? await _sceneViews.setFullSceneRenderScope(true)
          : RenderSceneLoadResult(
              scene: currentScene,
              warnings: const <String>[],
              errors: const <String>[],
            );
      await _activateSectionView(section, result);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Section failed.';
      });
      rethrow;
    }
  }
}
