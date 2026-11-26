// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

/// Workspace composition, toolbar controls and panels.
extension _ViewerWorkspaceLayout on _ViewerHomePageState {
  bool get _isScheduleWorkspace {
    final tabId = _activeViewTabId;
    return tabId != null &&
        _openedViewTabById(tabId)?.kind == OpenedViewKind.schedule;
  }

  bool get _showAuthoringToolbar {
    if (_isScheduleWorkspace) return false;
    if (_sheetWorkspace.activeSheet != null) return false;
    return true;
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
              _handleWorkspaceUndo();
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
            resizeToAvoidBottomInset: false,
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
                                left: _showAuthoringToolbar &&
                                        _authoringToolDockSide ==
                                            AuthoringToolDockSide.left
                                    ? 74
                                    : 10,
                                right: _showAuthoringToolbar &&
                                        _authoringToolDockSide ==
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
                            if (_showAuthoringToolbar)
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
                            if (!_showSidePanel)
                              Positioned(
                                right: _showAuthoringToolbar &&
                                        _authoringToolDockSide ==
                                            AuthoringToolDockSide.right
                                    ? 78
                                    : 0,
                                top: 68,
                                child: _buildShowSidePanelButton(context),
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

  Widget _buildShowSidePanelButton(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: 'Show Project Browser',
      child: Material(
        color: colors.surface,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        borderRadius: const BorderRadius.horizontal(
          left: Radius.circular(8),
        ),
        child: InkWell(
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(8),
          ),
          onTap: () {
            _updateViewportState(() {
              _showSidePanel = true;
              _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(8),
              ),
              border: Border(
                left: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                top: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                bottom: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.chevron_left_rounded,
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.account_tree_outlined,
                  size: 16,
                  color: colors.onSurface,
                ),
                const SizedBox(width: 5),
                Text(
                  'Project Browser',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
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
      canUndo: _canUndo || _canUndoDraft,
      canRedo: _canRedo && !_canUndoDraft,
      onUndo: _handleWorkspaceUndo,
      onRedo: () => unawaited(_redoProject()),
      onRotate: () => unawaited(_rotateSelectedObject()),
      onDeleteSelection: () => unawaited(_deleteSelectedObject()),
      onToggleRender: _toggleRenderMode,
      isRenderActive: _styleController.isEnabled,
      is3D: _projectionMode.is3D,
      onImport: _showImportModal,
      onImportIfc: _importIfc,
      onLoadFamily: _loadFamilyIntoProject,
      onExportIfc: _exportIfc,
      onProjectUnits: _showProjectUnitsDialog,
      onOpenMaterials: _openMaterialManager,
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
    RenderSceneCameraState renderCamera = currentCamera.copyWith(
      fovDegrees: 45.0,
    );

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
        fovDegrees: 45.0,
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

    final viewportSize = _viewportController.viewportSize;
    await ArchitecturalRenderDialog.show(
      context: context,
      scene: scene,
      camera: renderCamera,
      controller: _styleController,
      projectName: _currentProjectName,
      cameraLabel: cameraLabel,
      orbitProjectionStyle: _orbitProjectionStyle,
      viewportSize: viewportSize.width > 50 && viewportSize.height > 50
          ? viewportSize
          : null,
      displayStyle: _displayStyle,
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
          selectedElementIds: _viewportController.selectedElementIds
              .map(int.tryParse)
              .whereType<int>()
              .toSet(),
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
          onOpenPdf: _exportActiveSheetPdf,
          onOpenView: _openViewFromReference,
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
              onSceneMultiTouchEnd: _handleSceneMultiTouchEnd,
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
              scaleDenominator: _viewWorkspace.activeTab?.scaleDenominator ?? 100,
              onScaleChanged: _updateActiveViewScale,
            ),
          ),
        ),
        if (_isSurfaceAuthoring &&
            (_draftSurfacePoints.isNotEmpty ||
                _surfaceTool.canUndo ||
                _editingSurfaceTarget != null))
          Positioned(
            top: _openedViewTabs.isNotEmpty ? 52 : 14,
            left: 0,
            right: 0,
            child: Center(
              child: _buildSurfaceDraftActionBar(context),
            ),
          ),
        if (_interactionMode == RenderSceneInteractionMode.addWallOpening &&
            _draftHostWall != null)
          Positioned(
            top: _openedViewTabs.isNotEmpty ? 52 : 14,
            left: 0,
            right: 0,
            child: Center(
              child: _buildWallOpeningDraftActionBar(context),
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

  bool get _canUndoDraft => _isSurfaceAuthoring && _surfaceTool.canUndo;

  void _handleWorkspaceUndo() {
    if (_canUndoDraft) {
      _undoSurfaceDraft();
    } else if (_canUndo) {
      unawaited(_undoProject());
    }
  }

  Widget _buildSurfaceDraftActionBar(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pointsCount = _draftSurfacePoints.length;
    final canUndo = _canUndoDraft;
    final canClose = pointsCount >= 3 && !_surfaceTool.boundaryClosed;
    final canConfirm = _draftCanConfirm;

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
      color: isDark ? ArvelaColors.slate900 : ArvelaColors.white,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ArvelaRadius.sm),
          border: Border.all(
            color: isDark ? ArvelaColors.slate700 : ArvelaColors.slate300,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? ArvelaColors.slate800 : ArvelaColors.slate100,
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    _surfaceTool.boundaryClosed
                        ? Icons.check_circle_outline
                        : Icons.polyline_outlined,
                    size: 15,
                    color: isDark
                        ? ArvelaColors.accentDark
                        : ArvelaColors.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline
                        ? (_surfaceTool.boundaryClosed
                            ? 'Yopiq · $pointsCount nuqta'
                            : 'Nuqtalar: $pointsCount')
                        : (_surfaceDrawMode ==
                                RenderSceneSurfaceDrawMode.pickWalls
                            ? 'Devorlar: ${_draftSurfaceWallIds.length}'
                            : 'To‘rtburchak'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? ArvelaColors.slate200
                          : ArvelaColors.slate800,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Tooltip(
              message: 'Oxirgi nuqtani bekor qilish (Ctrl+Z)',
              child: InkWell(
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                onTap: canUndo ? _undoSurfaceDraft : null,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.undo_rounded,
                    size: 18,
                    color: canUndo
                        ? (isDark
                            ? ArvelaColors.slate200
                            : ArvelaColors.slate700)
                        : (isDark
                            ? ArvelaColors.slate600
                            : ArvelaColors.slate400),
                  ),
                ),
              ),
            ),
            if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline &&
                !_surfaceTool.boundaryClosed) ...<Widget>[
              const SizedBox(width: 4),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.polyline, size: 15),
                label: const Text('Yopish', style: TextStyle(fontSize: 12)),
                onPressed: canClose ? _toggleBoundaryClosed : null,
              ),
            ],
            if (canConfirm) ...<Widget>[
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: ArvelaColors.primary,
                  foregroundColor: ArvelaColors.white,
                ),
                icon: const Icon(Icons.check, size: 15),
                label: const Text(
                  'Yakunlash',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: () => unawaited(_confirmDraft()),
              ),
            ],
            const SizedBox(width: 4),
            Tooltip(
              message: 'Bekor qilish (Esc)',
              child: InkWell(
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                onTap: () => unawaited(_clearDraft()),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: isDark
                        ? ArvelaColors.slate400
                        : ArvelaColors.slate500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWallOpeningDraftActionBar(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final canConfirm = _draftCanConfirm;

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
      color: isDark ? ArvelaColors.slate900 : ArvelaColors.white,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ArvelaRadius.sm),
          border: Border.all(
            color: isDark ? ArvelaColors.slate700 : ArvelaColors.slate300,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? ArvelaColors.slate800 : ArvelaColors.slate100,
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.crop_square_outlined,
                    size: 16,
                    color: isDark
                        ? ArvelaColors.accentDark
                        : ArvelaColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Devor o‘yig‘i · L: ${_projectUnitSettings.formatLength(_draftOpeningWidthMeters)} | H: ${_projectUnitSettings.formatLength(_draftOpeningHeightMeters)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? ArvelaColors.slate200
                          : ArvelaColors.slate800,
                    ),
                  ),
                ],
              ),
            ),
            if (canConfirm) ...<Widget>[
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: ArvelaColors.primary,
                  foregroundColor: ArvelaColors.white,
                ),
                icon: const Icon(Icons.check, size: 15),
                label: const Text(
                  'Yakunlash',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: () => unawaited(_confirmDraft()),
              ),
            ],
            const SizedBox(width: 4),
            Tooltip(
              message: 'Bekor qilish (Esc)',
              child: InkWell(
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                onTap: () => unawaited(_clearDraft()),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: isDark
                        ? ArvelaColors.slate400
                        : ArvelaColors.slate500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

}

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
