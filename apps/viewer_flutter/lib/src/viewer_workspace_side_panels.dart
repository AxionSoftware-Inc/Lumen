// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerWorkspaceSidePanels on _ViewerHomePageState {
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
      onDeleteSheet: _deleteSheet,
      onDuplicateSheet: _duplicateSheet,
      onOpenSchedule: (kind) => unawaited(_openScheduleViewTab(kind)),
      showDeferredInteriorAction: _hasDeferredProjectDetails,
      onLoadInterior: _loadInteriorProjectDetails,
    );
  }

  Widget _buildWorkspaceSidePanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    return WorkspaceSidePanelHost(
      activeTab: _sidePanelTab,
      onTabChanged: _selectSidePanelTab,
      projectBrowserBuilder: (ctx) => _buildProjectBrowserPanel(ctx, scene),
      inspectorBuilder: (ctx) => _buildInspectorPanel(
        context: ctx,
        scene: scene,
        inspectorTarget: inspectorTarget,
      ),
    );
  }

  Widget _buildInspectorPanel({
    required BuildContext context,
    required RenderScene? scene,
    required InspectorTarget inspectorTarget,
  }) {
    return WorkspaceInspectorScrollHost(
      scene: scene,
      children: scene == null
          ? const <Widget>[]
          : <Widget>[
              if (_interactionMode != RenderSceneInteractionMode.select)
                DraftEditorCard(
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
                          stairHeightMode: _stairTool.heightMode,
                          stairStepCount: _stairTool.stepCount,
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
                          levels: scene.levels,
                          roofLevelId: _surfaceTool.roofLevelId,
                          draftHostWall: _draftHostWall,
                          openingKind: _interactionMode ==
                                  RenderSceneInteractionMode.addWallOpening
                              ? 'opening'
                              : (_interactionMode ==
                                          RenderSceneInteractionMode.addWindow ||
                                      (_interactionMode ==
                                              RenderSceneInteractionMode
                                                  .moveOpening &&
                                          _draftMoveTarget?.kindKey == 'window')
                                  ? 'window'
                                  : 'door'),
                          openingWidthMeters: _draftOpeningWidthMeters,
                          openingHeightMeters: _draftOpeningHeightMeters,
                          openingSillHeightMeters:
                              _draftOpeningSillHeightMeters,
                          onOpeningWidthChanged: (value) {
                            _updateViewportState(() {
                              _draftOpeningWidthMeters = value;
                            });
                            _syncOpeningDraft();
                          },
                          onOpeningHeightChanged: (value) {
                            _updateViewportState(() {
                              _draftOpeningHeightMeters = value;
                            });
                            _syncOpeningDraft();
                          },
                          onOpeningSillHeightChanged: (value) {
                            _updateViewportState(() {
                              _draftOpeningSillHeightMeters = value;
                            });
                            _syncOpeningDraft();
                          },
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
                          onRoofLevelChanged: (value) {
                            _updateViewportState(() {
                              _surfaceTool.roofLevelId = value;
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
                          onStairHeightModeChanged: (mode) =>
                              _updateViewportState(() {
                            _stairTool.setHeightMode(mode);
                          }),
                          onStairStepCountChanged: (steps) =>
                              _updateViewportState(() {
                            _stairTool.setStepCount(steps);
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
                        if ((inspectorTarget.kind ==
                                    InspectorTargetKind.object &&
                                inspectorTarget.object != null) ||
                            inspectorTarget.kind ==
                                InspectorTargetKind.multiple ||
                            inspectorTarget.kind == InspectorTargetKind.level)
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
                            onEditBoundary: inspectorTarget.kind ==
                                    InspectorTargetKind.object
                                ? _startEditingSurfaceBoundary
                                : null,
                            onAddWallOpening: inspectorTarget.kind ==
                                    InspectorTargetKind.object
                                ? _startWallOpeningAuthoring
                                : null,
                          )
                        else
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
    );
  }
}
