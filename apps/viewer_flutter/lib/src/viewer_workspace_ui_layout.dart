// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

/// Workspace composition, toolbar controls and panels.
extension _ViewerWorkspaceLayout on _ViewerHomePageState {
  bool get _isScheduleWorkspace {
    final tabId = _activeViewTabId;
    return tabId != null &&
        _openedViewTabById(tabId)?.kind == OpenedViewKind.schedule;
  }

  Widget _buildWorkspace(BuildContext context) {
    final fullScene = _scene;
    final scene = fullScene == null ? null : _sceneForViewport(fullScene);
    final inspectorTarget = _inspectorController.targetFor(fullScene);

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
            _UndoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            _UndoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, meta: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyY, control: true):
            _RedoWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.delete):
            _DeleteSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.backspace):
            _DeleteSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.space):
            _RotateSelectionWorkspaceIntent(),
        SingleActivator(LogicalKeyboardKey.keyR):
            _RotateSelectionWorkspaceIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (DismissIntent intent) {
              _handleEscapePressed();
              return null;
            },
          ),
          _RotateSelectionWorkspaceIntent:
              CallbackAction<_RotateSelectionWorkspaceIntent>(
            onInvoke: (_RotateSelectionWorkspaceIntent intent) {
              unawaited(_rotateSelectedObject());
              return null;
            },
          ),
          _UndoWorkspaceIntent: CallbackAction<_UndoWorkspaceIntent>(
            onInvoke: (_UndoWorkspaceIntent intent) {
              if (_canUndo) {
                unawaited(_undoProject());
              }
              return null;
            },
          ),
          _RedoWorkspaceIntent: CallbackAction<_RedoWorkspaceIntent>(
            onInvoke: (_RedoWorkspaceIntent intent) {
              if (_canRedo) {
                unawaited(_redoProject());
              }
              return null;
            },
          ),
          _DeleteSelectionWorkspaceIntent:
              CallbackAction<_DeleteSelectionWorkspaceIntent>(
            onInvoke: (_DeleteSelectionWorkspaceIntent intent) {
              unawaited(_deleteSelectedObject());
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: _buildAppBar(context, fullScene, scene),
            body: Column(
              children: <Widget>[
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            _buildViewportPanel(context),
                            if (_openedViewTabs.isNotEmpty)
                              Positioned(
                                top: 8,
                                left: _authoringToolDockSide ==
                                        AuthoringToolDockSide.left
                                    ? 74
                                    : 10,
                                right: _authoringToolDockSide ==
                                        AuthoringToolDockSide.right
                                    ? 74
                                    : 10,
                                child: OpenedViewTabBar(
                                  tabs: List<OpenedViewTab>.unmodifiable(
                                    _openedViewTabs,
                                  ),
                                  activeTabId: _activeViewTabId,
                                  enabled: !_workspaceBusy,
                                  onSelect: (tabId) => unawaited(
                                    _selectOpenedViewTab(tabId),
                                  ),
                                  onClose: (tabId) => unawaited(
                                    _closeOpenedViewTab(tabId),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: _authoringToolDockSide ==
                                      AuthoringToolDockSide.left
                                  ? 0
                                  : null,
                              right: _authoringToolDockSide ==
                                      AuthoringToolDockSide.right
                                  ? 0
                                  : null,
                              top: 0,
                              bottom: 0,
                              width: 74,
                              child: _buildAuthoringToolPalette(scene),
                            ),
                          ],
                        ),
                      ),
                      if (_showSidePanel)
                        _buildWorkspaceSidePanel(
                          context: context,
                          scene: fullScene,
                          inspectorTarget: inspectorTarget,
                        ),
                    ],
                  ),
                ),
                if (_loadError != null) _buildErrorBanner(context, _loadError!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAuthoringToolPalette(RenderScene? scene) {
    return AuthoringToolPalette(
      key: const ValueKey<String>('authoring-tool-palette'),
      mode: _interactionMode,
      enabled: scene != null &&
          !_workspaceBusy &&
          _sheetWorkspace.activeSheet == null &&
          !_isScheduleWorkspace,
      dockSide: _authoringToolDockSide,
      onModeChanged: _setInteractionMode,
    );
  }

  void _setAuthoringToolDockSide(AuthoringToolDockSide side) {
    if (_authoringToolDockSide == side) return;
    _updateViewportState(() => _authoringToolDockSide = side);
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    RenderScene? fullScene,
    RenderScene? viewportScene,
  ) {
    return WorkspaceAppBar(
      statusMessage: _statusMessage,
      busy: _workspaceBusy,
      engineBacked: _engineBackedMode,
      hasScene: fullScene != null,
      hasSelection: _viewportController.selectedElementIds.isNotEmpty ||
          _viewportController.selectedElementId != null,
      browserVisible: _showSidePanel &&
          _sidePanelTab == WorkspaceSidePanelTab.projectBrowser,
      inspectorVisible:
          _showSidePanel && _sidePanelTab == WorkspaceSidePanelTab.inspector,
      activeSectionName: _activeSectionView?.name,
      onExitSection: _activeSectionView == null
          ? null
          : () => _setProjectionMode(RenderSceneProjectionMode.isometric),
      onSave: _saveCurrentProject,
      canUndo: _canUndo,
      canRedo: _canRedo,
      onUndo: () => unawaited(_undoProject()),
      onRedo: () => unawaited(_redoProject()),
      onRotate: () => unawaited(_rotateSelectedObject()),
      onDeleteSelection: () => unawaited(_deleteSelectedObject()),
      onDocumentation: _openDocumentationWorkspace,
      onToggleRender: _toggleRenderMode,
      isRenderActive: _styleController.isEnabled,
      is3D: _projectionMode.is3D,
      onImport: _showImportModal,
      onImportIfc: _importIfc,
      onLoadFamily: _loadFamilyIntoProject,
      onExportIfc: _exportIfc,
      onProjectUnits: _showProjectUnitsDialog,
      onOpenMaterials: _openMaterialManager,
      onCreateSection: _showSectionDialog,
      onReload: _reloadCurrentScene,
      onClearSelection: _clearSelection,
      onToggleBrowser: _toggleProjectBrowserPanel,
      onToggleInspector: _toggleInspectorPanel,
      onSettings: _openSettingsDialog,
      onReturnToStart:
          widget.onReturnToStart == null ? null : _requestReturnToStart,
    );
  }

  Future<void> _openSettingsDialog() async {
    final currentSettings = await ViewerAppSettingsStore.load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ViewerSettingsDialog(
        appTheme: widget.appTheme,
        viewportTheme: widget.viewportTheme.name == 'amoledBlack'
            ? AppViewportTheme.amoledBlack
            : (widget.viewportTheme.name == 'standardDark'
                ? AppViewportTheme.standardDark
                : AppViewportTheme.light),
        largeTouchTargets: widget.largeTouchTargets,
        highContrast: widget.highContrast,
        textScale: widget.textScale,
        settings: currentSettings,
        onAppThemeChanged: (theme) => widget.onAppThemeChanged?.call(theme),
        onViewportThemeChanged: (theme) {
          widget.onViewportThemeChanged?.call(theme);
          _viewportController.setViewportTheme(theme.renderSceneTheme);
        },
        onLargeTouchTargetsChanged: (val) =>
            widget.onLargeTouchTargetsChanged?.call(val),
        onHighContrastChanged: (val) => widget.onHighContrastChanged?.call(val),
        onTextScaleChanged: (val) => widget.onTextScaleChanged?.call(val),
        onSettingsChanged: (updated) async {
          widget.onSettingsChanged?.call(updated);
          _applySettingsToWorkspace(updated);
          if (updated.lengthUnit != _projectUnitSettings.length ||
              updated.angleUnit != _projectUnitSettings.angle) {
            final isImperial = updated.lengthUnit == 'foot' || updated.lengthUnit == 'inch';
            await _projectPersistence.setUnitSettings(
              system: isImperial ? 'imperial' : 'metric',
              length: updated.lengthUnit,
              angle: updated.angleUnit,
            );
          }
          _updateViewportState(() {
            _statusMessage = 'Sozlamalar saqlandi.';
          });
        },
      ),
    );
  }

  void _toggleProjectBrowserPanel() {
    _updateViewportState(() {
      if (!_showSidePanel ||
          _sidePanelTab != WorkspaceSidePanelTab.projectBrowser) {
        _showSidePanel = true;
        _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
      } else {
        _showSidePanel = false;
      }
    });
  }

  void _toggleInspectorPanel() {
    _updateViewportState(() {
      if (!_showSidePanel || _sidePanelTab != WorkspaceSidePanelTab.inspector) {
        _showSidePanel = true;
        _sidePanelTab = WorkspaceSidePanelTab.inspector;
      } else {
        _showSidePanel = false;
      }
    });
  }

  void _selectSidePanelTab(WorkspaceSidePanelTab tab) {
    _updateViewportState(() {
      _showSidePanel = true;
      _sidePanelTab = tab;
    });
  }

  void _showCameraControls() {
    unawaited(_createCamera3dViewTab());
  }

  Future<void> _openRenderDialog() async {
    final scene = _scene;
    if (scene == null) return;

    final currentCamera = await _viewportController.getLiveCamera();
    RenderSceneCameraState renderCamera = currentCamera;

    if (_viewportController.projectionMode.isPlanar) {
      final planCenter = _viewportController.planCamera.center;
      renderCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: _scene?.bounds.center.z ?? planCenter.z,
        ),
        distance: math.max(currentCamera.distance, 15.0),
        yawRadians: currentCamera.yawRadians,
        pitchRadians: currentCamera.pitchRadians,
        zoomScale: currentCamera.zoomScale,
      );
    }

    OpenedViewTab? activeTab = _viewWorkspace.activeTab;
    String cameraLabel;

    if (activeTab != null && activeTab.isCameraView) {
      cameraLabel = activeTab.label;
      final updatedTab = activeTab.copyWith(cameraState: renderCamera);
      _viewWorkspace.replaceTab(updatedTab);
    } else {
      final cameraCount = _viewWorkspace.cameraViews.length + 1;
      cameraLabel = 'Kamera $cameraCount';
      final tabId = 'camera-$cameraCount-${DateTime.now().millisecondsSinceEpoch}';
      final tab = OpenedViewTab(
        id: tabId,
        label: cameraLabel,
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: _orbitProjectionStyle,
        displayStyle: _displayStyle,
        cameraState: renderCamera,
      );
      _viewWorkspace.registerCameraView(tab);
    }

    if (!mounted) return;

    await ArchitecturalRenderDialog.show(
      context: context,
      scene: scene,
      camera: renderCamera,
      controller: _styleController,
      projectName: _currentProjectName,
      cameraLabel: cameraLabel,
      orbitProjectionStyle: _orbitProjectionStyle,
    );
  }

  void _toggleRenderMode() {
    unawaited(_openRenderDialog());
  }

  void _applyHumanEyeHeight() {
    unawaited(_viewportController.setOrbitOrientation(
      yawRadians: _viewportController.camera.yawRadians,
      pitchRadians: 0.05,
    ));
    _setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle.perspective);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kamera inson ko‘zi darajasiga (1.65m) to‘g‘rilandi'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _captureRenderSnapshot() async {
    try {
      final boundary = _projectPreviewBoundaryKey.currentContext
          ?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) return;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Render snapshot muvaffaqiyatli saqlandi!'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Snapshot saqlashda xatolik: $e')),
      );
    }
  }

  Widget _buildToolbar(BuildContext context, RenderScene? scene) {
    final is3D = _projectionMode.is3D;
    final selectedWall = scene == null
        ? null
        : (() {
            final selected = _selectedObject(_scene);
            if (selected == null || selected.kindKey != 'wall') {
              return null;
            }
            return selected;
          })();

    return Container(
      height: 126,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                ..._buildProjectionModeButtons(scene),
                _toolbarChoiceButton(
                  label: '3D',
                  selected:
                      _projectionMode == RenderSceneProjectionMode.isometric,
                  onPressed: scene == null
                      ? null
                      : () => _setProjectionMode(
                          RenderSceneProjectionMode.isometric),
                ),
                const SizedBox(width: 10),
                _toolbarChoiceButton(
                  label: 'Shaded',
                  selected: _displayStyle == RenderSceneDisplayStyle.shaded,
                  onPressed: scene == null
                      ? null
                      : () => _setDisplayStyle(RenderSceneDisplayStyle.shaded),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Solid',
                  selected: _displayStyle == RenderSceneDisplayStyle.solid,
                  onPressed: scene == null
                      ? null
                      : () => _setDisplayStyle(RenderSceneDisplayStyle.solid),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Wire',
                  selected: _displayStyle == RenderSceneDisplayStyle.wireframe,
                  onPressed: scene == null
                      ? null
                      : () =>
                          _setDisplayStyle(RenderSceneDisplayStyle.wireframe),
                ),
                if (is3D) ...<Widget>[
                  const SizedBox(width: 10),
                  ListenableBuilder(
                    listenable: _styleController,
                    builder: (context, _) => _toolbarChoiceButton(
                      label: 'Render',
                      selected: _styleController.isEnabled,
                      onPressed: scene == null || _workspaceBusy
                          ? null
                          : _toggleRenderMode,
                    ),
                  ),
                  const SizedBox(width: 10),
                  _toolbarChoiceButton(
                    label: 'Ortho',
                    selected: _orbitProjectionStyle ==
                        RenderSceneOrbitProjectionStyle.orthographic,
                    onPressed: scene == null
                        ? null
                        : () => _setOrbitProjectionStyle(
                              RenderSceneOrbitProjectionStyle.orthographic,
                            ),
                  ),
                  const SizedBox(width: 6),
                  _toolbarChoiceButton(
                    label: 'Persp',
                    selected: _orbitProjectionStyle ==
                        RenderSceneOrbitProjectionStyle.perspective,
                    onPressed: scene == null
                        ? null
                        : () => _setOrbitProjectionStyle(
                              RenderSceneOrbitProjectionStyle.perspective,
                            ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: scene == null || _workspaceBusy
                        ? null
                        : _showSectionBoxDialog,
                    icon: const Icon(Icons.crop_free_outlined, size: 18),
                    label: Text(_viewportController.hasSectionBox
                        ? 'Section Box on'
                        : 'Section Box'),
                  ),
                ],
                const SizedBox(width: 10),
                FilledButton.tonalIcon(
                  onPressed:
                      scene == null || _workspaceBusy ? null : _fitCamera,
                  icon: const Icon(Icons.fit_screen, size: 18),
                  label: const Text('Fit'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: scene == null ||
                          _workspaceBusy ||
                          _viewportController.selectedElementIds.isEmpty
                      ? null
                      : () => _rotateSelectedObject(),
                  icon: const Icon(Icons.rotate_90_degrees_cw_outlined, size: 18),
                  label: const Text('Rotate 90°'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: scene == null ||
                          _workspaceBusy ||
                          _viewportController.selectedElementIds.isEmpty
                      ? null
                      : _deleteSelectedObject,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(
                    _viewportController.selectedElementIds.length > 1
                        ? 'Delete (${_viewportController.selectedElementIds.length})'
                        : 'Delete',
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: scene == null ||
                          _workspaceBusy ||
                          _viewportController.selectedElementIds.isEmpty
                      ? null
                      : _copySelectedElements,
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  label: Text(
                    _viewportController.selectedElementIds.length > 1
                        ? 'Copy (${_viewportController.selectedElementIds.length})'
                        : 'Copy',
                  ),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: _clipboard,
                  builder: (context, _) {
                    final hasData = _clipboard.hasData;
                    return FilledButton.tonalIcon(
                      onPressed: scene == null ||
                              _workspaceBusy ||
                              !hasData ||
                              scene.levels.length <= 1
                          ? null
                          : _pasteToSelectedLevels,
                      icon: const Icon(Icons.content_paste_go_rounded, size: 18),
                      label: Text(
                        hasData
                            ? 'Paste (${_clipboard.data!.totalCount})'
                            : 'Paste',
                      ),
                    );
                  },
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: scene == null || _workspaceBusy
                      ? null
                      : _showSelectByCategoryDialog,
                  icon: const Icon(Icons.category_outlined, size: 18),
                  label: const Text('Select Category'),
                ),
                if (scene != null) ...<Widget>[
                  const SizedBox(width: 10),
                  _LevelToolbarControl(
                    levels: scene.levels,
                    activeLevelId: _activeLevelId,
                    units: _projectUnitSettings,
                    onChanged: (levelId) => _setActiveLevel(levelId),
                    onAddLevel: _showCreateLevelDialog,
                    onCopyLevel: _copyActiveLevel,
                    onDuplicateLevel: _duplicateActiveLevelWithContents,
                    onManageLevels: _showLevelManagerDialog,
                  ),
                ],
                const SizedBox(width: 8),
                IconButton(
                  tooltip:
                      _showDiagnostics ? 'Hide diagnostics' : 'Diagnostics',
                  onPressed: scene == null
                      ? null
                      : () {
                          _updateViewportState(() {
                            _showDiagnostics = !_showDiagnostics;
                          });
                        },
                  icon: const Icon(Icons.analytics_outlined),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                _toolbarChoiceButton(
                  label: 'Select',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.select,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.select),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Wall',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addWall,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addWall),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Level',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addLevel,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                            RenderSceneInteractionMode.addLevel,
                          ),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Move level',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.moveLevel,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                            RenderSceneInteractionMode.moveLevel,
                          ),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Move wall',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.moveWall,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.moveWall),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Door',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addDoor,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addDoor),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Window',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addWindow,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addWindow),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Room',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addRoom,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addRoom),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Move opening',
                  selected: _interactionMode ==
                      RenderSceneInteractionMode.moveOpening,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                            RenderSceneInteractionMode.moveOpening,
                          ),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Floor',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addFloor,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addFloor),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Ceiling',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addCeiling,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                            RenderSceneInteractionMode.addCeiling,
                          ),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Roof',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addRoof,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addRoof),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Stair',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addStair,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addStair),
                ),
                const SizedBox(width: 6),
                _toolbarChoiceButton(
                  label: 'Camera',
                  selected: (_activeViewTabId != null &&
                      (_openedViewTabById(_activeViewTabId!)?.isCameraView ??
                          false)),
                  onPressed: scene == null || _workspaceBusy
                      ? null
                      : _showCameraControls,
                ),
                const SizedBox(width: 6),
                ListenableBuilder(
                  listenable: _styleController,
                  builder: (context, _) => _toolbarChoiceButton(
                    label: 'Render',
                    selected: _styleController.isEnabled,
                    onPressed: scene == null || _workspaceBusy
                        ? null
                        : _toggleRenderMode,
                  ),
                ),
                if (scene != null && selectedWall != null) ...<Widget>[
                  const SizedBox(width: 12),
                  _SelectedWallLevelToolbarControl(
                    wall: selectedWall,
                    scene: scene,
                    activeLevelId: _activeLevelId,
                    onAttachBaseToActive: () => _attachWallToActiveLevel(
                      selectedWall,
                      constrainToNextLevel: false,
                    ),
                    onAttachTopToNext: () => _attachWallToActiveLevel(
                      selectedWall,
                      constrainToNextLevel: true,
                    ),
                    onAdvanced: () => _showWallLevelConstraintsDialog(
                      selectedWall,
                    ),
                    onFlipWall: () => _flipWall(selectedWall),
                    onToggleJoin: () => _toggleWallJoin(selectedWall),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildProjectionModeButtons(RenderScene? scene) {
    return <Widget>[
      for (var index = 0;
          index < kOrthographicProjectionModes.length;
          index++) ...[
        _toolbarChoiceButton(
          label: kOrthographicProjectionModes[index].shortLabel,
          selected: _projectionMode == kOrthographicProjectionModes[index],
          onPressed: scene == null
              ? null
              : () => _setProjectionMode(kOrthographicProjectionModes[index]),
        ),
        const SizedBox(width: 6),
      ],
    ];
  }

  Widget _toolbarChoiceButton({
    required String label,
    required bool selected,
    required VoidCallback? onPressed,
  }) {
    return Tooltip(
      message: label,
      child: ChoiceChip(
        avatar: Icon(_toolbarIcon(label), size: 17),
        label: Text(label),
        selected: selected,
        onSelected: onPressed == null ? null : (_) => onPressed(),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildProjectBrowserPanel(
    BuildContext context,
    RenderScene? scene,
  ) {
    return ProjectBrowserPanel(
      scene: scene,
      availableKinds: _availableKinds(scene),
      visibleKinds: _visibleKinds,
      activeViewTabId: _activeViewTabId,
      sheets: _sheetWorkspace.sheets,
      activeSheetId: _sheetWorkspace.activeSheetId,
      onPlaceViewOnActiveSheet: _sheetWorkspace.activeSheetId == null
          ? null
          : (view) async {
              final slot = _sheetWorkspace.calculateOptimalPlacementSlot();
              await _placeSheetView(view, slot.$1, slot.$2);
            },
      onCreateSheet: _createSheet,
      onClose: () => _updateViewportState(() => _showSidePanel = false),
      onVisibleKindsChanged: _setVisibleKinds,
      onOpen3d: _open3dViewTab,
      onOpenFloorPlan: _openFloorPlanViewTab,
      onOpenElevation: _openElevationViewTab,
      onOpenSection: _openSectionViewTab,
      onCreateSection: _showSectionDialog,
      onDeleteSection: _deleteSection,
      cameraViews: _viewWorkspace.cameraViews,
      onCreateCamera: _createCamera3dViewTab,
      onOpenCamera: (cam) => unawaited(_openViewTab(cam)),
      onRenderCamera: (cam) async {
        await _openViewTab(cam);
        await _openRenderDialog();
      },
      onDeleteCamera: (cam) => unawaited(_deleteCameraView(cam.id)),
      viewPresentationById:
          Map<String, OpenedViewTab>.unmodifiable(_viewPresentationById),
      onOpenSheet: _openSheetViewTab,
      onOpenSchedule: (kind) => unawaited(_openScheduleViewTab(kind)),
      showDeferredInteriorAction: _hasDeferredProjectDetails,
      onLoadInterior: _loadInteriorProjectDetails,
    );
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

  Widget _buildViewportPanel(BuildContext context) {
    final sheet = _sheetWorkspace.activeSheet;
    final scene = _scene;
    final activeTab =
        _activeViewTabId == null ? null : _openedViewTabById(_activeViewTabId!);
    if (scene != null && activeTab?.kind == OpenedViewKind.schedule) {
      return RepaintBoundary(
        key: _projectPreviewBoundaryKey,
        child: QuantityScheduleWorkspace(
          scene: scene,
          kind: activeTab?.scheduleKind ?? ProjectScheduleKind.rooms,
          csvExportService: _dependencies.scheduleCsvExport,
        ),
      );
    }
    if (sheet != null && scene != null) {
      return RepaintBoundary(
        key: _projectPreviewBoundaryKey,
        child: SheetCanvas(
          controller: _sheetWorkspace,
          fallbackScene: _sheetSourceScene ?? scene,
          resolvedScenes: _sheetViewScenes,
          onPlaceView: _placeSheetView,
          onClose: _closeActiveSheet,
          onOpenPdf: _openDocumentationWorkspace,
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RepaintBoundary(
          key: _projectPreviewBoundaryKey,
          child: Container(
            color: Theme.of(context).colorScheme.surface,
            child: RenderSceneViewport(
              controller: _viewportController,
              activeView: activeTab,
              showViewCube: !_isCapturingProjectPreview,
              interactionMode: _interactionMode,
              onViewCubeChanged: _setViewCubeView,
              onViewCubeOrbitChanged: _previewViewCubeOrbit,
              onSceneTap: _handleSceneTap,
              onSceneDragStart: _handleSceneDragStart,
              onSceneDragUpdate: _handleSceneDragUpdate,
              onSceneDragEnd: _handleSceneDragEnd,
              onSceneMultiTouchStart: _handleSceneMultiTouchStart,
              onSceneSecondaryTap: _handleSceneSecondaryTap,
              onSceneHover: _handleSceneHover,
              authoringPickKinds: _authoringPickKinds,
              directSurfaceDrag: _isSurfaceAuthoring &&
                  (_surfaceDrawMode == RenderSceneSurfaceDrawMode.rectangle ||
                      _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline),
              planPickResolver: _resolvePlanPick,
              onLevelElevationSubmitted: _moveSelectedLevelElevation,
              draftSurfaceWallIds: _draftSurfaceWallIds,
              draftWallThicknessMeters:
                  _ViewerHomePageState._defaultWallThicknessMeters,
              draftWallHeightMeters:
                  _ViewerHomePageState._defaultWallHeightMeters,
              draftWallEditElementId: _draftMoveTarget?.kindKey == 'wall'
                  ? _draftMoveTarget?.elementId
                  : null,
              showDiagnostics: _showDiagnostics,
              units: _projectUnitSettings,
            ),
          ),
        ),
        // The Section Box is drawn and manipulated in the native Filament
        // overlay so its border and clipping planes share one camera matrix.
        Positioned(
          right: 16,
          bottom: 16,
          child: ListenableBuilder(
            listenable: Listenable.merge(<Listenable>[_styleController, _viewportController]),
            builder: (context, _) => ViewportControlDeck(
              hasScene: _scene != null && !_workspaceBusy,
              projectionMode: _projectionMode,
              displayStyle: _displayStyle,
              shadowsEnabled: _viewportController.shadowsEnabled,
              onToggleShadows: () => _viewportController.setShadowsEnabled(!_viewportController.shadowsEnabled),
              onProjectionChanged: _setProjectionMode,
              onDisplayStyleChanged: _setDisplayStyle,
              onCamera: _showCameraControls,
            ),
          ),
        ),
        if (_workspaceBusy)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.08),
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                        SizedBox(height: 14),
                        Text('Loading scene...'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildWorkspaceSidePanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    final theme = Theme.of(context);

    return SizedBox(
      width: 340,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(
            left: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            WorkspaceSidePanelTabs(
              activeTab: _sidePanelTab,
              onChanged: _selectSidePanelTab,
            ),
            const Divider(height: 1),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0.0;
                  if (velocity.abs() < 180) return;
                  final next = velocity < 0
                      ? WorkspaceSidePanelTab.inspector
                      : WorkspaceSidePanelTab.projectBrowser;
                  if (next != _sidePanelTab) _selectSidePanelTab(next);
                },
                child: switch (_sidePanelTab) {
                  WorkspaceSidePanelTab.projectBrowser =>
                    _buildProjectBrowserPanel(context, scene),
                  WorkspaceSidePanelTab.inspector => _buildInspectorPanel(
                      context: context,
                      scene: scene,
                      inspectorTarget: inspectorTarget,
                    ),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInspectorPanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    final theme = Theme.of(context);
    return Container(
      width: 340,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          left: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: scene == null
                ? const _EmptyPanelMessage(
                    icon: Icons.info_outline,
                    title: 'No scene',
                    message: 'Load a scene to inspect diagnostics.',
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                    children: <Widget>[
                      if (_interactionMode != RenderSceneInteractionMode.select)
                        _DraftEditorCard(
                          interactionMode: _interactionMode,
                          units: _projectUnitSettings,
                          draftWallStart: _interactionMode ==
                                  RenderSceneInteractionMode.addWall
                              ? _wallTool.start
                              : _interactionMode ==
                                      RenderSceneInteractionMode.addLevel
                                  ? _levelTool.start
                                  : _draftWallStart,
                          draftWallEnd: _interactionMode ==
                                  RenderSceneInteractionMode.addWall
                              ? _wallTool.end
                              : _interactionMode ==
                                      RenderSceneInteractionMode.addLevel
                                  ? _levelTool.end
                                  : _draftWallEnd,
                          wallArcStart: _interactionMode ==
                                  RenderSceneInteractionMode.addWall
                              ? _wallTool.arcStart
                              : null,
                          wallArcEnd: _interactionMode ==
                                  RenderSceneInteractionMode.addWall
                              ? _wallTool.arcEnd
                              : null,
                          wallArcControl: _interactionMode ==
                                  RenderSceneInteractionMode.addWall
                              ? _wallTool.arcControl
                              : null,
                          draftSurfaceStart: _draftSurfaceStart,
                          draftSurfaceEnd: _draftSurfaceEnd,
                          draftSurfacePointCount: _draftSurfacePoints.length,
                          draftSurfaceWallCount: _draftSurfaceWallIds.length,
                          draftSurfaceThicknessMeters:
                              _draftSurfaceThicknessMeters,
                          draftSurfaceHeightMeters: _interactionMode ==
                                  RenderSceneInteractionMode.addCeiling
                              ? _draftCeilingHeightOffsetMeters
                              : _draftSurfaceHeightMeters,
                          draftStairWidthMeters: _stairTool.widthMeters,
                          draftStairLandingDepthMeters:
                              _stairTool.landingDepthMeters,
                          stairLayoutKind: _stairTool.layoutKind,
                          stairRailingEnabled: _stairTool.railingEnabled,
                          stairLevels: scene.levels,
                          stairBaseLevelId: _stairTool.baseLevelId,
                          stairTopLevelId: _stairTool.topLevelId,
                          draftFloorTopElevationMeters:
                              _draftFloorTopElevationMeters,
                          surfaceDrawMode: _surfaceDrawMode,
                          surfaceControlsEnabled:
                              _scene != null && !_workspaceBusy,
                          canSurfaceUndo: _surfaceTool.canUndo,
                          canCloseSurfaceBoundary:
                              _draftSurfacePoints.length >= 3,
                          surfaceBoundaryClosed: _surfaceTool.boundaryClosed,
                          wallDrawMode: _wallTool.drawMode,
                          wallTypes: scene.wallTypes,
                          wallTypeId: _wallTool.wallTypeId,
                          floorTypes: scene.floorTypes,
                          floorAssemblyId: _surfaceTool.floorAssemblyId,
                          roofTypes: scene.roofTypes,
                          roofAssemblyId: _surfaceTool.roofAssemblyId,
                          roofType: _surfaceTool.roofType,
                          roofSlopeDegrees: _surfaceTool.roofSlopeDegrees,
                          roofOverhangMeters: _surfaceTool.roofOverhangMeters,
                          draftHostWall: _draftHostWall,
                          openingKind: _interactionMode ==
                                      RenderSceneInteractionMode.addWindow ||
                                  (_interactionMode ==
                                          RenderSceneInteractionMode
                                              .moveOpening &&
                                      _draftMoveTarget?.kindKey == 'window')
                              ? 'window'
                              : 'door',
                          openingWidthMeters: _draftOpeningWidthMeters,
                          openingHeightMeters: _draftOpeningHeightMeters,
                          openingSillHeightMeters:
                              _draftOpeningSillHeightMeters,
                          trimFirstWall: _trimTool.first,
                          trimSecondWall: _trimTool.second,
                          trimPreview: _trimTool.preview,
                          canConfirm: _draftCanConfirm,
                          onOpeningPresetChanged: (preset) {
                            _updateViewportState(() {
                              _draftOpeningWidthMeters = preset.widthMeters;
                              _draftOpeningHeightMeters = preset.heightMeters;
                              _draftOpeningSillHeightMeters =
                                  preset.sillHeightMeters;
                            });
                            _syncOpeningDraft();
                          },
                          onSurfaceThicknessChanged: (value) {
                            _updateViewportState(() {
                              _draftSurfaceThicknessMeters = value;
                            });
                          },
                          onSurfaceHeightChanged: (value) {
                            _updateViewportState(() {
                              if (_interactionMode ==
                                  RenderSceneInteractionMode.addCeiling) {
                                _draftCeilingHeightOffsetMeters = value;
                              } else {
                                _draftSurfaceHeightMeters = value;
                              }
                            });
                          },
                          onFloorTopElevationChanged: (value) {
                            _updateViewportState(() {
                              _draftFloorTopElevationMeters = value;
                            });
                          },
                          onSurfaceDrawModeChanged: _setSurfaceDrawMode,
                          onSurfaceUndo: _undoSurfaceDraft,
                          onSurfaceToggleBoundaryClosed: _toggleBoundaryClosed,
                          onSurfaceRepairJoins: () =>
                              unawaited(_repairWallJoins()),
                          onSurfaceTrimExtend: () {
                            _setInteractionMode(
                              RenderSceneInteractionMode.trimExtend,
                            );
                          },
                          onWallDrawModeChanged: (value) {
                            unawaited(_setWallDrawMode(value));
                          },
                          onWallTypeChanged: (value) {
                            _updateViewportState(() {
                              _wallTool.wallTypeId = value;
                            });
                          },
                          onFloorAssemblyChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.floorAssemblyId = value;
                            });
                          },
                          onRoofAssemblyChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.roofAssemblyId = value;
                            });
                          },
                          onRoofTypeChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.roofType = value;
                            });
                          },
                          onRoofSlopeChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.roofSlopeDegrees = value;
                            });
                          },
                          onRoofOverhangChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.roofOverhangMeters = value;
                            });
                          },
                          onStairWidthChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setWidth(value);
                          }),
                          onStairLandingDepthChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setLandingDepth(value);
                          }),
                          onStairLayoutChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setLayoutKind(value);
                          }),
                          onStairRailingChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setRailingEnabled(value);
                          }),
                          onStairBaseLevelChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setBaseLevelId(value);
                            if (value == null) return;
                            final nextTop = scene.levels
                                .where((level) =>
                                    level.elevationMeters >
                                    (scene.levelById(value)?.elevationMeters ??
                                        double.infinity))
                                .toList()
                              ..sort((left, right) => left.elevationMeters
                                  .compareTo(right.elevationMeters));
                            _stairTool.setTopLevelId(
                              nextTop.firstOrNull?.levelId,
                            );
                          }),
                          onStairTopLevelChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setTopLevelId(value);
                          }),
                          stairFlipTurnDirection: _stairTool.flipTurnDirection,
                          onStairFlipTurnDirectionChanged: (value) =>
                              _updateViewportState(() {
                            _stairTool.setFlipTurnDirection(value);
                          }),
                          onConfirm: _confirmDraft,
                          onCancel: _cancelDraft,
                          onResetMode: () => _setInteractionMode(
                            RenderSceneInteractionMode.select,
                          ),
                        ),
                      if (_interactionMode == RenderSceneInteractionMode.select) ...[
                        // Context-sensitive Inspector logic:
                        // 1. If an object is selected, show its surface color, hatch pattern and properties.
                        // 2. If nothing is selected, keep the inspector clean without clutter or duplicate buttons.
                        if (inspectorTarget.kind == InspectorTargetKind.object &&
                            inspectorTarget.object != null &&
                            inspectorTarget.object!.elementId != null) ...[
                          PropertyEditor(
                            scene: scene,
                            target: inspectorTarget,
                            styleRegistry: _objectStyleRegistry,
                            commands: _authoringCommands,
                            familyCommands: _familyCommands,
                            familyAssets: _dependencies.familyAssets,
                            units: _projectUnitSettings,
                            viewRangeMeters: _planViewRangeMeters,
                            onViewRangeChanged: _setPlanViewRangeMeters,
                            showPlanViewRange: _projectionMode ==
                                RenderSceneProjectionMode.topDown,
                            activePlanLevel: _activeLevel(scene),
                            onApplied: (result, message) =>
                                _applyEngineSceneResult(result, message: message),
                            onClearSelection: _clearSelection,
                            onCopy: _copySelectedElements,
                            onSelectKind: (kind) => _selectElementsByKind(kind),
                            onOpenSelectCategory: _showSelectByCategoryDialog,
                          ),
                        ] else if (inspectorTarget.kind ==
                            InspectorTargetKind.multiple) ...[
                          PropertyEditor(
                            scene: scene,
                            target: inspectorTarget,
                            styleRegistry: _objectStyleRegistry,
                            commands: _authoringCommands,
                            familyCommands: _familyCommands,
                            familyAssets: _dependencies.familyAssets,
                            units: _projectUnitSettings,
                            viewRangeMeters: _planViewRangeMeters,
                            onViewRangeChanged: _setPlanViewRangeMeters,
                            showPlanViewRange: _projectionMode ==
                                RenderSceneProjectionMode.topDown,
                            activePlanLevel: _activeLevel(scene),
                            onApplied: (result, message) =>
                                _applyEngineSceneResult(result, message: message),
                            onClearSelection: _clearSelection,
                            onCopy: _copySelectedElements,
                            onSelectKind: (kind) => _selectElementsByKind(kind),
                            onOpenSelectCategory: _showSelectByCategoryDialog,
                          ),
                        ] else if (inspectorTarget.kind ==
                            InspectorTargetKind.level) ...[
                          PropertyEditor(
                            scene: scene,
                            target: inspectorTarget,
                            styleRegistry: _objectStyleRegistry,
                            commands: _authoringCommands,
                            familyCommands: _familyCommands,
                            familyAssets: _dependencies.familyAssets,
                            units: _projectUnitSettings,
                            viewRangeMeters: _planViewRangeMeters,
                            onViewRangeChanged: _setPlanViewRangeMeters,
                            showPlanViewRange: _projectionMode ==
                                RenderSceneProjectionMode.topDown,
                            activePlanLevel: _activeLevel(scene),
                            onApplied: (result, message) =>
                                _applyEngineSceneResult(result, message: message),
                            onClearSelection: _clearSelection,
                            onCopy: _copySelectedElements,
                            onSelectKind: (kind) => _selectElementsByKind(kind),
                            onOpenSelectCategory: _showSelectByCategoryDialog,
                          ),
                        ] else ...[
                          ViewportSettingsInspectorCard(
                            orbitProjectionStyle: _orbitProjectionStyle,
                            onOrbitProjectionStyleChanged: _setOrbitProjectionStyle,
                            onFitCamera: _fitCamera,
                            hasSectionBox: _viewportController.hasSectionBox,
                            onSectionBox: _showSectionBoxDialog,
                            onOpenRender: _openRenderDialog,
                            onHumanEyeHeight: _applyHumanEyeHeight,
                            displayStyle: _displayStyle,
                            onDisplayStyleChanged: _setDisplayStyle,
                          ),
                        ],
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

IconData _toolbarIcon(String label) => switch (label) {
      '3D' || '3D View' => Icons.view_in_ar_outlined,
      'Shaded' => Icons.gradient_outlined,
      'Solid' => Icons.circle_outlined,
      'Wire' || 'Wireframe' => Icons.grid_4x4_outlined,
      'Ortho' => Icons.crop_square_outlined,
      'Persp' => Icons.threed_rotation,
      'Section Box' || 'Section Box on' => Icons.crop_free_outlined,
      'Fit' => Icons.fit_screen_outlined,
      'Delete' || 'Delete (2)' => Icons.delete_outline,
      'Select' => Icons.ads_click_outlined,
      'Wall' => Icons.architecture_outlined,
      'Level' || 'Move level' => Icons.height_outlined,
      'Move wall' => Icons.open_with_outlined,
      'Door' => Icons.door_front_door_outlined,
      'Window' => Icons.window_outlined,
      'Room' => Icons.meeting_room_outlined,
      'Move opening' => Icons.compare_arrows_outlined,
      'Floor' => Icons.layers_outlined,
      'Ceiling' => Icons.space_dashboard_outlined,
      'Roof' => Icons.roofing_outlined,
      'Stair' => Icons.stairs_outlined,
      'Camera' => Icons.videocam_outlined,
      'Render' => Icons.auto_awesome_rounded,
      _ => Icons.tune_outlined,
    };

class _UndoWorkspaceIntent extends Intent {
  const _UndoWorkspaceIntent();
}

class _RedoWorkspaceIntent extends Intent {
  const _RedoWorkspaceIntent();
}

class _DeleteSelectionWorkspaceIntent extends Intent {
  const _DeleteSelectionWorkspaceIntent();
}

class _RotateSelectionWorkspaceIntent extends Intent {
  const _RotateSelectionWorkspaceIntent();
}
