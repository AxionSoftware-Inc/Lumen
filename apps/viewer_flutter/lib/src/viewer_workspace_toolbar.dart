// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerWorkspaceToolbar on _ViewerHomePageState {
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
                  icon: Icon(
                    _viewportController.selectedElementIds.isNotEmpty
                        ? Icons.center_focus_strong
                        : Icons.fit_screen,
                    size: 18,
                  ),
                  label: Text(
                    _viewportController.selectedElementIds.isNotEmpty
                        ? 'Focus'
                        : 'Fit',
                  ),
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
                  label: 'Section',
                  selected:
                      _interactionMode == RenderSceneInteractionMode.addSection,
                  onPressed: scene == null
                      ? null
                      : () => _setInteractionMode(
                          RenderSceneInteractionMode.addSection),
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

